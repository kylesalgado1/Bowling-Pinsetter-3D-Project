extends GutTest
## The main menu, the save/load panel, the sandbox panel and the challenge HUD on the real main
## scene. Panels are driven through their buttons, pickers and Config's input actions; the
## assertions are on the game state (GameSession, SaveService, SandboxTools, LaneController).

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const SAVE_DIR: String = "user://test_ui_menus_saves"
const MAX_S: float = 40.0

var center: BowlingCenter = null
var lane_resets: int = 0
var released: int = 0
var _saved_mode: StringName = &""
var _saved_level: StringName = &""
var _saved_seed: int = 0


func before_each() -> void:
	_saved_mode = Config.game_mode
	_saved_level = Config.assistance_level
	_saved_seed = Config.rng_seed
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	lane_resets = 0
	released = 0
	EventBus.lane_reset.connect(_on_lane_reset)
	EventBus.ball_released.connect(_on_ball_released)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)


func after_each() -> void:
	_remove_saves()
	Input.action_release(&"throw")
	EventBus.lane_reset.disconnect(_on_lane_reset)
	EventBus.ball_released.disconnect(_on_ball_released)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_saved_mode)
	Config.set_assistance_level(_saved_level)
	Config.set_reveal_root_cause(false)
	Config.rng_seed = _saved_seed


func _on_lane_reset() -> void:
	lane_resets += 1


func _on_ball_released(_ball_id: StringName, _weight_lb: float) -> void:
	released += 1


func _ui() -> UiRoot:
	return UiRoot.find(get_tree())


func _menu() -> MainMenu:
	return _ui().panel("main_menu") as MainMenu


func _saves_panel() -> SaveLoadPanel:
	return _ui().panel("save_load_panel") as SaveLoadPanel


func _sandbox_panel() -> SandboxPanel:
	return _ui().panel("sandbox_panel") as SandboxPanel


func _hud() -> ChallengeHud:
	return _ui().panel("challenge_hud") as ChallengeHud


func _press(action: StringName) -> void:
	var down: InputEventAction = InputEventAction.new()
	down.action = action
	down.pressed = true
	Input.parse_input_event(down)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## Selects the item whose metadata is `value` and emits item_selected like a click does.
func _pick(picker: OptionButton, value: String) -> void:
	for index: int in picker.item_count:
		if str(picker.get_item_metadata(index)) == value:
			picker.select(index)
			picker.item_selected.emit(index)
			return
	fail_test("%s has no item %s" % [picker.name, value])


func _remove_saves() -> void:
	var dir: DirAccess = DirAccess.open(SAVE_DIR)
	if dir == null:
		return
	for file: String in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_DIR))


func _wait_ready_to_bowl() -> void:
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S, "ready to bowl"), "the lane is ready to bowl")


func _throw_until_fault() -> void:
	await _wait_ready_to_bowl()
	assert_true(center.lane.bowler.throw_ball(0.7), "a ball was thrown")
	assert_true(await wait_until(func() -> bool: return center.lane.controller.machine_state() == &"stopped_fault", MAX_S, "machine stopped"), "the machine stopped on a fault")


## Holds and releases the throw key like a player (the bowler polls it).
func _throw_by_input() -> void:
	Input.action_press(&"throw")
	await wait_process_frames(40)
	Input.action_release(&"throw")
	await wait_process_frames(2)


func test_menu_opens_at_start_and_holds_gameplay() -> void:
	var ui: UiRoot = _ui()
	var menu: MainMenu = _menu()
	assert_not_null(menu, "the main menu is mounted")
	assert_true(menu.visible, "the menu is open when the scene loads")
	assert_true(ui.has_modal())
	assert_true(ui.is_capturing(), "gameplay input is held")
	assert_true(center.lane.bowler.ui_captured, "the bowler ignores input")
	assert_eq((menu.find_child("Disclaimer", true, false) as Label).text, Config.DISCLAIMER, "SPEC section 25 disclaimer")
	# The throw key does nothing while the menu is open, on a lane that is ready to bowl.
	await _wait_ready_to_bowl()
	assert_true(center.lane.bowler.can_throw(), "a throw would be possible without the menu")
	await _throw_by_input()
	await wait_physics_frames(60)
	assert_false(center.lane.bowler.delivering, "no throw under the menu")
	assert_eq(released, 0, "no ball released under the menu")
	assert_true(center.lane.ball_return.on_rack)
	ui.close_all()
	await wait_process_frames(2)
	assert_false(menu.visible)
	assert_false(ui.is_capturing())
	assert_false(center.lane.bowler.ui_captured)
	# The same key sequence throws once the menu is closed.
	await _throw_by_input()
	assert_true(await wait_until(func() -> bool: return released == 1, MAX_S, "ball released"), "the throw key works without the menu")


