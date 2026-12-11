extends GutTest
## Pins the assistant context snapshot shared with the backend (docs/adr/0002, 0004).
## Real snapshots from LaneSimulation.context_snapshot at every J1 repair stage and every level are
## compared with backend/tests/fixtures/godot_context_snapshots.json, which the backend validates
## with its request model (backend/tests/test_godot_snapshots.py). Both sides therefore test the
## same JSON. To regenerate the fixture after an intended change, run:
##   BOWLINGSIM_WRITE_CONTEXT_FIXTURE=$PWD/backend/tests/fixtures/godot_context_snapshots.json \
##     godot/tests/core/run_tests.sh -gselect=test_context_fixture
## (run_tests.sh copies the fixture to res://fixtures/.)

const FIXTURE_PATH: String = "res://fixtures/godot_context_snapshots.json"
const WRITE_ENV: String = "BOWLINGSIM_WRITE_CONTEXT_FIXTURE"
const SCENE: Dictionary = {"lane_id": "lane_01", "player_location": "mechanic_area", "camera_target": "table.switch_ts1", "selected_tool": "ohmmeter"}
const LEVELS: Array = [["beginner", false], ["beginner", true], ["intermediate", false], ["expert", false]]


func _capture(stages: Array, stage: String, sim: LaneSimulation) -> void:
	for level: Array in LEVELS:
		var label: String = "%s/%s%s" % [stage, level[0], "+reveal" if level[1] else ""]
		var ctx: Dictionary = sim.context_snapshot(StringName(level[0]), bool(level[1]), SCENE)
		assert_eq(CoreTestSupport.json_problem(ctx), "", label)
		stages.append({"stage": label, "context": ctx})


## The wrong-alternative path of j1_ts1_short: the wiring is shorted, the switch is replaced first.
func _build_stages() -> Array:
	var stages: Array = []
	var sim: LaneSimulation = CoreTestSupport.new_sim(4242)
	assert_true(sim.force_fault("J1", "ts1_short", 1))
	sim.handle_event(&"ball_detected")
	assert_eq(sim.displayed_code(), "J1")
	_capture(stages, "stopped_j1", sim)

	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter").allowed)
	_capture(stages, "measured_switch_ok", sim)

	var wrong: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "replace")
	assert_true(wrong.allowed and wrong.validated, "a documented alternative is allowed and validated")
	assert_eq(CoreTestSupport.sensor(sim, "table.switch_ts1"), "closed", "the shorted wiring still makes TS1")
	_capture(stages, "wrong_alternative_done", sim)

	CoreTestSupport.restart_front(sim)
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_eq(sim.state(), &"stopped_fault", "the CPU stops again")
	assert_eq(sim.displayed_code(), "J1")
	_capture(stages, "verification_failed", sim)

	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "wiring.switch_ts1", "measure", "ohmmeter").allowed)
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J1", "cause_id": "ts1_short"})
	var right: InteractionResult = CoreTestSupport.interact(sim, "wiring.switch_ts1", "replace")
	assert_true(right.allowed and right.validated, "the other alternative stays open after a failed test cycle")
	for progress: Dictionary in sim.validator.repair_progress("J1"):
		assert_true(int(progress["completed"]) <= int(progress["total"]), str(progress))
	_capture(stages, "both_alternatives_done", sim)

	CoreTestSupport.restart_front(sim)
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.state(), &"running")
	_capture(stages, "recovered", sim)

	var cycling: LaneSimulation = CoreTestSupport.new_sim(7)
	CoreTestSupport.isolate_front(cycling)
	cycling.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(cycling.state(), &"machine_cycling_diagnostics")
	_capture(stages, "cycling_in_diagnostics", cycling)
	return stages


func test_snapshots_match_the_backend_fixture() -> void:
	var stages: Array = _build_stages()
	var text: String = JSON.stringify(stages, "  ", true)
	var out: String = OS.get_environment(WRITE_ENV)
	if out != "":
		var file: FileAccess = FileAccess.open(out, FileAccess.WRITE)
		assert_not_null(file, "can write %s" % out)
		if file != null:
			file.store_string(text + "\n")
			file.close()
		return
	assert_true(FileAccess.file_exists(FIXTURE_PATH), "fixture copied by run_tests.sh")
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE_PATH))
	var actual: Variant = JSON.parse_string(text)
	assert_eq(JSON.stringify(actual, "", true), JSON.stringify(expected, "", true),
		"snapshots changed: regenerate the fixture (see the header) and rerun the backend tests")
