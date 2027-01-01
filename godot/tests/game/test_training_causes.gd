extends GutTest
## Mechanic Training by cause: one button for each, Random by default, and a saved game that
## keeps the choice without giving a random one away. test_nexgen_service plays every cause
## to the finished repair.
const MAIN := "res://scenes/bowling_center/main.tscn"
const TrainingCauses := preload("res://scripts/session/training_causes.gd")
const JamGuidance := preload("res://scripts/ui/jam_guidance.gd")
## The menu has this size in every 16:9 window. All other shapes leave it more room.
const SMALLEST := Vector2(1280.0, 720.0)

var center: BowlingCenter
var lane: LaneController
var menu: MainMenu


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	center.saves.save_dir = "user://test_training_causes_%d" % OS.get_process_id()
	await wait_physics_frames(3)
	lane = center.lane.controller
	lane.clock_running = false
	menu = UiRoot.find(get_tree()).panel("main_menu") as MainMenu


func after_each() -> void:
	var dir := ProjectSettings.globalize_path(center.saves.save_dir)
	if DirAccess.dir_exists_absolute(dir):
		for file: String in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(file))
		DirAccess.remove_absolute(dir)
	center = null
	lane = null
	menu = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_reveal_root_cause(false)


func _pick(picker: OptionButton, value: String) -> void:
	for index: int in picker.item_count:
		if str(picker.get_item_metadata(index)) == value:
			picker.select(index)
			picker.item_selected.emit(index)
			return
	fail_test("Missing menu choice %s" % value)


func _click(button: Button) -> void:
	button.button_pressed = true
	button.pressed.emit()


func _train(code: String, cause: String = TrainingCauses.RANDOM) -> void:
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	_pick(menu.scenario_picker, code)
	_click(menu.cause_grid.get_node(cause) as Button)


## The cause that is in the machine.
func _staged() -> String:
	var fault := lane.sim.faults.active_faults[0]
	return FaultEffects.variant_id(fault.code, fault.cause_id, fault.variant_index)


func test_each_code_shows_random_and_one_button_for_every_cause() -> void:
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	assert_false(menu.cause_box.visible, "the code comes first")
	assert_eq(GameSession.training_codes().size(), 47)
	for code: String in GameSession.training_codes():
		_pick(menu.scenario_picker, code)
		assert_true(menu.cause_box.visible, code)
		assert_eq(menu.selected_cause(), TrainingCauses.RANDOM, code)
		var buttons := menu.cause_grid.get_children()
		assert_eq(buttons.size(), TrainingCauses.ids(code).size() + 1, code)
		var labels := {}
		for button: Button in buttons:
			assert_eq(button.button_pressed, button == buttons[0], "%s %s" % [code, button.text])
			labels[button.text] = true
		assert_eq(labels.size(), buttons.size(), "%s: no two buttons read the same" % code)
		for button: Button in buttons.slice(1):
			_click(button)
			assert_eq(menu.selected_cause(), str(button.name), code)
			assert_false((buttons[0] as Button).button_pressed, "only one is chosen")
			assert_string_contains(menu.cause_note.text, "Troubleshooting manual, page 6-")
	_pick(menu.scenario_picker, "EJ")
	assert_eq(menu.selected_cause(), TrainingCauses.RANDOM, "the next code starts on Random again")
	_pick(menu.mode_picker, String(Config.MODE_SANDBOX))
	assert_false(menu.cause_box.visible)


func test_start_and_every_cause_stay_in_view_in_the_smallest_window() -> void:
	menu.set_anchors_preset(Control.PRESET_TOP_LEFT)
	menu.size = SMALLEST
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	for code: String in GameSession.training_codes():
		_pick(menu.scenario_picker, code)
		await wait_process_frames(4)
		for button: Button in [menu.start_button, menu.mechanic_button]:
			assert_true(Rect2(Vector2.ZERO, SMALLEST).encloses(button.get_global_rect()), "%s %s" % [code, button.text])
		for button: Button in menu.cause_grid.get_children():
			assert_true(menu._scroll.get_global_rect().encloses(button.get_global_rect()), "%s %s" % [code, button.text])