func test_start_mechanic_training_through_the_menu() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	assert_true(menu.visible, "P opens the menu")
	assert_true(ui.is_capturing())
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	assert_true(menu.scenario_row.visible, "the scenario picker is shown for Mechanic Training")
	_pick(menu.level_picker, "intermediate")
	menu.seed_box.value = 7.0
	_pick(menu.scenario_picker, "J1")
	assert_string_contains(menu.scenario_picker.get_item_text(menu.scenario_picker.selected), "J1")
	menu.start_button.pressed.emit()
	await wait_process_frames(2)
	var session: GameSession = center.session
	assert_true(session.active)
	assert_eq(session.mode, Config.MODE_MECHANIC_TRAINING)
	assert_eq(session.level, &"intermediate")
	assert_eq(session.seed_value, 7)
	assert_eq(session.scenario_label(), "J1")
	assert_eq(Config.assistance_level, &"intermediate")
	assert_false(menu.visible, "Start closes the menu")
	assert_false(ui.is_capturing())
	assert_false(center.lane.bowler.ui_captured)
	# The scenario is real: the next ball stops the machine on J1.
	await _throw_until_fault()
	assert_eq(center.lane.controller.displayed_code(), "J1")
	# P reopens the menu, Resume closes it and the session goes on.
	await _press(&"pause_menu")
	assert_true(menu.visible)
	assert_true(ui.is_capturing())
	assert_true(menu.resume_button.visible)
	menu.resume_button.pressed.emit()
	await wait_process_frames(2)
	assert_false(menu.visible)
	assert_false(ui.is_capturing())
	assert_eq(session.mode, Config.MODE_MECHANIC_TRAINING)
	assert_eq(center.lane.controller.machine_state(), &"stopped_fault", "the menu changed nothing")
	# Esc opens and closes it too.
	await _press(&"cancel")
	assert_true(menu.visible, "Esc opens the menu")
	await _press(&"cancel")
	assert_false(menu.visible, "Esc resumes")


func test_start_refused_shows_the_reason() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	_pick(menu.scenario_picker, "")
	var expected: String = center.session.check_start(Config.MODE_MECHANIC_TRAINING, menu.selected_level(), "")
	assert_ne(expected, "", "GameSession refuses Mechanic Training without a code")
	var resets: int = lane_resets
	menu.start_button.pressed.emit()
	await wait_process_frames(2)
	assert_string_contains(menu.status_label.text, expected)
	assert_eq(center.session.mode, Config.MODE_FREE_BOWLING, "nothing started")
	assert_eq(lane_resets, resets, "the lane was not restarted")
	assert_true(menu.visible, "the menu stays open")
	assert_true(ui.is_capturing())


func test_level_change_mid_session_is_assistance_only() -> void:
	_ui().close_all()
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	assert_true(menu.apply_level_button.visible)
	var log_before: int = (center.lane.controller.to_save().get("event_log", []) as Array).size()
	var state_before: StringName = center.lane.controller.machine_state()
	var resets: int = lane_resets
	_pick(menu.level_picker, "expert")
	menu.apply_level_button.pressed.emit()
	assert_eq(center.session.level, &"expert")
	assert_eq(Config.assistance_level, &"expert")
	assert_eq(str(center.lane.controller.context_snapshot().get("assistance_level", "")), "expert", "the assistance snapshot follows the level")
	assert_eq(center.lane.controller.machine_state(), state_before, "the machine state is unchanged")
	assert_eq(center.session.mode, Config.MODE_FREE_BOWLING, "same session")
	assert_eq(lane_resets, resets, "the lane was not restarted")
	assert_eq((center.lane.controller.to_save().get("event_log", []) as Array).size(), log_before)
	# Back to beginner with the reveal toggle.
	_pick(menu.level_picker, "beginner")
	assert_true(menu.reveal_check.visible, "the reveal toggle exists at the beginner level")
	menu.reveal_check.button_pressed = true
	menu.apply_level_button.pressed.emit()
	assert_true(Config.reveal_root_cause)
	assert_eq(str(center.lane.controller.context_snapshot().get("assistance_level", "")), "beginner")
	assert_eq(lane_resets, resets, "still the same lane")
	assert_eq((center.lane.controller.to_save().get("event_log", []) as Array).size(), log_before)
	_pick(menu.level_picker, "intermediate")
	assert_false(menu.reveal_check.visible, "no reveal toggle above beginner")


