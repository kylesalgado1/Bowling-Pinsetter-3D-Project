class_name ControllerMonitors
extends RefCounted
## The Pinsetter CPU's watchdog timers for one lane. Codes 01–10, 50–59, EL and EJ.
##
## They sit beside SensorModel in layer 2 of the three-layer rule (docs/adr/0003): their inputs
## are switch readings, derived part states and reported pulses, never a root condition or a code.
## DiagnosticEngine derives a monitored code only when its registry sensor_conditions hold AND its
## monitor has tripped. A single reading cannot trigger a timer fault.
##
## Time is injected: LaneSimulation.advance_time(seconds) (or LanePair.advance_time) feeds whole
## milliseconds, so 4.9 + 0.1 lands exactly on 5.0. Nothing here reads a frame clock.
##
## Kinds:
##   "held":  armed while the CPU runs and the code's sensor_conditions hold; counts the time they
##            hold continuously; any break (or the CPU stopping) resets it. EL: the pin count
##            switch closed continuously for 5.0 s (Table 6-1 p.6-5, "Pin Count Switch Shorted for
##            5 Seconds"; p.6-12 "closed continuously"; Kyle: "continuously closed for 5.0 s").
##   "pulse": armed while the CPU runs and the code's sensor_conditions hold (EJ: the distributor
##            motor is energized); counts the time since the last accepted pulse; a pulse, or the
##            monitor being disarmed, resets it. A pulse is accepted only while `pulse_gate` holds
##            (EJ: the elevator is turning, elevator.assembly operational_status "running"): a
##            jammed elevator cannot pulse EC, whatever a scene reports. EJ: EC not pulsed for 6.0 s
##            (p.6-12 "at least once every 6 seconds"; Kyle: "no pulse for 6.0 s while the
##            distributor motor is running").
## A tripped monitor stays tripped while armed; the CPU stop that follows disarms and resets it.
## The timer ids are the docs/EVENTS.md timer_expired ids; a timer_expired event sent by a scene
## never trips a monitor (the core owns its timers).

## Training uses 40 s for both pin checks. Manual uses the documented
## 90 s load deadline (6-8) and samples the first diagnostic miss (6-9)
## immediately, an inference because no diagnostic delay is specified.
const LOAD_MS: int = 40000
const MANUAL_LOAD_MS := 90000
const NATIVE_COUNT := 10
const NATIVE_EC := 11
const NATIVE_DETECTOR := 12
var native: RefCounted
var manual_timing: bool
var load_ms: int
var detector_ms: int
var _requested: Dictionary = {}
var _loading: bool = false
var _detector_code: String = ""
var _detector_ms: int = 0


func request_load(spot: int) -> void:
	if not _requested.has(spot):
		_requested[spot] = 0
		if native != null:
			native.request_load(spot)


func finish_load(spot: int) -> void:
	_requested.erase(spot)
	if native != null:
		native.finish_load(spot)


## A pending holder remains empty even when STOP pauses its timer.
func load_requested(spot: int) -> bool:
	return _requested.has(spot)


const KIND_HELD: String = "held"
const KIND_PULSE: String = "pulse"

