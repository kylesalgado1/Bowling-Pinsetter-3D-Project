class_name TelemetryRecorder
extends Node
## What the four machines have shown since the session began: contact edges, drive runs, cycles,
## stops, repairs and restarts. It is the one source for the workstation's instruments.
##
## Every entry is something a technician could read or watch at the machine. The machine signals also
## carry hidden repair facts (docs/EVENTS.md), so contact readings and the turning of three drives are
## picked by name and nothing else is kept.
##
## The recorder only listens. It never calls into the core to change anything, creates no physics body
## and does no work in the physics tick beyond appending to a list. Every list has a fixed limit.
##
## Two clocks go into every entry. `ms` is the simulation clock and restarts with the lane. `at` is the
## wall clock in Unix seconds. A `clock` entry marks each pause and change of speed, so simulated
## durations are never mistaken for real ones.

signal event_added(event: Dictionary)

const GROUP: StringName = &"telemetry_recorder"
const LANES: int = 4
const MAX_EVENTS: int = 1500
const MAX_CYCLES: int = 60
const MAX_EDGES: int = 128
const MAX_RUNS: int = 200
const MAX_RATES: int = 300
const SAMPLE_S: float = 0.1
## Entry kinds that belong in the maintenance history. Contact and drive entries are kept per lane, and
## a snapshot (every contact as the session begins) only matters to the backend.
const HISTORY: Array[StringName] = [&"session", &"state", &"fault", &"step", &"verification", &"cycle_stopped", &"clock"]
const DRIVES: Array[StringName] = [&"table", &"sweep", &"elevator", &"distributor", &"accelerator"]
const TURNING: Dictionary[StringName, StringName] = {
	&"elevator.assembly": &"elevator", &"distributor.motor": &"distributor", &"ball_accelerator.motor": &"accelerator",
}
const STROKES: Dictionary[StringName, Array] = {
	&"table": [&"table.assembly", [&"lower_to_detect", &"lower_to_set", &"respot"]],
	&"sweep": [&"sweep.assembly", [&"sweep_once", &"raise_waiting"]],
}


class LaneRecord:
	## [{number, kind, start_ms, duration_ms, result, at}], newest last. result is "" for a full cycle.
	var cycles: Array[Dictionary] = []
	## Contact id: [[ms, closed], …], newest last. The first entry is the reading at the start.
	var edges: Dictionary[StringName, Array] = {}
	## Drive: [[from_ms, to_ms], …]. to_ms is -1 while the drive runs.
	var runs: Dictionary[StringName, Array] = {}
	var run_ms: Dictionary[StringName, int] = {}
	var starts: Dictionary[StringName, int] = {}
	## Elevator pulses per minute, one value for each simulated second.
	var pulse_rate: Array[Vector2i] = []
	var cycle_count: int = 0
	var cycle_ms_total: int = 0
	var full_cycles: int = 0
	## Code: how often the machine stopped with it.
	var stops: Dictionary[String, int] = {}
	var cycle_start_ms: int = -1
	var stopped_since_ms: int = -1
	var stopped_ms: int = 0
	var steps_seen: int = 0
	var pulses: Array[int] = []


var session: Dictionary = {}
var events: Array[Dictionary] = []
var records: Array[LaneRecord] = []
## Entries dropped because a list was full (the oldest go first).
var dropped: int = 0

var _lane: LaneController = null
var _floor: BowlingLane = null
var _next: int = 1
var _wait: float = 0.0
var _finished: Array[bool] = [false, false, false, false]
var _paused: bool = false
var _rate: float = 1.0
var _pulse_counts: Array[int] = [0, 0, 0, 0]
var _pulse_second: int = -1


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> TelemetryRecorder:
	return tree.get_first_node_in_group(GROUP) as TelemetryRecorder


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i: int in LANES:
		records.append(LaneRecord.new())


## Starts recording a hall whose machines exist.
func watch(hall: BowlingLane) -> void:
	_floor = hall
	_lane = hall.controller
	_lane.machine_component_changed.connect(_on_component)
	_lane.machine_phase_changed.connect(_on_phase)
	_lane.machine_fault_raised.connect(_on_fault)
	_lane.machine_verification_changed.connect(_on_verification)
	_lane.lane_started.connect(_begin)
	for i: int in LANES:
		_floor.cycles[i].cycle_finished.connect(_on_cycle_finished.bind(i))
	_begin()


func lane(number: int) -> LaneRecord:
	return records[number - 1]


func now_ms() -> int:
	return _lane.clock_ms() if _lane != null else 0