func test_save_and_load_through_the_panel() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	center.saves.save_dir = SAVE_DIR
	var session: GameSession = center.session
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 7, "J1"), "")
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	menu.save_load_button.pressed.emit()
	await wait_process_frames(2)
	var panel: SaveLoadPanel = _saves_panel()
	assert_true(panel.visible)
	assert_false(menu.visible, "the menu steps aside")
	assert_true(ui.is_capturing())
	assert_true(panel.load_buttons[2].disabled, "slot 2 starts empty")
	panel.save_buttons[2].pressed.emit()
	assert_true(FileAccess.file_exists(center.saves.slot_path(2)), "slot 2 written")
	assert_eq(panel.status_label.text, center.saves.last_message)
	assert_eq(panel.status_label.text, "Saved to slot 2.")
	assert_string_contains(panel.slot_labels[2].text, "Mechanic Training")
	assert_false(panel.load_buttons[2].disabled)

	# Something else runs, then slot 2 comes back through the Load button.
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 99), "")
	panel.load_buttons[2].pressed.emit()
	await wait_physics_frames(3)
	assert_eq(panel.status_label.text, "Loaded slot 2.")
	assert_eq(session.mode, Config.MODE_MECHANIC_TRAINING)
	assert_eq(session.level, &"intermediate")
	assert_eq(session.seed_value, 7)
	assert_eq(session.scenario_label(), "J1")

	# A damaged slot: the refusal is shown verbatim and nothing changes.
	var file: FileAccess = FileAccess.open(center.saves.slot_path(4), FileAccess.WRITE)
	file.store_string("not json")
	file.close()
	panel.refresh()
	assert_false(panel.load_buttons[4].disabled)
	assert_string_contains(panel.slot_labels[4].text, "cannot be loaded")
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 99), "")
	panel.load_buttons[4].pressed.emit()
	assert_string_contains(panel.status_label.text, "Not loaded")
	assert_eq(panel.status_label.text, center.saves.last_message)
	assert_eq(session.mode, Config.MODE_FREE_BOWLING, "a refused load changes nothing")

	# Back returns to the menu.
	panel.back_button.pressed.emit()
	assert_false(panel.visible)
	assert_true(menu.visible)


func test_sandbox_panel_refuses_outside_a_sandbox_session() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var panel: SandboxPanel = _sandbox_panel()
	await _press(&"toggle_sandbox")
	assert_true(panel.visible, "F9 opens the panel")
	assert_false(panel.tools_box.visible, "no tools outside a Sandbox session")
	assert_null(panel.tools)
	assert_null(center.session.sandbox)
	assert_string_contains(panel.status_label.text, "only in a Sandbox session")
	assert_string_contains(panel.status_label.text, "Free Bowling")
	await _press(&"toggle_sandbox")
	assert_false(panel.visible, "F9 closes it")
	assert_false(ui.is_capturing())