func test_the_pause_menu_opens_at_the_causes() -> void:
	menu.set_anchors_preset(Control.PRESET_TOP_LEFT)
	menu.size = SMALLEST
	for code: String in ["EJ", "64", "BA"]:
		_train(code, TrainingCauses.ids(code)[-1])
		menu.mechanic_button.pressed.emit()
		menu.open()
		await wait_process_frames(4)
		for button: Button in [menu.start_button, menu.resume_button]:
			assert_true(Rect2(Vector2.ZERO, SMALLEST).encloses(button.get_global_rect()), "%s %s" % [code, button.text])
		for button: Button in menu.cause_grid.get_children():
			assert_true(menu._scroll.get_global_rect().encloses(button.get_global_rect()), "%s %s" % [code, button.text])


func test_random_reaches_every_cause() -> void:
	var draws := RandomNumberGenerator.new()
	draws.seed = 2027
	for code: String in GameSession.training_codes():
		var missing := TrainingCauses.ids(code)
		for attempt: int in 300:
			var at := missing.find(TrainingCauses.draw(code, draws))
			if at >= 0:
				missing.remove_at(at)
		assert_true(missing.is_empty(), "%s never draws %s" % [code, missing])


func test_the_picked_cause_is_the_one_in_the_machine() -> void:
	for pick: Array in [["64", "gs_64_motor_unplugged"], ["J2", "angle_2_wrong"], ["BA", "as_cable_broken"], ["07", "gs_07_pinholder_solenoid"]]:
		_train(pick[0], pick[1])
		menu.mechanic_button.pressed.emit()
		assert_eq(center.session.cause, pick[1])
		assert_eq(_staged(), pick[1])
		assert_string_contains(menu.session_label.text, TrainingCauses.label(pick[0], pick[1]))
		menu.open()
		assert_eq(menu.selected_cause(), pick[1], "a paused game shows its own cause")
		assert_false(menu.has_new_setup())


func test_random_starts_different_causes_and_tells_none() -> void:
	center.session.draws.seed = 11
	var drawn := {}
	for start: int in 16:
		_train("J2")
		menu.mechanic_button.pressed.emit()
		var staged := _staged()
		drawn[staged] = true
		assert_eq(center.session.cause, TrainingCauses.RANDOM)
		assert_eq(center.saves.save_slot(1), "")
		menu.open()
		menu.open_save_load()
		var panel := UiRoot.find(get_tree()).panel("save_load_panel") as SaveLoadPanel
		for shown: String in [menu.session_label.text, panel.slot_labels[1].text, panel._save_current.text, JSON.stringify(center.session.visible_state())]:
			assert_false(shown.contains(staged) or shown.contains(TrainingCauses.label("J2", staged)), shown)
		assert_string_contains(menu.session_label.text, "J2 · Random cause")
		assert_string_contains(panel.slot_labels[1].text, "J2 · Random cause")
		panel.back_button.pressed.emit()
	assert_gt(drawn.size(), 4, "16 starts meet most of the 8 causes")


func test_a_saved_game_keeps_the_choice_and_the_same_problem() -> void:
	for pick: Array in [["J2", TrainingCauses.RANDOM], ["64", TrainingCauses.RANDOM], ["64", "gs_64_motor_wiring"]]:
		_train(pick[0], pick[1])
		menu.mechanic_button.pressed.emit()
		var staged := _staged()
		# A dead sweep motor is noticed when the sweep should move.
		assert_true(await wait_until(func() -> bool: return lane.displayed_code() == pick[0], 10.0), pick[0])
		assert_eq(center.saves.save_slot(1), "")
		_train("EL", "cpu_pcb_defective")
		menu.mechanic_button.pressed.emit()
		assert_eq(_staged(), "cpu_pcb_defective")
		assert_eq(center.saves.load_slot(1), "")
		await wait_physics_frames(2)
		assert_eq(center.session.cause, pick[1])
		assert_eq(_staged(), staged, "%s %s" % pick)
		assert_eq(lane.displayed_code(), pick[0])
		menu.open()
		assert_eq(menu.selected_cause(), pick[1])
		assert_false(menu.has_new_setup())


