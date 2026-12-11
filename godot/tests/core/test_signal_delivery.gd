extends GutTest
## "Core -> scenes" signals arrive once the input has settled (fault_raised after the CPU stop,
## docs/EVENTS.md), and inputs sent from a listener are queued and processed after the current
## one, so a live run with re-entrant listeners and its replay agree.

var _sim: LaneSimulation = null
var _seen: Array = []
## Input a listener sends back into the simulation: {"event": StringName, "payload": Dictionary}.
var _nested: Dictionary = {}


func before_each() -> void:
	_sim = null
	_seen = []
	_nested = {}


func after_each() -> void:
	_sim = null


func _on_fault_raised(code: String) -> void:
	_seen.append(["fault_raised", code, String(_sim.state()), _sim.trouble_light])
	if not _nested.is_empty():
		_sim.handle_event(_nested["event"], _nested["payload"])
		_seen.append(["after the nested call", String(_sim.state())])


func _on_trouble_light_changed(on: bool) -> void:
	if not on:
		var accepted: bool = _sim.inject_incident("J1", "ts1_adjust", 0)
		_seen.append(["incident queued", accepted, String(_sim.state())])


func _replayed(sim: LaneSimulation) -> LaneSimulation:
	return LaneSimulation.replay(CoreTestSupport.data(), sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)


func test_a_fault_raised_listener_sees_the_stop() -> void:
	_sim = CoreTestSupport.new_sim(1)
	_sim.force_fault("J1", "foreign_object", 0)
	_sim.fault_raised.connect(_on_fault_raised)
	_sim.handle_event(&"ball_detected")
	assert_eq(_seen, [["fault_raised", "J1", "stopped_fault", true]], "state and trouble light already moved (p.6-3)")


func test_a_stop_sent_from_a_fault_listener_is_queued_and_replays() -> void:
	_sim = CoreTestSupport.new_sim(1)
	_sim.force_fault("J1", "foreign_object", 0)
	_nested = {"event": &"stop_run_changed", "payload": {"run": false}}
	_sim.fault_raised.connect(_on_fault_raised)
	_sim.handle_event(&"ball_detected")
	assert_eq(_seen[1], ["after the nested call", "stopped_fault"], "the nested input waits for the current one")
	assert_eq(_sim.state(), &"clearing", "cpu_stop, then begin_clearing_front")
	assert_true(_sim.trouble_light, "the CPU stop turned the trouble light on")
	assert_eq(_sim.event_log.size(), 3)
	assert_eq((_sim.event_log[1] as Dictionary)["event"], "ball_detected")
	assert_eq((_sim.event_log[2] as Dictionary)["event"], "stop_run_changed", "logged in processing order")
	var replayed: LaneSimulation = _replayed(_sim)
	assert_eq(replayed.state(), &"clearing")
	assert_eq(JSON.stringify(replayed.snapshot()), JSON.stringify(_sim.snapshot()))


func test_an_incident_from_a_listener_is_queued_and_replays() -> void:
	_sim = CoreTestSupport.new_sim(3)
	_sim.force_fault("J1", "foreign_object", 0)
	_sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_front(_sim)
	CoreTestSupport.interact(_sim, "table.swing_shaft", "clear_obstruction")
	_sim.trouble_light_changed.connect(_on_trouble_light_changed)
	CoreTestSupport.restart_front(_sim)
	assert_eq(_seen, [["incident queued", true, "running"]], "queued while the restart settles")
	assert_eq(_sim.state(), &"stopped_fault", "the incident ran after the restart")
	assert_eq(_sim.diagnostics.actual_fault.cause_id, "ts1_adjust")
	assert_eq((_sim.event_log.back() as Dictionary)["event"], LaneSimulation.INCIDENT_EVENT)
	var replayed: LaneSimulation = _replayed(_sim)
	assert_eq(JSON.stringify(replayed.snapshot()), JSON.stringify(_sim.snapshot()))