func test_sandbox_panel_edits_applies_and_forces_a_fault() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	_pick(menu.mode_picker, String(Config.MODE_SANDBOX))
	menu.seed_box.value = 11.0
	menu.start_button.pressed.emit()
	await wait_physics_frames(3)
	assert_eq(center.session.mode, Config.MODE_SANDBOX)
	await _press(&"toggle_sandbox")
	var panel: SandboxPanel = _sandbox_panel()
	assert_true(panel.visible)
	assert_true(panel.tools_box.visible)
	assert_eq(panel.tools, center.session.sandbox, "the session's SandboxTools")
	var tools: SandboxTools = panel.tools

	var shared_before: float = float(Config.core_data().probabilities["base_probabilities"]["J1"])
	var edited: float = 0.01 if not is_equal_approx(shared_before, 0.01) else 0.02
	panel.probability_sliders["J1"].value = edited
	assert_almost_eq(tools.base_probability("J1"), edited, 0.0001, "the slider edits the sandbox copy")
	assert_almost_eq(float(Config.core_data().probabilities["base_probabilities"]["J1"]), shared_before, 0.000001, "the shared data is untouched")
	_pick(panel.start_state_picker, "running")
	var resets: int = lane_resets
	panel.apply_button.pressed.emit()
	assert_true(tools.applied)
	assert_true(center.session.sandbox_override_active())
	assert_eq(lane_resets, resets + 1, "Apply restarted the lane")
	assert_string_contains(panel.status_label.text, "Applied")
	await wait_process_frames(3)
	var rows: Array[PackedStringArray] = panel.sensor_rows()
	assert_eq(rows.size(), tools.sensor_readings().size(), "one row per switch")
	assert_gt(rows.size(), 0)

	_pick(panel.code_picker, "J1")
	_pick(panel.cause_picker, "foreign_object")
	_pick(panel.variant_picker, "0")
	panel.force_button.pressed.emit()
	assert_string_contains(panel.status_label.text, "forced")
	panel.close_button.pressed.emit()
	assert_false(panel.visible)
	assert_false(ui.is_capturing())

	await _throw_until_fault()
	assert_eq(center.lane.controller.displayed_code(), "J1", "the forced fault stopped the machine")

	# Inject now on the stopped machine: the core refuses (J1 is not eligible there) and the panel
	# shows the tool's own reason; nothing changes.
	await _press(&"toggle_sandbox")
	assert_true(panel.visible)
	_pick(panel.code_picker, "J1")
	var log_before: int = (center.lane.controller.to_save().get("event_log", []) as Array).size()
	panel.inject_button.pressed.emit()
	assert_eq((center.lane.controller.to_save().get("event_log", []) as Array).size(), log_before, "a refused injection adds no event")
	assert_false(panel.status_label.text.is_empty())
	assert_false(panel.status_label.text.contains("was injected"), panel.status_label.text)
	assert_eq(center.lane.controller.machine_state(), &"stopped_fault")
	assert_eq(center.lane.controller.displayed_code(), "J1")
	await _press(&"cancel")
	assert_false(panel.visible, "Esc closes the sandbox panel")


func test_challenge_hud_follows_the_session() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var hud: ChallengeHud = _hud()
	assert_not_null(hud)
	assert_false(hud.visible, "hidden in Free Bowling")
	var menu: MainMenu = _menu()
	await _press(&"pause_menu")
	_pick(menu.mode_picker, String(Config.MODE_EXPERT_CHALLENGE))
	assert_false(menu.scenario_row.visible, "no scenario picker in the Expert Challenge")
	assert_true(menu.level_picker.disabled)
	menu.seed_box.value = 3.0
	menu.start_button.pressed.emit()
	await wait_process_frames(2)
	var session: GameSession = center.session
	assert_eq(session.mode, Config.MODE_EXPERT_CHALLENGE)
	assert_eq(session.level, &"expert")
	assert_true(hud.visible, "shown in the Expert Challenge")
	assert_string_contains(hud.scenario_label.text, "hidden")
	var hidden_code: String = GameSession.pick_hidden_scenario(3)
	assert_ne(hidden_code, "")
	assert_false(_hud_text(hud).contains(hidden_code), "the hidden scenario is not shown")
	assert_false(menu.session_label.text.contains(hidden_code), "nor on the menu")
	assert_eq(hud.blocked_label.text, "Blocked actions: 0")
	# The challenge stays at the expert level: the menu cannot pick another level or the reveal.
	await _press(&"pause_menu")
	assert_true(menu.visible)
	assert_true(menu.level_picker.disabled, "no level choice in the Expert Challenge")
	assert_false(menu.reveal_check.visible, "no reveal toggle in the Expert Challenge")
	_pick(menu.level_picker, "beginner")
	assert_eq(menu.selected_level(), GameSession.CHALLENGE_LEVEL)
	menu.apply_level_button.pressed.emit()
	assert_eq(session.level, &"expert")
	assert_eq(Config.assistance_level, &"expert")
	assert_false(Config.reveal_root_cause)
	menu.resume_button.pressed.emit()
	await wait_process_frames(2)
	assert_false(menu.visible)

	await _throw_until_fault()
	await wait_process_frames(5)
	var challenge: Dictionary = session.visible_state()["challenge"]
	assert_true(bool(challenge["running"]), "the clock runs from the fault")
	assert_eq(hud.code_label.text, "Displayed code: %s" % str(challenge["code"]))
	assert_string_contains(hud.result_label.text, "In progress")
	# A blocked action (no isolation) is counted by the session and shown.
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	assert_true(interaction.select(&"table.swing_shaft"))
	assert_false(interaction.perform(&"clear_obstruction").allowed)
	await wait_process_frames(2)
	challenge = session.visible_state()["challenge"]
	assert_eq(int(challenge["blocked_actions"]), 1)
	assert_eq(hud.blocked_label.text, "Blocked actions: 1")
	await wait_process_frames(30)
	assert_gt(float((session.visible_state()["challenge"] as Dictionary)["elapsed_s"]), 0.2)
	assert_ne(hud.timer_label.text, "Time: 0:00.0", "the timer advances")

	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 3), "")
	assert_false(hud.visible, "hidden again in Free Bowling")


