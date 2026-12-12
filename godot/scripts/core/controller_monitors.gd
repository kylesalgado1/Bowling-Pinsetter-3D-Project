class_name ControllerMonitors
extends RefCounted
## The Pinsetter CPU's watchdog timers for one lane (docs/adr/0005): the timer codes EL and EJ.
##
## They sit beside SensorModel in layer 2 of the three-layer rule (docs/adr/0003): their inputs
## are switch readings, derived part states and reported pulses, never a root condition or a code.
## DiagnosticEngine derives a monitored code only when its registry sensor_conditions hold AND its
## monitor has tripped, so EL and EJ are never raised by a reading alone, and never set directly.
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


func _init(data: CoreData) -> void:
	_data = data
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		_elapsed[timer_id] = 0
		_armed[timer_id] = false
		_tripped[timer_id] = false


## True when `code` is a timer code watched here.
static func has_monitor(code: String) -> bool:
	return not monitor_for(code).is_empty()


## The monitor definition of `code` (deep copy), or {}.
static func monitor_for(code: String) -> Dictionary:
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return monitor.duplicate(true)
	return {}


## Codes with a monitor, in table order.
static func monitored_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for monitor: Dictionary in MONITORS:
		result.append(str(monitor["code"]))
	return result


## Re-evaluates which monitors are armed (after every settle). `cpu_running`: the machine is in
## the running state, the only state whose CPU watches these timers (gameplay_assumption: the
## operating cycle is TODO(UNVERIFIED)).
func update(store: ComponentStore, cpu_running: bool) -> void:
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		var armed: bool = cpu_running and Predicate.evaluate_all(_conditions(str(monitor["code"])), store, null)
		if not armed:
			_elapsed[timer_id] = 0
			_tripped[timer_id] = false
		_armed[timer_id] = armed


## Advances every armed monitor by `ms` (callers step to next_deadline_ms() so a monitor trips
## exactly at its limit). Returns true when a monitor tripped.
func advance(ms: int) -> bool:
	var tripped_now: bool = false
	if ms <= 0:
		return false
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
	var best: int = -1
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
		if not Predicate.evaluate(monitor["pulse_gate"], store, null):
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
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return bool(_tripped[str(monitor["timer_id"])])
	return false


func is_armed(code: String) -> bool:
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return bool(_armed[str(monitor["timer_id"])])
	return false


## Elapsed ms of `code`'s monitor (0 when unknown or disarmed).
func elapsed_ms(code: String) -> int:
	for monitor: Dictionary in MONITORS:
		if str(monitor["code"]) == code:
			return int(_elapsed[str(monitor["timer_id"])])
	return 0


func snapshot() -> Dictionary:
	var timers: Dictionary = {}
	for monitor: Dictionary in MONITORS:
		var timer_id: String = str(monitor["timer_id"])
		timers[timer_id] = {"armed": _armed[timer_id], "elapsed_ms": _elapsed[timer_id], "tripped": _tripped[timer_id]}
	return {"accepted_pulses": accepted_pulses, "ignored_pulses": ignored_pulses, "timers": timers}


func _conditions(code: String) -> Array:
	var entry: Dictionary = _data.error_codes.get(code, {})
	var conditions: Variant = entry.get("sensor_conditions", [])
	return conditions if conditions is Array else []
