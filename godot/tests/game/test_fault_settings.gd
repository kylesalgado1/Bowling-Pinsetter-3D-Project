extends GutTest
## Configure the real scene from the settings panel. No player data is used.
var hall: BowlingCenter
var panel: FaultSettings
var session: GameSession
var lane: LaneController
var old_path: String
var folder := "user://test_profiles_%d" % OS.get_process_id()


func before_each() -> void:
	ComponentRegistry.clear()
	old_path = Config.fault_profiles_path
	DirAccess.make_dir_recursive_absolute(folder)
	Config.fault_profiles_path = folder.path_join("rates.json")
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	hall.saves.save_dir = folder
	var ui := UiRoot.find(get_tree())
	panel = ui.panel("fault_settings") as FaultSettings
	session = hall.session
	lane = hall.lane.controller
	lane.clock_running = false
	ui.close_all()


func after_each() -> void:
	await wait_physics_frames(2)
	Config.fault_profiles_path = old_path
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var path := ProjectSettings.globalize_path(folder)
	for file: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)
	ComponentRegistry.clear()


func _select(scope: String, code: String, percent: float = 100.0) -> void:
	panel.select_scope(scope)
	panel.rates[code].value = percent
	assert_true(panel.switches[code].button_pressed)


func _custom() -> void:
	panel.open()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.fixed_seed.button_pressed = true
	panel.seed_box.value = 12345678
	panel.cooldown_box.value = 123


func test_pair_settings_distinguish_ball_jams_from_controller_codes() -> void:
	_custom()
	panel.select_scope("01/02")
	for code: String in ["BA", "JAM"]:
		var row := (panel.switches[code] as CheckBox).get_parent()
		var labels := row.find_children("*", "Label", false, false)
		assert_eq((labels[0] as Label).text, "BA" if code == "BA" else "—")
		if code == "JAM":
			assert_string_contains((labels[1] as Label).text, "Ball jam")


func test_all_profiles_edit_per_machine_and_pair_saved_disabled_and_reset() -> void:
	_custom()
	for index: int in FaultProfiles.NAMES.size():
		assert_true(FaultProfiles.valid(FaultProfiles.factory(index)))
	for scope: String in FaultProfiles.SCOPES:
		panel.select_scope(scope)
		assert_eq(panel.rates.size(), 2 if scope.contains("/") else 46)
		for code: String in panel.rates:
			assert_false(MachineProbabilities.opportunity_for(code).is_empty())
			assert_eq(panel.rates[code].max_value, 100.0)
			assert_eq(panel.rates[code].min_value, 0.0)
	_select("01", "EJ", 3.25)
	_select("02", "02", 1.25)
	_select("03", "J2")
	panel.switches["J2"].button_pressed = false
	_select("04", "95")
	_select("01/02", "JAM", 35.0)
	_select("03/04", "BA", 2.5)
	assert_eq(panel.apply(), "")
	panel.close()
	assert_false(lane.probability_enabled, "Free Bowling ignores profiles")
	var book := FaultProfiles.new()
	book.read_file(Config.fault_profiles_path)
	assert_eq(book.selected, FaultProfiles.CUSTOM)
	assert_eq(book.current().rows["03"].J2.percent, 100.0)
	assert_false(book.current().rows["03"].J2.enabled)
	assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 1), "")
	assert_eq(session.probability_seed, 12345678)
	assert_eq(lane.machine(1).probabilities.rates, {"EJ": 0.0325, "JAM": 0.35})
	assert_eq(lane.machine(2).probabilities.rates, {"02": 0.0125})
	assert_eq(lane.machine(3).probabilities.rates, {"BA": 0.025})
	assert_eq(lane.machine(4).probabilities.rates, {"95": 1.0})
	assert_eq(lane.machine(4).probabilities.cooldown_ms, 123000)
	assert_eq(session.sandbox.apply(7), "")
	assert_eq(lane.machine(1).probabilities.seed_value, 12345678)
	panel.open()
	panel.reset_profile()
	assert_eq(panel.apply(), "")
	for number: int in range(1, 5):
		assert_true(lane.machine(number).probabilities.rates.is_empty())