## The newest entries first, of the given lane (0 for all) and at most `count` of them.
func history(count: int, number: int = 0, skip: int = 0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for i: int in range(events.size() - 1, -1, -1):
		var event: Dictionary = events[i]
		if number != 0 and int(event["lane"]) != 0 and int(event["lane"]) != number:
			continue
		if skip > 0:
			skip -= 1
			continue
		result.append(event)
		if result.size() == count:
			break
	return result


## Full cycles' mean duration in milliseconds, -1 before the first one.
func mean_cycle_ms(number: int) -> int:
	var record: LaneRecord = lane(number)
	return roundi(float(record.cycle_ms_total) / record.full_cycles) if record.full_cycles > 0 else -1


func stop_count(number: int) -> int:
	var total: int = 0
	for code: String in lane(number).stops:
		total += lane(number).stops[code]
	return total


## Share of the session the machine was not stopped (0 to 1).
func availability(number: int) -> float:
	var now: int = now_ms()
	if now <= 0:
		return 1.0
	var record: LaneRecord = lane(number)
	var down: int = record.stopped_ms + (now - record.stopped_since_ms if record.stopped_since_ms >= 0 else 0)
	return clampf(1.0 - float(down) / now, 0.0, 1.0)


## Share of the last `window_ms` a drive ran (0 to 1).
func duty(number: int, drive: StringName, window_ms: int) -> float:
	var now: int = now_ms()
	var from: int = maxi(0, now - window_ms)
	if now <= from:
		return 0.0
	var on: int = 0
	for run: Array in lane(number).runs[drive]:
		var end: int = now if int(run[1]) < 0 else int(run[1])
		on += maxi(0, end - maxi(from, int(run[0])))
	return clampf(float(on) / (now - from), 0.0, 1.0)


func is_running(number: int, drive: StringName) -> bool:
	var list: Array = lane(number).runs[drive]
	return not list.is_empty() and int((list[-1] as Array)[1]) < 0


func _begin() -> void:
	# A session in which nothing happened leaves no line behind.
	if not events.is_empty() and events[-1]["kind"] == "session":
		events.pop_back()
	session = {
		"id": _new_id(), "mode": String(Config.game_mode), "level": String(Config.assistance_level),
		"seed": Config.rng_seed, "at": Time.get_unix_time_from_system(),
	}
	_pulse_second = -1
	for i: int in LANES:
		var record: LaneRecord = LaneRecord.new()
		records[i] = record
		_finished[i] = false
		_pulse_counts[i] = _lane.ec_pulses_sent[i]
		for drive: StringName in DRIVES:
			record.runs[drive] = []
			record.run_ms[drive] = 0
			record.starts[drive] = 0
		var readings: Dictionary = _lane.sensor_readings(i + 1)
		for id: String in readings:
			record.edges[StringName(id)] = [[now_ms(), readings[id] == "closed"]]
		record.steps_seen = _lane.completed_steps(i + 1).size()
	_note(&"session", 0, {"mode": session["mode"], "level": session["level"], "seed": session["seed"]})
	for i: int in LANES:
		var contacts: Dictionary[String, bool] = {}
		for id: StringName in records[i].edges:
			contacts[String(id)] = (records[i].edges[id][0] as Array)[1]
		_note(&"snapshot", i + 1, {"contacts": contacts})


static func _new_id() -> String:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	var hex: String = bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20)]


func _note(kind: StringName, number: int, data: Dictionary) -> void:
	var event: Dictionary = {"id": _next, "session_id": session.get("id", ""), "ms": now_ms(), "at": Time.get_unix_time_from_system(), "lane": number, "kind": String(kind)}
	event.merge(data)
	_next += 1
	if HISTORY.has(kind):
		if events.size() >= MAX_EVENTS:
			events.pop_front()
			dropped += 1
		events.append(event)
	event_added.emit(event)


func _on_component(number: int, id: StringName, field: StringName, value: Variant) -> void:
	var record: LaneRecord = records[number - 1]
	if field == ComponentStore.FIELD_SENSOR_STATE and record.edges.has(id):
		var list: Array = record.edges[id]
		var closed: bool = str(value) == "closed"
		if (list[-1] as Array)[1] == closed:
			return
		if list.size() >= MAX_EDGES:
			list.pop_front()
		list.append([now_ms(), closed])
		_note(&"contact", number, {"component_id": String(id), "closed": closed})
	elif field == ComponentStore.FIELD_OPERATIONAL_STATUS and TURNING.has(id):
		_drive(number, TURNING[id], str(value) == "running")


func _drive(number: int, drive: StringName, on: bool) -> void:
	var record: LaneRecord = records[number - 1]
	if on == is_running(number, drive):
		return
	var list: Array = record.runs[drive]
	if on:
		if list.size() >= MAX_RUNS:
			list.pop_front()
		list.append([now_ms(), -1])
		record.starts[drive] += 1
	else:
		var run: Array = list[-1]
		run[1] = now_ms()
		record.run_ms[drive] += int(run[1]) - int(run[0])
	_note(&"drive", number, {"drive": String(drive), "running": on})