const MONITORS: Array[Dictionary] = [
	{
		"timer_id": "pin_count_closed_5s",
		"code": "EL",
		"kind": KIND_HELD,
		"limit_ms": 5000,
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-5", "section": "Section 6: Table 6-1. Error Display", "pdf_page": 5},
	},
	{
		"timer_id": "elevator_pulse_6s",
		"code": "EJ",
		"kind": KIND_PULSE,
		"limit_ms": 6000,
		"pulse_event": "elevator_pulsed",
		# gameplay_assumption: EC can only be pulsed while the shovels turn (p.6-12 EJ: "shovels not
		# rotating properly" is what EJ detects).
		"pulse_gate": {"component_id": "elevator.assembly", "field": "operational_status", "op": "eq", "value": "running"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
]

var _data: CoreData
## timer_id -> elapsed ms while armed.
var _elapsed: Dictionary = {}
var _armed: Dictionary = {}
var _tripped: Dictionary = {}
## Pulses a scene reported while the gate did not hold (for tests and the scenes' debugging).
var ignored_pulses: int = 0
var accepted_pulses: int = 0


func _init(data: CoreData, manual: bool = false, initial: StringName = &"running") -> void:
	_data = data
	manual_timing = manual
	load_ms = MANUAL_LOAD_MS if manual else LOAD_MS
	detector_ms = 0 if manual else LOAD_MS
	# ClassDB avoids a hard dependency for standalone Godot projects and legacy exports.
	if OS.get_environment("BOWLINGSIM_NATIVE") != "0" and ClassDB.class_exists(&"GsLaneController"):
		native = ClassDB.instantiate(&"GsLaneController") as RefCounted
		if not native.configure(String(initial), manual):
			push_error("Unknown native controller state %s" % initial)
			native = null
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		_elapsed[timer_id] = 0
		_armed[timer_id] = false
		_tripped[timer_id] = false


## True when `code` is a timer code watched here.
static func has_monitor(code: String) -> bool:
	return NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code) or code == "EL" or code == "EJ"


## The monitor definition of `code` (deep copy), or {}.
static func monitor_for(code: String, manual: bool = false) -> Dictionary:
	if NexgenCycle.is_load(code):
		return {"code": code, "timer_id": "pin_load_90s" if manual else "pin_load_40s",
			"limit_ms": MANUAL_LOAD_MS if manual else LOAD_MS, "kind": KIND_HELD}
	if NexgenCycle.is_detector_test(code):
		return {"code": code, "timer_id": "pin_detection_sample" if manual else "pin_detection_40s",
			"limit_ms": 0 if manual else LOAD_MS, "kind": "sample" if manual else KIND_HELD}
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return monitor.duplicate(true)
	return {}


## Codes with a monitor, in table order.
static func monitored_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for spot: int in range(1, 11):
		result.append("%02d" % spot)
	for code: int in range(50, 60):
		result.append(str(code))
	for monitor: Dictionary in MONITORS:
		result.append(str(monitor["code"]))
	return result


## Re-evaluates which monitors are armed after every settle.
## The diagnostic rack and normal loading use separate evidence. A loaded
## holder can still miss a standing pin. Resampling the same miss preserves time.
func update(store: ComponentStore, cpu_running: bool, missed_pin: int = 0) -> void:
	var detector := str(50 + missed_pin % 10) if missed_pin != 0 else ""
	if detector != _detector_code:
		_detector_code = detector
		_detector_ms = 0
	_loading = cpu_running
	for spot: int in _requested.keys():
		if store.get_field(NexgenCycle.holder(spot), &"sensor_state") == "closed":
			finish_load(spot)
		elif not cpu_running:
			_requested[spot] = 0
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		var armed: bool = cpu_running and Predicate.evaluate_all(_conditions(str(monitor["code"])), store, null)
		if not armed:
			_elapsed[timer_id] = 0
			_tripped[timer_id] = false
		_armed[timer_id] = armed
	if native != null:
		native.sample_inputs(cpu_running, _armed["pin_count_closed_5s"], _armed["elevator_pulse_6s"], missed_pin)


## Advances every armed monitor by `ms` (callers step to next_deadline_ms() so a monitor trips
## exactly at its limit). Returns true when a monitor tripped.
func advance(ms: int) -> bool:
	if native != null:
		return native.advance_ms(ms)
	var tripped_now: bool = false
	if ms <= 0:
		return false
	if not _detector_code.is_empty() and _detector_ms < detector_ms:
		_detector_ms = mini(detector_ms, _detector_ms + ms)
		tripped_now = _detector_ms == detector_ms
	if _loading:
		for spot: int in _requested:
			var elapsed: int = int(_requested[spot])
			_requested[spot] = mini(load_ms, elapsed + ms)
			if elapsed < load_ms and elapsed + ms >= load_ms:
				tripped_now = true
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		if not bool(_armed[timer_id]) or bool(_tripped[timer_id]):
			continue
		_elapsed[timer_id] = int(_elapsed[timer_id]) + ms
		if int(_elapsed[timer_id]) >= int(monitor["limit_ms"]):
			_tripped[timer_id] = true
			tripped_now = true
	return tripped_now


## Milliseconds until the next armed monitor trips, or -1 when none is counting.
func next_deadline_ms() -> int:
	if native != null:
		return native.deadline_ms()
	var best: int = -1
	if not _detector_code.is_empty() and _detector_ms < detector_ms:
		best = detector_ms - _detector_ms
	if _loading:
		for spot: int in _requested:
			var left_ms: int = load_ms - int(_requested[spot])
			if left_ms > 0 and (best < 0 or left_ms < best):
				best = left_ms
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		if not bool(_armed[timer_id]) or bool(_tripped[timer_id]):
			continue
		var left: int = maxi(0, int(monitor["limit_ms"]) - int(_elapsed[timer_id]))
		if best < 0 or left < best:
			best = left
	return best


## A reported pulse (e.g. elevator_pulsed). Returns true when a monitor accepted it (and was
## reset); false when no monitor listens to `event` or its gate does not hold.
func pulse(event: StringName, store: ComponentStore) -> bool:
	var accepted: bool = false
	var listened: bool = false
	for monitor: Dictionary in MONITORS:
		if str(monitor.get("pulse_event", "")) != String(event):
			continue
		listened = true
		var turning := Predicate.evaluate(monitor["pulse_gate"], store, null)
		if native != null:
			accepted = native.ec_pulse(turning)
			break
		if not turning:
			continue
		var timer_id: String = str(monitor["timer_id"])
		_elapsed[timer_id] = 0
		_tripped[timer_id] = false
		accepted = true
	if listened:
		if accepted:
			accepted_pulses += 1
		else:
			ignored_pulses += 1
	return accepted


func is_tripped(code: String) -> bool:
	if NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code):
		var limit := load_ms if NexgenCycle.is_load(code) else detector_ms
		return is_armed(code) and elapsed_ms(code) >= limit
	if native != null:
		return is_armed(code) and elapsed_ms(code) >= (5000 if code == "EL" else 6000)
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return bool(_tripped[str(monitor["timer_id"])])
	return false