func test_profile_rack_diagnostics_save_history_and_replay_on_both_pairs() -> void:
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", 142), "")
	_custom()
	for number: int in range(1, 5):
		_select("%02d" % number, str(50 + number))
	assert_eq(panel.apply(), "")
	assert_true(lane.probability_history().is_empty())
	for number: int in range(1, 5):
		assert_eq(session.detector_test(number), "")
		assert_eq(lane.displayed_code(number), "")
		assert_eq(lane.probability_history().size(), number)
	lane.advance_clock(39.999)
	for number: int in range(1, 5):
		assert_eq(lane.displayed_code(number), "")
	assert_false(hall.lane.bowler.can_throw(), "a premature delivery must not replace the diagnostic rack")
	lane.advance_clock(0.001)
	for number: int in range(1, 5):
		assert_eq(lane.displayed_code(number), str(50 + number))
		assert_eq(lane.machine_state(number), &"stopped_fault")
	panel.show_history()
	assert_eq(panel.history_list.get_child_count(), 4)
	panel.show_open_causes.button_pressed = true
	var evidence := false
	for label: Label in panel.history_list.find_children("*", "Label", true, false):
		if label.text.contains("table.pinholder_switch.04") and label.text.contains("unchanged"):
			evidence = true
	assert_true(evidence, "Revealing a diagnostic displays the actual switch and reading")
	panel.close()
	var journal := lane.probability_history().duplicate(true)
	for row: Dictionary in journal:
		assert_eq(row.probability, 1.0)
		assert_true(str(row.sensor_state).begins_with("unchanged"))
		assert_eq(row.detected_code, str(50 + int(row.number)))
		assert_false(row.resolved)
	assert_eq(hall.saves.save_slot(0), "")
	assert_eq(session.save_profile(FaultProfiles.factory(0)), "")
	assert_eq(lane.probability_history(), journal, "Edits preserve unresolved cases")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 2), "")
	assert_eq(hall.saves.load_slot(0), "")
	assert_eq(lane.probability_history(), journal)
	assert_eq(session.probability_seed, 12345678)
	panel.open()
	assert_eq(int(panel.draft.index), FaultProfiles.CUSTOM, "Edit the loaded profile even when disk preferences have changed")
	panel.close()
	assert_eq(lane.machine(4).probabilities.rates, {"54": 1.0})
	assert_true(lane.probability_enabled)
	var double_claim := lane.to_save()
	for key: String in ["accelerator", "second_accelerator"]:
		double_claim[key]["pending"] = [{"weight": 14, "delivery": true}]
	assert_false(LaneController.check_save_shape(double_claim).is_empty())
	var corrupted := lane.to_save()
	for item: Dictionary in corrupted.second_pair_log:
		if not item.has("entry") or not item.entry.payload.has("rates"):
			continue
		item.entry.payload.rates["50"] = 1.01
		break
	assert_false(LaneController.check_save_shape(corrupted).is_empty())


func test_seeded_trials_only_on_stop_to_run_and_zero_blocks_old_incidents() -> void:
	var profile := FaultProfiles.factory(0)
	assert_eq(session.save_profile(profile), "")
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", 2), "")
	var schedule := session.incidents.to_dict()
	for i: int in 40:
		EventBus.delivery_recorded.emit(1, 1, 0, false, 1023, false)
		lane.opportunity(2, &"guard")
	await wait_physics_frames(2)
	assert_eq(session.incidents.to_dict(), schedule)
	assert_true(lane.probability_history().is_empty())
	_custom()
	_select("04", "95")
	_select("01", "90", 12.5)
	assert_eq(panel.apply(), "")
	panel.close()
	var first := {}
	for iteration: int in 2:
		assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", iteration + 100), "")
		lane.machine_input(4, &"stop_run_changed", {"run": true})
		for i: int in 10:
			lane.advance_clock(1.0)
		assert_true(lane.probability_history().is_empty())
		lane.machine_input(4, &"stop_run_changed", {"run": false})
		lane.machine_input(4, &"stop_run_changed", {"run": true})
		assert_true(lane.probability_history().is_empty(), "Parked STOP/RUN is not interrupted clearing")
		for number: int in [1, 4]:
			var button := ComponentRegistry.mounted_id(OperatorControls.SET_PINS, number)
			assert_eq(hall.controls.operate(button), "")
			await wait_physics_frames(8)
			lane.machine_input(number, &"stop_run_changed", {"run": false})
			lane.machine_input(number, &"stop_run_changed", {"run": true})
			assert_true(hall.lane.views[number - 1].driver.paused)
			assert_eq(hall.controls.operate(button), "")
			if number == 4:
				assert_true(lane.is_case_open(number))
				assert_true(hall.lane.views[number - 1].driver.paused)
				assert_eq(lane.displayed_code(number), "95")
				assert_eq(hall.controls.operate(button), "")
				assert_eq(lane.verification_status(number), &"failed")
		assert_eq(lane.displayed_code(4), "95")
		assert_eq(lane.displayed_code(3), "")
		var snapshots := {1: lane.machine(1).probabilities.snapshot(), 4: lane.machine(4).probabilities.snapshot()}
		if iteration == 0:
			first = snapshots
		else:
			assert_eq(snapshots, first, "Scenario seed is independent of game seed")