## Saves from before the cause buttons have no cause. BA kept a number instead.
func test_an_older_save_still_loads() -> void:
	_train("BA", "ball_lane_02")
	menu.mechanic_button.pressed.emit()
	assert_eq(center.saves.save_slot(1), "")
	_edit_save(func(session: Dictionary) -> void:
		session.erase("cause")
		session["ba_target"] = 2)
	assert_eq(center.saves.load_slot(1), "")
	assert_eq(center.session.cause, "ball_lane_02")
	_edit_save(func(session: Dictionary) -> void: session["ba_target"] = 0)
	assert_eq(center.saves.load_slot(1), "")
	assert_eq(center.session.cause, TrainingCauses.RANDOM)
	_train("J1", "pin_in_table")
	menu.mechanic_button.pressed.emit()
	assert_eq(center.saves.save_slot(1), "")
	_edit_save(func(session: Dictionary) -> void: session.erase("cause"))
	assert_eq(center.saves.load_slot(1), "")
	assert_eq(center.session.cause, "")
	assert_eq(_staged(), "pin_in_table")
	menu.open()
	assert_string_contains(menu.session_label.text, "J1")
	assert_false(menu.session_label.text.contains("cause"), "nothing is known about its cause")
	assert_false(menu.has_new_setup())
	_edit_save(func(session: Dictionary) -> void: session["cause"] = "gs_64_motor_wiring")
	assert_ne(center.saves.load_slot(1), "", "J1 has no such cause")


func _edit_save(change: Callable) -> void:
	var path := center.saves.slot_path(1)
	var document: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	change.call(document.body.session)
	document["checksum"] = SaveService.checksum(document.body)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(document))
	file.close()


func test_a_cause_of_another_code_is_refused() -> void:
	assert_ne(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 1, "J1", true, 1, false, "angle_2_wrong"), "")
	assert_ne(center.session.start(Config.MODE_SANDBOX, &"beginner", 1, "", true, 1, false, TrainingCauses.RANDOM), "")
	assert_eq(center.session.mode, Config.MODE_FREE_BOWLING, "nothing was started")


## A broken switch or wire hides where the sweep is. It does not hold it back.
func test_the_sweep_lies_where_the_cause_leaves_it() -> void:
	var board := center.lane.view._rig_node(MachineCodeVisuals.BOARD)
	var rest := board.global_position.z
	for state: Array in [
			# code, cause, degrees of the board, forward
			["75", "gs_75_obstruction", 40.0, true],
			["75", "gs_75_ball", 27.0, true],
			["75", "gs_75_solenoid", 0.0, true],
			["75", "gs_75_release_wiring", 0.0, true],
			["75", "gs_75_switch_wiring", 75.0, true],
			["90", "gs_90_sm_switch", 0.0, true],
			["90", "gs_90_position_check", 0.0, false]]:
		_train(state[0], state[1])
		menu.mechanic_button.pressed.emit()
		await wait_physics_frames(240)
		assert_eq(lane.displayed_code(), state[0])
		assert_almost_eq(rad_to_deg(board.global_basis.get_euler().x), float(state[2]), 3.0, state[1])
		assert_almost_eq(absf(board.global_position.z - rest), 0.0 if state[3] else 1.44, 0.03, state[1])
		assert_eq(lane.sensor_reading(NexgenCycle.G), "open", state[1])


## With nothing under the bar the prompt may name the parts to test, but not on Expert.
func test_expert_gets_no_hint_which_part_of_75_to_test() -> void:
	for level: StringName in [&"beginner", &"intermediate", &"expert"]:
		assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, level, 1, "75", true, 1, false, "gs_75_solenoid"), "")
		await wait_physics_frames(60)
		assert_eq(lane.displayed_code(), "75")
		var prompt := JamGuidance.next_action(lane, 1)
		assert_string_contains(prompt, "Nothing blocks the bar.")
		assert_eq(prompt.contains("solenoid"), level != &"expert", level)
