extends GutTest

var hall: BowlingCenter
var ui: UiRoot


func before_each() -> void:
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	ui = UiRoot.find(get_tree())
	ui.close_all()
	hall.lane.controller.clock_running = false


func after_each() -> void:
	ui.close_all()
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _press(key: Key) -> void:
	for down: bool in [true, false]:
		var input := InputEventKey.new()
		input.physical_keycode = key
		input.keycode = key
		input.pressed = down
		Input.parse_input_event(input)
		await wait_physics_frames(2)


func test_telemetry_is_opt_in_and_tracks_the_selected_drive_and_actual_faults() -> void:
	var tool: Variant = ui.panel("physics_inspector")
	assert_not_null(tool)
	if tool == null:
		return
	assert_false(tool.visible)
	var lane := hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 81), "")
	assert_true(lane.pair.inject_variant(1, "J2", "pin_wedged"))
	await _press(KEY_F3)
	assert_true(tool.visible)
	assert_false(ui.has_modal())
	assert_false(hall.lane.bowler.ui_captured)
	await _press(KEY_F2)
	assert_eq(tool.number, 2)
	assert_string_contains(tool.report.text, "J2")
	assert_string_contains(tool.report.text, "TS2")
	assert_false(tool.history.is_empty())
	var initial: RigidBody3D = tool.target()
	await _press(KEY_F7)
	assert_true(tool.target() is Pin)
	assert_ne(tool.target(), initial, "F7 advances even on a lane without a ball")
	assert_gt(tool.outlines.size(), 0)
	await _press(KEY_F3)
	assert_false(tool.visible)
	assert_true(tool.outlines.is_empty())
	assert_eq(lane.machine_state(2), &"stopped_fault")


func test_shot_setup_applies_or_cancels_before_the_next_delivery() -> void:
	var panel: Variant = ui.panel("shot_setup")
	assert_not_null(panel)
	if panel == null:
		return
	var bowler := hall.lane.bowler
	await _press(KEY_F4)
	assert_true(ui.has_modal())
	assert_true(bowler.ui_captured)
	panel.rotation_box.value = 35
	panel.tilt_box.value = 12
	panel.revs_box.value = 340
	panel.pattern.select(1)
	panel.apply_button.pressed.emit()
	assert_false(ui.has_modal())
	assert_eq(bowler.rev_rate_rpm, 340.0)
	assert_eq(bowler.axis_tilt_deg, 12.0)
	assert_almost_eq(bowler.axis_rotation_deg(), 35.0, 0.01)
	assert_eq(bowler.ball.oil_pattern, 1)
	var spin := bowler.release_spin()
	assert_almost_eq(spin.length(), 340.0 * TAU / 60.0, 0.001)
	await _press(KEY_F4)
	panel.rotation_box.value = -50
	await _press(KEY_ESCAPE)
	assert_false(ui.has_modal())
	assert_eq(bowler.release_spin(), spin)
	assert_true(hall.lane.controller.deliveries.is_empty())


func test_inspector_follows_the_real_elevator_pin_and_reports_its_watchdog() -> void:
	var tool: Variant = ui.panel("physics_inspector")
	var lane := hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 317, "EJ", true), "")
	lane.advance_clock(2.0)
	await _press(KEY_F3)
	assert_same(tool.target(), hall.lane.view.stuck_object(&"elevator.assembly"))
	assert_string_contains(tool.report.text, "EC   2.00")
	assert_string_contains(tool.report.text, "Elevator blocked")
	assert_eq(lane.displayed_code(), "")
	await _press(KEY_F7)
	assert_ne(tool.target(), hall.lane.view.stuck_object(&"elevator.assembly"))
	lane.advance_clock(4.0)
	assert_eq(lane.displayed_code(), "EJ")
	var deck := hall.lane.deck
	var pin := hall.lane.view.stuck_object(&"elevator.assembly") as Pin
	assert_true(deck.elevator_contact.take_pin(pin, &"", HandGrab.find(get_tree())).validated)
	tool._refresh()
	assert_string_contains(tool.report.text, "Pin clear")
	assert_string_contains(MechanicUiText.machine_status(lane, 1), "Pin clear")
	assert_false(lane.elevator_turning())


func test_inspector_uses_live_belt_and_independent_jaw_readings_outside_expert() -> void:
	var panel: Variant = ui.panel("physics_inspector")
	var deck := hall.lane.deck
	var initial := Config.assistance_level
	Config.assistance_level = AssistanceFilter.LEVEL_BEGINNER
	panel._settings_changed()
	await _press(KEY_F3)
	panel._aim = deck.holder_pin(1)
	await wait_physics_frames(2)
	panel._refresh()
	if deck.belts.solver != null:
		assert_string_contains(panel.report.text, "Pit sag")
		assert_string_contains(panel.report.text, "Feed sag")
	if deck._lift.physics != null:
		var lift := deck._lift
		for tension: int in [2, 3, 0]:
			lift.chain_tension = tension
			lift.on_game_time(0.0)
			panel._refresh()
			var peak := 0.0
			for link: Vector2 in lift.physics.link_loads(lift.advance):
				peak = maxf(peak, link.x)
			assert_string_contains(panel.report.text, "Peak %.0f N" % peak)
		lift.chain_tension = 2
		lift.on_game_time(0.0)
	var pair := deck.jaws.jaw(1)
	if pair != null:
		assert_string_contains(panel.report.text, "Jaw 01")
		assert_string_contains(panel.report.text, "%.1f / %.1f N" % [pair.force_n(0), pair.force_n(1)])
	Config.assistance_level = AssistanceFilter.LEVEL_EXPERT
	panel._settings_changed()
	await wait_physics_frames(2)
	panel._refresh()
	assert_false(panel.report.text.contains("Pit sag"))
	assert_false(panel.report.text.contains("Peak "))
	assert_false(panel.report.text.contains("Jaw 01"))
	Config.assistance_level = initial
	panel._settings_changed()
	await _press(KEY_F3)