func test_automatic_strokes_are_staggered_and_do_not_score() -> void:
	_custom()
	for scope: String in ["01", "02", "03", "04"]:
		_select(scope, "75")
	assert_eq(panel.apply(), "")
	panel.close()
	assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 3), "")
	assert_eq(PlayerController.find(get_tree()).set_role(PlayerController.ROLE_MECHANIC), "")
	lane.advance_clock(25.0)
	panel.open()
	panel.auto_cycle.button_pressed = true
	assert_eq(panel.apply(), "")
	panel.close()
	lane.clock_running = true
	await wait_physics_frames(2)
	assert_true(lane.probability_history().is_empty(), "Arming automatic cycles mid-session preserves the stagger")
	for i: int in 4:
		lane.advance_clock(5.0)
		await wait_physics_frames(2)
		assert_eq(lane.probability_history().size(), i + 1)
		assert_eq(lane.machine(i + 1).probabilities.history.size(), 1)
	await wait_physics_frames(180)
	for i: int in 4:
		assert_eq(lane.displayed_code(i + 1), "75")
	assert_true(lane.deliveries.is_empty())


func test_invalid_book_does_not_replace_last_valid_settings() -> void:
	var draft := FaultProfiles.factory(1)
	assert_eq(session.save_profile(draft), "")
	draft.rows["02"]["01"].percent = -0.5
	assert_false(session.save_profile(draft).is_empty())
	var book := FaultProfiles.new()
	book.read_file(Config.fault_profiles_path)
	assert_eq(book.selected, 1)
	assert_gt(float(book.current().rows["02"]["01"].percent), 0.0)
	draft.rows.erase("01/02")
	assert_false(FaultProfiles.valid(draft))


func _press_key(key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = true
	get_viewport().push_input(event)
	await wait_physics_frames(2)
	event.pressed = false
	get_viewport().push_input(event)
	await wait_physics_frames(2)


func test_f6_preserves_menu_and_drafts_until_an_explicit_save() -> void:
	var ui := UiRoot.find(get_tree())
	var menu := ui.panel("main_menu")
	menu.open()
	await _press_key(KEY_F6)
	assert_true(panel.visible)
	assert_true(menu.visible)
	panel.select_profile(4)
	_select("01", "01", 77.77)
	await _press_key(KEY_ESCAPE)
	assert_false(panel.visible)
	assert_true(menu.visible)
	assert_eq(session.profiles.selected, -1)
	assert_false(FileAccess.file_exists(Config.fault_profiles_path))
	menu.close()
	await _press_key(KEY_F6)
	assert_true(panel.visible)
	panel.select_profile(4)
	panel.select_scope("01")
	assert_eq(panel.rates["01"].value, 12.0, "unsaved edits were discarded")
	await _press_key(KEY_F6)
	assert_false(panel.visible)
	assert_false(ui.has_modal())


func test_simultaneous_replay_with_detected_and_pending_rows() -> void:
	_custom()
	_select("02", "02")
	_select("02", "07")
	_select("04", "EJ")
	assert_eq(panel.apply(), "")
	panel.close()
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", 21), "")
	lane.opportunity(2, &"load", {"position": 2})
	lane.opportunity(2, &"load", {"position": 7})
	lane.opportunity(4, &"elevator")
	lane.advance_clock(6.1)
	assert_eq(lane.displayed_code(4), "EJ")
	assert_eq(lane.displayed_code(2), "")
	assert_eq(lane.probability_history().size(), 3)
	assert_eq(hall.saves.save_slot(1), "")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 5), "")
	assert_eq(hall.saves.load_slot(1), "")
	assert_eq(lane.probability_history().size(), 3)
	assert_eq(lane.displayed_code(4), "EJ")
	assert_null(hall.lane.cycles[1].deck.holder_pin(2))
	assert_null(hall.lane.cycles[1].deck.holder_pin(7))
	for number: int in [1, 3]:
		assert_eq(lane.displayed_code(number), "")
	lane.advance_clock(34.0)
	assert_eq(lane.displayed_code(2), "02")
	var state := lane.machine(2).probabilities.history
	assert_eq(state[0].detected_ms, 40000)
	assert_eq(state[1].detected_code, "", "second blockage waits for the first repair")
