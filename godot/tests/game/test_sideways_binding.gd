extends GutTest
## Exercise the actual menu and keyboard input without writing to a player's controls file.

var menu: MainMenu
var saved_path: String
var original_events: Array[InputEvent]


func before_each() -> void:
	saved_path = Config.controls_path
	original_events = InputMap.action_get_events(Config.TOGGLE_SIDEWAYS)
	Config.controls_path = "user://test_controls_%d_%d.cfg" % [OS.get_process_id(), Time.get_ticks_usec()]
	_reload_binding()
	ComponentRegistry.clear()
	var scene: BowlingCenter = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(scene)
	await wait_physics_frames(4)
	menu = UiRoot.find(get_tree()).panel("main_menu") as MainMenu


func after_each() -> void:
	if FileAccess.file_exists(Config.controls_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Config.controls_path))
	Config.controls_path = saved_path
	InputMap.action_erase_events(Config.TOGGLE_SIDEWAYS)
	for event: InputEvent in original_events:
		InputMap.action_add_event(Config.TOGGLE_SIDEWAYS, event)
	ComponentRegistry.clear()


func _reload_binding() -> void:
	InputMap.erase_action(Config.TOGGLE_SIDEWAYS)
	Config.register_input_actions()


func _press(code: Key, with_ctrl: bool = false) -> void:
	for down: bool in [true, false]:
		var key: InputEventKey = InputEventKey.new()
		key.keycode = code
		key.physical_keycode = code
		key.ctrl_pressed = with_ctrl
		key.pressed = down
		Input.parse_input_event(key)
		await wait_process_frames(2)


func test_toggle_defaults_to_b_and_rebinding_persists() -> void:
	assert_true(menu.sideways_button.is_visible_in_tree())
	assert_eq(menu.sideways_button.text, "B")
	assert_true(menu.sideways_reset.disabled)
	menu.sideways_button.pressed.emit()
	await _press(KEY_Y)
	assert_eq(menu.sideways_button.text, "Y")
	assert_false(menu.sideways_reset.disabled)
	assert_eq(MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS), "Y")
	assert_eq(InputMap.action_get_events(Config.TOGGLE_SIDEWAYS).size(), 1)
	_reload_binding()
	assert_eq(MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS), "Y", "startup reads the saved key")
	menu.close()
	menu.open()
	assert_eq(menu.sideways_button.text, "Y")
	menu.sideways_reset.pressed.emit()
	_reload_binding()
	assert_eq(menu.sideways_button.text, "B")
	assert_eq(MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS), "B")


func test_conflicts_are_refused_and_escape_cancels_capture() -> void:
	menu.sideways_button.pressed.emit()
	for code: Key in [KEY_W, KEY_E, KEY_P, KEY_ENTER]:
		await _press(code)
		assert_true(menu.visible, "a reserved key does not operate the menu")
		assert_string_contains(menu._key_note.text, "already used")
		assert_eq(MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS), "B")
	await _press(KEY_Y, true)
	assert_string_contains(menu._key_note.text, "modifiers")
	await _press(KEY_ESCAPE)
	assert_true(menu.visible)
	assert_false(menu._key_note.visible)
	assert_eq(menu.sideways_button.text, "B")
	assert_false(FileAccess.file_exists(Config.controls_path))
	assert_eq(MechanicUiText.key_name(&"interact"), "E")


func test_saved_binding_cannot_take_over_another_action() -> void:
	var controls: ConfigFile = ConfigFile.new()
	controls.set_value("keyboard", Config.TOGGLE_SIDEWAYS, KEY_W)
	assert_eq(controls.save(Config.controls_path), OK)
	_reload_binding()
	assert_eq(MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS), "B")
	assert_eq(MechanicUiText.key_name(&"move_forward"), "W")


func test_rebound_key_drives_player_and_matches_the_landing_prompt() -> void:
	menu.sideways_button.pressed.emit()
	await _press(KEY_Y)
	UiRoot.find(get_tree()).close_all()
	var player: PlayerController = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	player.global_position = ladder.foot_approach() + Vector3.UP * 0.02
	player.set_look(PI, -0.22)
	await wait_physics_frames(24)
	await _press(KEY_SPACE)
	await wait_physics_frames(160)
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_true(hud.sideways_label.visible)
	assert_string_contains(hud.sideways_label.text, "[Y] Toggle Sideways Movement to Enter")
	await _press(KEY_B)
	assert_false(player.is_sideways())
	await _press(KEY_Y)
	assert_true(player.is_sideways())
	assert_eq(hud.sideways_label.text, "Sideways Movement")
	await _press(KEY_Y)
	assert_false(player.is_sideways(), "manual return while there is space on the landing")