func _hud_text(hud: ChallengeHud) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for label: Label in [hud.title_label, hud.scenario_label, hud.timer_label, hud.blocked_label, hud.failed_label, hud.code_label, hud.result_label]:
		if label.visible:
			parts.append(label.text)
	return "\n".join(parts)


## F7: in the bowler role the challenge HUD does not cover the score sheet and frame line.
func test_challenge_hud_leaves_the_score_sheet_clear() -> void:
	var ui: UiRoot = _ui()
	ui.close_all()
	var session: GameSession = center.session
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 7, "J1"), "")
	await wait_process_frames(4)
	var hud: ChallengeHud = _hud()
	assert_true(hud.visible, "shown in Mechanic Training")
	var player: PlayerController = center.services["player"] as PlayerController
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	var bowling: Control = ui.panel("bowling_hud")
	assert_true(bowling.visible, "the bowler's HUD is up")
	var top: Control = bowling.get_node("Top") as Control
	var panel: Control = hud.get_node("Panel") as Control
	var sheet_rect: Rect2 = top.get_global_rect()
	var panel_rect: Rect2 = panel.get_global_rect()
	assert_gt(sheet_rect.size.y, 0.0, "the score sheet has a size")
	assert_false(panel_rect.intersects(sheet_rect), "challenge %s clear of the score sheet %s" % [panel_rect, sheet_rect])
	# The mechanic role hides the bowler's HUD: the panel goes back to the top.
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_process_frames(4)
	assert_true(hud.visible)
	assert_almost_eq(panel.get_global_rect().position.y, float(UiTheme.MARGIN), 1.0, "at the top in the mechanic role")


func test_start_as_mechanic_and_change_view_without_resetting_the_lane() -> void:
	var menu: MainMenu = _menu()
	var player: PlayerController = PlayerController.find(get_tree())
	var camera: Camera3D = CameraRig.find(get_tree()).camera
	assert_true(menu.mechanic_button.is_visible_in_tree())
	assert_ne(get_viewport().get_camera_3d(), camera, "title view of the lanes")
	var resets: int = lane_resets
	menu.view_slider.value = 46
	await wait_process_frames(2)
	assert_eq(player.eye.fov, 46.0)
	assert_eq(camera.fov, 46.0)
	assert_eq(lane_resets, resets)
	menu.mechanic_button.pressed.emit()
	await wait_process_frames(3)
	assert_eq(player.role, PlayerController.ROLE_MECHANIC)
	assert_eq(get_viewport().get_camera_3d(), camera, "player view on entry")
	var aisle: ServiceAisle = CenterBuilding.find(get_tree()).aisle
	assert_lt(player.global_position.x, aisle.inner_x)
	assert_gt(player.global_position.x, aisle.outer_x)
	assert_gt(player.global_position.z, aisle.front_z)
	assert_false(_ui().has_modal())
	assert_false(center.lane.bowler.input_enabled)
	assert_eq(_ui().panel("mechanic_hud").modulate.a, 1.0)
	await _press(&"pause_menu")
	assert_true(menu.visible)
	assert_eq(get_viewport().get_camera_3d(), camera, "keep the player's view on pause")
	assert_eq(menu.view_slider.value, 46.0)
	Config.set_fov_deg(Config.FOV_DEFAULT_DEG)
