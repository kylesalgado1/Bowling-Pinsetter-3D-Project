extends GutTest
## Pins the assistant context snapshot shared with the backend (docs/adr/0002, 0004).
## Real snapshots from LaneSimulation.context_snapshot at every J1 repair stage (and the J2 stages of
## a three-way alternative group, j2_table_height, and EL, EJ and BA stopped) and every level are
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

	_build_j2_stages(stages)
	_build_el_ej_ba_stages(stages)
	_build_gsx_power_stages(stages)

	var cycling: LaneSimulation = CoreTestSupport.new_sim(7)
	CoreTestSupport.isolate_front(cycling)
	cycling.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(cycling.state(), &"machine_cycling_diagnostics")
	_capture(stages, "cycling_in_diagnostics", cycling)
	return stages


## The three-way alternative group of j2_table_height (ADR 0001): Angle "1" is out of adjustment,
## Angle "2" is adjusted first, the test cycle fails, then Angle "1" is adjusted.
func _build_j2_stages(stages: Array) -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(4243)
	assert_true(sim.force_fault("J2", "table_height", 1))
	sim.handle_event(&"ball_detected")
	assert_eq(sim.displayed_code(), "J2")
	_capture(stages, "j2_stopped", sim)

	CoreTestSupport.isolate_rear(sim)
	var wrong: InteractionResult = CoreTestSupport.interact(sim, "table.angle_adjustment.02", "adjust")
	assert_true(wrong.allowed and wrong.validated, "a documented alternative is allowed and validated")
	assert_eq(CoreTestSupport.sensor(sim, "tower.switch_ts2"), "closed")
	_capture(stages, "j2_wrong_alternative_done", sim)

	CoreTestSupport.restart_rear(sim)
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_eq(sim.displayed_code(), "J2")
	_capture(stages, "j2_verification_failed", sim)

	CoreTestSupport.isolate_rear(sim)
	assert_true(CoreTestSupport.interact(sim, "table.angle_adjustment.01", "inspect").allowed)
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": "J2", "cause_id": "table_height"})
	assert_true(CoreTestSupport.interact(sim, "table.angle_adjustment.01", "adjust").validated)
	for progress: Dictionary in sim.validator.repair_progress("J2"):
		assert_true(int(progress["completed"]) <= int(progress["total"]), str(progress))
	_capture(stages, "j2_right_alternative_done", sim)

	CoreTestSupport.restart_rear(sim)
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.state(), &"running")
	_capture(stages, "j2_recovered", sim)


## EL, EJ and BA stopped by the CPU (docs/adr/0005): EL after 5.0 s, EJ after 6.0 s, BA at once.
func _build_el_ej_ba_stages(stages: Array) -> void:
	var cases: Array = [["EL", "pin_jam_at_shark_guides", 5.0], ["EJ", "pin_at_top_bracket", 6.0], ["BA", "as_cable_disconnected", 0.0]]
	for case: Array in cases:
		var code: String = case[0]
		var sim: LaneSimulation = CoreTestSupport.new_sim(4244)
		assert_true(sim.force_variant(code, str(case[1])))
		sim.handle_event(&"ball_detected")
		sim.handle_event(&"elevator_pulsed")
		if float(case[2]) > 0.0:
			CoreTestSupport.advance(sim, float(case[2]))
		assert_eq(sim.displayed_code(), code)
		_capture(stages, "%s_stopped" % code.to_lower(), sim)


## GS-X Safety Power Controller (docs/adr/0006): the EJ elevator jam flow of OM p.38 with the main
## power locked out and the rear guard off (powered_off, blank display, case open), the PF display
## after the restart (power_failure, case still open), and power lost during Machine Cycling
## diagnostics (isolated by the Nexgen power, diagnostics left).
func _build_gsx_power_stages(stages: Array) -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(4245)
	assert_true(sim.force_variant("EJ", "pin_at_bottom"))
	sim.handle_event(&"ball_detected")
	CoreTestSupport.advance(sim, 6.0)
	assert_eq(sim.displayed_code(), "EJ")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	assert_true(CoreTestSupport.interact(sim, "elevator.rear_guard", "remove").validated)
	assert_true(CoreTestSupport.interact(sim, "elevator.assembly", "inspect").allowed)
	assert_eq(sim.state(), &"powered_off")
	assert_eq(sim.displayed_code(), "")
	assert_true(sim.diagnostics.is_case_open())
	_capture(stages, "gsx_ej_locked_out_guard_off", sim)

	assert_true(CoreTestSupport.interact(sim, "elevator.assembly", "clear_obstruction").validated)
	assert_true(CoreTestSupport.interact(sim, "elevator.rear_guard", "reinstall").validated)
	CoreTestSupport.power_up(sim)
	assert_eq(sim.state(), &"power_failure")
	assert_eq(sim.displayed_code(), "PF")
	assert_true(sim.diagnostics.is_case_open())
	_capture(stages, "gsx_ej_power_failure", sim)

	var cycling: LaneSimulation = CoreTestSupport.new_sim(8)
	CoreTestSupport.isolate_front(cycling)
	cycling.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(cycling.state(), &"machine_cycling_diagnostics")
	cycling.handle_event(&"switch_changed", {"component_id": &"safety_controller.masking_unit_interlock", "closed": false})
	assert_eq(cycling.state(), &"powered_off")
	assert_false(cycling.safety.diagnostic_mode, "power lost: diagnostics left")
	assert_true(cycling.safety.is_isolated())
	_capture(stages, "gsx_power_lost_in_diagnostics", cycling)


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
