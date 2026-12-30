class_name LanePair
extends RefCounted
## The two pinsetters of a lane pair that share one Nexgen Controller and one ball accelerator
## (Figure 6-1, p.6-3: LEFT LANE / RIGHT LANE controls; BA, p.6-12), for code BA (docs/adr/0005).
##
## Each lane is a full LaneSimulation; both are built on one two-slot AcceleratorLink. Every input
## goes through this facade with the lane index (0 = left, 1 = right, gameplay_assumption), then the
## pair settles. A common trip stops both pinsetters. A lane-entry trip is
## reported only on that lane while it still shares the return. The pair owns the
## clock: advance_time steps both lanes' watchdogs and the accelerator's both-lanes-off wait to
## each deadline.
##
## BA clear sequence (Kyle, field_experience): fix the cause (check the AS cable is plugged in, no
## jam in the accelerator), turn both lanes off (STOP/RUN at STOP on each lane), wait 5 seconds,
## turn both back on. Turning a lane on before the wait is over derives BA again on its restart.
##
## GS-X Safety Power Controller (docs/adr/0006): one controller serves both pinsetters of the pair
## (bb_om_47_902005_gbr p.12, p.15). The pair shares a two-slot SafetyPowerController the same way
## as the accelerator link: an operator event (main power, lockout, restart, e-stop) goes to one
## lane and is logged there; the other lane settles against the new controller state. Each lane
## pushes its own readings of the interlocks and the photo sensor; one open interlock in either
## lane's store trips the contactors for both.
##
## Replay: input_log holds the pair's inputs in order ({"lane": int, "entry": <lane event_log entry>} or
## {"clock": true, "ms": int}); LanePair.replay rebuilds an identical pair. A lane's own event_log
## alone does not replay a paired lane (the partner's effect on the shared accelerator is missing).

const LANE_COUNT: int = 2
## Bound on the settle loop (each pass can only stop lanes or clear nothing new).
const MAX_SYNC_PASSES: int = 8

var link: AcceleratorLink
var power: SafetyPowerController
var lanes: Array[LaneSimulation] = []
var input_log: Array = []
var clock_ms: int = 0


## Lane i is seeded seed_value + i (gameplay_assumption: independent fault draws per lane).
func _init(core_data: CoreData, seed_value: int, game_mode: StringName = &"center_operations", start_state: StringName = &"running", manual_timing: bool = false) -> void:
	link = AcceleratorLink.new(LANE_COUNT)
	power = SafetyPowerController.new(LANE_COUNT)
	for i: int in LANE_COUNT:
		lanes.append(LaneSimulation.new(core_data, seed_value + i, game_mode, start_state, link, i, power, manual_timing))
	_sync()