func _on_phase(number: int, from_state: StringName, to_state: StringName) -> void:
	var record: LaneRecord = records[number - 1]
	var down: bool = MachineStatus.STOPPED.has(to_state)
	if down and record.stopped_since_ms < 0:
		record.stopped_since_ms = now_ms()
	elif not down and record.stopped_since_ms >= 0:
		record.stopped_ms += now_ms() - record.stopped_since_ms
		record.stopped_since_ms = -1
	_note(&"state", number, {"from": String(from_state), "to": String(to_state)})


func _on_fault(number: int, code: String) -> void:
	var record: LaneRecord = records[number - 1]
	record.stops[code] = record.stops.get(code, 0) + 1
	_note(&"fault", number, {"code": code})


func _on_verification(number: int, code: String, status: StringName) -> void:
	_note(&"verification", number, {"code": code, "status": String(status)})


func _on_cycle_finished(index: int) -> void:
	_finished[index] = true


func _process(delta: float) -> void:
	if _floor == null:
		return
	_clock()
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = SAMPLE_S
	for i: int in LANES:
		_sample_cycle(i)
		_sample_strokes(i)
		_sample_steps(i)
	_sample_pulses()


func _clock() -> void:
	if get_tree().paused == _paused and is_equal_approx(Engine.time_scale, _rate):
		return
	_paused = get_tree().paused
	_rate = Engine.time_scale
	_note(&"clock", 0, {"paused": _paused, "rate": _rate})


func _sample_cycle(i: int) -> void:
	var record: LaneRecord = records[i]
	var cycle: PinsetterCycle = _floor.cycles[i]
	var now: int = now_ms()
	if record.cycle_start_ms >= 0 and (_finished[i] or not cycle.running):
		var whole: bool = _finished[i]
		var code: String = _lane.displayed_code(i + 1)
		var entry: Dictionary = {"number": record.cycle_count, "kind": cycle.last_kind, "start_ms": record.cycle_start_ms,
			"duration_ms": now - record.cycle_start_ms, "result": "" if whole else (code if not code.is_empty() else "cut"),
			"at": Time.get_unix_time_from_system()}
		record.cycle_start_ms = -1
		if record.cycles.size() >= MAX_CYCLES:
			record.cycles.pop_front()
		record.cycles.append(entry)
		if whole:
			record.full_cycles += 1
			record.cycle_ms_total += int(entry["duration_ms"])
		_note(&"cycle" if whole else &"cycle_stopped", i + 1, {"cycle": entry["kind"], "duration_ms": entry["duration_ms"], "result": entry["result"]})
	_finished[i] = false
	if cycle.running and record.cycle_start_ms < 0:
		record.cycle_count += 1
		record.cycle_start_ms = now


func _sample_strokes(i: int) -> void:
	var driver: MotionDriver = _floor.views[i].driver
	for drive: StringName in STROKES:
		var on: bool = false
		if not driver.paused:
			for action: StringName in STROKES[drive][1]:
				on = on or driver.is_active(STROKES[drive][0], action)
		_drive(i + 1, drive, on)


## The core names the validated steps of the open case. A new one becomes a history entry.
func _sample_steps(i: int) -> void:
	var record: LaneRecord = records[i]
	if not _lane.is_case_open(i + 1) and record.steps_seen == 0:
		return
	var steps: Array = _lane.completed_steps(i + 1)
	if steps.size() > record.steps_seen:
		for step: Dictionary in steps.slice(record.steps_seen):
			_note(&"step", i + 1, {"code": _lane.case_code(i + 1), "procedure_id": str(step["procedure_id"]), "step_id": str(step["step_id"])})
	record.steps_seen = steps.size()


## Elevator pulses per minute, over the last ten simulated seconds.
func _sample_pulses() -> void:
	var now: int = now_ms()
	for i: int in LANES:
		var record: LaneRecord = records[i]
		var count: int = _lane.ec_pulses_sent[i]
		for pulse: int in mini(maxi(0, count - _pulse_counts[i]), 8):
			record.pulses.append(now)
		_pulse_counts[i] = count
		while not record.pulses.is_empty() and record.pulses[0] < now - 10000:
			record.pulses.pop_front()
	var second: int = floori(now / 1000.0)
	if second == _pulse_second:
		return
	_pulse_second = second
	for i: int in LANES:
		var record: LaneRecord = records[i]
		if record.pulse_rate.size() >= MAX_RATES:
			record.pulse_rate.pop_front()
		record.pulse_rate.append(Vector2i(second, record.pulses.size() * 6))
