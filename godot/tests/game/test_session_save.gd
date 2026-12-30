extends GutTest
## The session part of a save (Track 3 tests): the Mechanic Training scenario, the Expert
## Challenge's hidden scenario and stats, and the Center Operations incident schedule survive a
## JSON save and load; a lane run through Config alone (no started session) saves in every mode.
## Bare LaneController: machine events are emitted on the EventBus as the scene would.

var lane: LaneController = null
var session: GameSession = null
var saves: SaveService = null
var started: Array = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	started = []
	lane = LaneController.new()
	add_child_autofree(lane)
	session = GameSession.new()
	add_child_autofree(session)
	saves = SaveService.new()
	saves.save_dir = "user://test_session_save_%d" % OS.get_process_id()
	add_child_autofree(saves)
	EventBus.session_started.connect(_on_session_started)


func after_each() -> void:
	EventBus.session_started.disconnect(_on_session_started)
	var dir: String = ProjectSettings.globalize_path(saves.save_dir)
	if DirAccess.dir_exists_absolute(dir):
		for file: String in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(file))
		DirAccess.remove_absolute(dir)
	lane = null
	session = null
	saves = null
	await wait_physics_frames(1)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")


func _on_session_started(mode: StringName, level: StringName, scenario: String) -> void:
	started.append([mode, level, scenario])


## One scored gutter ball (0 pins): ball_released then pins_settled with the full rack standing.
func _delivery() -> void:
	EventBus.ball_released.emit(&"ball_14lb", 14.0)
	EventBus.pins_settled.emit(1023)
	await wait_physics_frames(1)


func test_mechanic_training_scenario_survives_a_save() -> void:
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 21, "J1"), "")
	assert_eq(saves.save_slot(0), "", "saved before the forced fault draws")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 1), "")
	assert_eq(saves.load_slot(0), "")
	assert_eq(session.mode, Config.MODE_MECHANIC_TRAINING)
	assert_eq(session.scenario_label(), "J1")
	assert_eq(started[started.size() - 1], [Config.MODE_MECHANIC_TRAINING, &"intermediate", "J1"])
	assert_true(lane.sim.faults.has_forced(), "the forced scenario was replayed")
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J1")


func test_expert_challenge_stats_survive_a_save_and_stay_hidden() -> void:
	var found: bool = false
	for seed_value: int in range(1, 60):
		assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", seed_value, "J1"), "")
		EventBus.ball_detected.emit()
		var actual: ActiveFault = lane.sim.diagnostics.actual_fault
		if actual != null and actual.cause_id == "foreign_object":
			found = true
			break
	assert_true(found, "a seed draws the foreign object")
	if not found:
		return
	assert_false(lane.interact(&"table.swing_shaft", &"clear_obstruction").allowed, "blocked: not isolated")
	await wait_physics_frames(20)
	var before: Dictionary = session.visible_state()["challenge"]
	assert_eq(before["blocked_actions"], 1)
	assert_gt(float(before["elapsed_s"]), 0.0)
	assert_eq(saves.save_slot(2), "")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 1), "")
	assert_eq(saves.load_slot(2), "")
	var after: Dictionary = session.visible_state()["challenge"]
	assert_eq(after, before, "the challenge stats were restored")
	assert_eq(session.scenario_label(), "")
	assert_eq(session.visible_state()["scenario"], "")
	assert_eq(started[started.size() - 1], [Config.MODE_EXPERT_CHALLENGE, &"expert", ""], "the scenario stays hidden")
	assert_eq(Config.assistance_level, &"expert")
	# The repair finishes the restored challenge.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(lane.interact(&"table.swing_shaft", &"inspect").allowed)
	assert_true(lane.interact(&"table.swing_shaft", &"clear_obstruction").validated)
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_false(session.challenge.completed)
	assert_true(lane.request_restart(1))
	var done: Dictionary = session.visible_state()["challenge"]
	assert_true(bool(done["completed"]))
	assert_eq(done["blocked_actions"], 1)
	assert_gt(int(done["score"]), 0)


func test_center_operations_incident_schedule_survives_a_save() -> void:
	var seed_value: int = 4040
	# The two runs take different numbers of physics frames, so the game clock (LaneController's
	# physics-driven core time) would differ; this test compares deliveries, so the clock is held.
	# Clock replay in a save is covered by test_lane_pair_game.
	lane.clock_running = false
	# Reference run, never saved: the delivery on which the incident fires.
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", seed_value), "")
	var fired_at: int = -1
	for n: int in range(1, 21):
		await _delivery()
		if session.incidents.injected_count > 0:
			fired_at = n
			break
	assert_gt(fired_at, 3, "the incident fires after the save point")
	var reference: String = JSON.stringify(lane.sim.snapshot())
	# Same seed, saved after three deliveries and loaded over another session.
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", seed_value), "")
	for n: int in 3:
		await _delivery()
	assert_eq(saves.save_slot(3), "")
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", seed_value + 1), "")
	await _delivery()
	assert_eq(saves.load_slot(3), "")
	assert_eq(session.incidents.deliveries_since, 3)
	var fired_after_load: int = -1
	for n: int in range(4, 21):
		await _delivery()
		if session.incidents.injected_count > 0:
			fired_after_load = n
			break
	assert_eq(fired_after_load, fired_at, "the incident fires on the same delivery")
	assert_eq(JSON.stringify(lane.sim.snapshot()), reference, "the same simulation")


func test_a_lane_run_through_config_alone_saves_in_every_mode() -> void:
	for mode: StringName in Config.modes():
		Config.set_game_mode(mode)
		lane.start_lane(5, mode)
		assert_false(session.active)
		assert_eq(saves.save_slot(1), "", "%s saves without a started session" % mode)
		assert_eq(saves.load_slot(1), "", "%s loads" % mode)
		assert_eq(lane.sim.mode, mode)
		assert_false(session.active)


func test_saved_machine_cycling_error_retains_evidence_without_rescoring() -> void:
	lane.clock_running = false
	assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", 210, "50"), "")
	lane._advance(31000)
	assert_eq(lane.displayed_code(), "")
	assert_eq(saves.save_slot(1), "")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 11), "")
	assert_eq(saves.load_slot(1), "")
	lane._advance(8999)
	assert_eq(lane.displayed_code(), "")
	assert_false(session.challenge.running)
	lane._advance(1)
	assert_eq(lane.displayed_code(), "50")
	assert_eq(lane.deliveries.size(), 0)
	var before: Dictionary = lane.sim.cycle.snapshot()
	assert_eq(saves.save_slot(1), "")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 11), "")
	assert_eq(saves.load_slot(1), "")
	assert_eq(session.scenario_label(), "")
	assert_eq(lane.deliveries.size(), 0)
	assert_eq(lane.displayed_code(), "50")
	assert_eq(lane.sim.cycle.snapshot(), before)
	assert_true(session.challenge.running)