func is_armed(code: String) -> bool:
	if NexgenCycle.is_detector_test(code):
		return _detector_code == code
	if NexgenCycle.is_load(code):
		return _loading and _requested.has(int(code))
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return bool(_armed[str(monitor["timer_id"])])
	return false


## Elapsed ms of `code`'s monitor (0 when unknown or disarmed).
func elapsed_ms(code: String) -> int:
	if native != null:
		if NexgenCycle.is_load(code):
			return native.elapsed_ms(int(code) - 1)
		if NexgenCycle.is_detector_test(code):
			return native.elapsed_ms(NATIVE_DETECTOR) if code == _detector_code else 0
		if code == "EL" or code == "EJ":
			return native.elapsed_ms(NATIVE_COUNT if code == "EL" else NATIVE_EC)
		return 0
	if NexgenCycle.is_detector_test(code):
		return _detector_ms if _detector_code == code else 0
	if NexgenCycle.is_load(code):
		return int(_requested.get(int(code), 0))
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return int(_elapsed[str(monitor["timer_id"])])
	return 0


func snapshot() -> Dictionary:
	var timers: Dictionary = {}
	if not _detector_code.is_empty():
		timers["pin_detection_sample" if manual_timing else "pin_detection_40s"] = {"code": _detector_code, "elapsed_ms": elapsed_ms(_detector_code)}
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		var code := str(monitor["code"])
		timers[timer_id] = {"armed": _armed[timer_id], "elapsed_ms": elapsed_ms(code), "tripped": is_tripped(code)}
	var loads: Dictionary = {}
	for spot: int in _requested:
		loads[spot] = elapsed_ms("%02d" % spot)
	return {"load_requests": loads, "accepted_pulses": accepted_pulses, "ignored_pulses": ignored_pulses, "timers": timers}


func _conditions(code: String) -> Array:
	var entry: Dictionary = _data.error_codes.get(code, {})
	var conditions: Variant = entry.get("sensor_conditions", [])
	return conditions if conditions is Array else []