static func replay(core_data: CoreData, seed_value: int, game_mode: StringName, start_state: StringName, entries: Array, manual_timing: bool = false) -> LanePair:
	var pair: LanePair = LanePair.new(core_data, seed_value, game_mode, start_state, manual_timing)
	for item: Variant in entries:
		var record: Dictionary = item
		if bool(record.get("clock", false)):
			pair.advance_time_ms(int(record["ms"]))
			continue
		var lane: int = int(record["lane"])
		var entry: Dictionary = record["entry"]
		var payload: Dictionary = entry.get("payload", {})
		var event: String = str(entry.get("event", ""))
		if bool(entry.get("developer", false)) and event == LaneSimulation.DEVELOPER_FORCE_FAULT:
			pair.force_fault(lane, str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		elif bool(entry.get("incident", false)) and event == LaneSimulation.INCIDENT_EVENT:
			pair.inject_incident(lane, str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		else:
			pair.handle_event(lane, StringName(event), payload)
	return pair


func lane(index: int) -> LaneSimulation:
	return lanes[index]


func handle_event(index: int, event: StringName, payload: Dictionary = {}) -> void:
	var sim: LaneSimulation = lanes[index]
	var before: int = sim.event_log.size()
	sim.handle_event(event, payload)
	_log_new(index, before)
	_sync()


func force_fault(index: int, code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	var sim: LaneSimulation = lanes[index]
	var before: int = sim.event_log.size()
	var ok: bool = sim.force_fault(code, cause_id, variant_index)
	_log_new(index, before)
	_sync()
	return ok


## force_fault by variant id (LaneSimulation.force_variant), logged in the pair's input_log.
func force_variant(index: int, code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		lanes[index].faults.last_error = "code %s has no variant '%s'" % [code, variant_id]
		return false
	return force_fault(index, code, str(found["cause_id"]), int(found["variant_index"]))


func inject_incident(index: int, code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	var sim: LaneSimulation = lanes[index]
	var before: int = sim.event_log.size()
	var ok: bool = sim.inject_incident(code, cause_id, variant_index)
	_log_new(index, before)
	_sync()
	return ok


func inject_variant(index: int, code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		lanes[index].last_event_error = "incident refused: code %s has no variant '%s'" % [code, variant_id]
		return false
	return inject_incident(index, code, str(found["cause_id"]), int(found["variant_index"]))


## STOP/RUN of one lane (p.6-3 step 1, p.6-6 step 5).
func set_run(index: int, run: bool) -> void:
	handle_event(index, &"stop_run_changed", {"run": run})


## STOP/RUN of both lanes, left then right.
func set_run_both(run: bool) -> void:
	for i: int in LANE_COUNT:
		set_run(i, run)


func advance_time(seconds: float) -> bool:
	if is_nan(seconds) or is_inf(seconds) or seconds < 0.0:
		push_error("LanePair: advance_time needs a finite number >= 0, got %s" % str(seconds))
		return false
	return advance_time_ms(roundi(seconds * 1000.0))


## Steps both lanes and the shared accelerator to each deadline (see LaneSimulation._advance).
func advance_time_ms(ms: int) -> bool:
	if ms < 0:
		push_error("LanePair: advance_time needs ms >= 0, got %d" % ms)
		return false
	input_log.append({"clock": true, "ms": ms})
	var remaining: int = ms
	while remaining > 0:
		var step: int = remaining
		for deadline: int in _deadlines():
			if deadline > 0 and deadline < step:
				step = deadline
		link.advance(step)
		for sim: LaneSimulation in lanes:
			sim.step_clock(step)
		clock_ms += step
		remaining -= step
		_sync()
	return true


## The lane whose store holds the accelerator's cause condition (the lane where the fault was
## raised), or 0 when neither does. The accelerator is one physical assembly per pair, but each
## lane keeps its own ComponentStore (gameplay_assumption, docs/adr/0005): route inspections and
## repairs of ball_accelerator.* to this lane.
func accelerator_owner() -> int:
	for i: int in LANE_COUNT:
		if AcceleratorLink.lane_fault(lanes[i].store) or AcceleratorLink.obstructed(lanes[i].store):
			return i
	if link.trip_slot >= 0:
		return link.trip_slot
	return 0


## A jam on one side must not hide an unplugged AS lead on the other.
func as_owner() -> int:
	for i: int in LANE_COUNT:
		var circuit := lanes[i].service
		if circuit.unplugged(LaneSimulation.ServiceCircuit.AS_LEAD) or circuit.terminal_open(LaneSimulation.ServiceCircuit.AS_LEAD):
			return i
	return accelerator_owner()


func states() -> Array[StringName]:
	var result: Array[StringName] = []
	for sim: LaneSimulation in lanes:
		result.append(sim.state())
	return result


func displayed_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for sim: LaneSimulation in lanes:
		result.append(sim.displayed_code())
	return result


func snapshot() -> Dictionary:
	var lane_snapshots: Array = []
	for sim: LaneSimulation in lanes:
		lane_snapshots.append(sim.snapshot())
	return {"clock_ms": clock_ms, "lanes": lane_snapshots, "link": link.snapshot(), "log_size": input_log.size(), "power": power.snapshot()}


func _deadlines() -> Array[int]:
	var result: Array[int] = [link.next_deadline_ms()]
	for sim: LaneSimulation in lanes:
		result.append(sim.monitors.next_deadline_ms())
		result.append(sim.service.next_edge_ms())
	return result


func _log_new(index: int, before: int) -> void:
	var sim: LaneSimulation = lanes[index]
	for i: int in range(before, sim.event_log.size()):
		input_log.append({"lane": index, "entry": (sim.event_log[i] as Dictionary).duplicate(true)})


## Settles every lane whose view of the shared accelerator is out of date, until none is.
func _sync() -> void:
	for pass_index: int in MAX_SYNC_PASSES:
		var settled_any: bool = false
		for sim: LaneSimulation in lanes:
			if sim.needs_accelerator_sync():
				sim.sync_accelerator()
				settled_any = true
		if not settled_any:
			lanes[0].probabilities.observe_partner(lanes[0], lanes[1])
			return
	push_error("LanePair: the shared accelerator did not settle in %d passes" % MAX_SYNC_PASSES)
