extends GutTest
## Drive controls change one physical motor. There is no code picker or
## repair bypass in Center Operations.

var hall: BowlingCenter
var panel: SandboxPanel
var lane: LaneController
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	panel = ui.panel("sandbox_panel") as SandboxPanel
	lane = hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 109), "")
	lane.clock_running = false
	panel.open()
	await wait_process_frames(4)


func after_each() -> void:
	UiRoot.find(get_tree()).close_all()
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _pick(picker: OptionButton, index: int) -> void:
	picker.select(index)
	picker.item_selected.emit(index)


func test_airflow_and_wear_rate_follow_the_selected_motor_without_arming_an_exercise() -> void:
	var card := panel.drive_health
	var bounds := (panel.get_node("Panel") as Control).get_global_rect()
	# A square headless surface expands the virtual viewport vertically.
	bounds.size.y = minf(bounds.size.y, 720.0 - 2.0 * UiTheme.MARGIN)
	for control: Control in [card, card.airflow, card.aging, card.apply, card.mechanical, card.electrical, panel.drive_arm, panel.drive_help]:
		assert_true(control.is_visible_in_tree())
		assert_true(bounds.encloses(control.get_global_rect()), "%s inside F9 at 720p" % control.name)
	for number: int in range(1, 5):
		_pick(panel.drive_lane, panel.drive_lane.get_item_index(number))
		assert_string_contains(card.circuits.text, "F1" if number % 2 else "F4")
		assert_string_contains(card.circuits.text, "F3" if number % 2 else "F2")
		assert_eq(card.airflow.value, 100.0)
		card.airflow.value = number
		_pick(card.aging, card.aging.get_item_index(1000))
		await wait_process_frames(18)
		assert_eq(card.airflow.value, float(number), "refresh keeps unapplied edits")
		card.apply.pressed.emit()
		assert_eq(lane.displayed_code(number), "")
		assert_true(lane.machine_view(number).driver.drive_fault.is_empty())
		_pick(panel.drive_component, 1)
		assert_string_contains(card.circuits.text, "Sweep")
		assert_eq(card.airflow.value, 100.0)
		assert_eq(card.aging.get_selected_id(), 1)
		_pick(panel.drive_component, 0)
		assert_eq(card.airflow.value, float(number))
		assert_eq(card.aging.get_selected_id(), 1000)
	assert_true(lane.probability_history().is_empty())


func test_center_operations_allows_service_but_only_sandbox_controls_aging() -> void:
	var card := panel.drive_health
	panel.close()
	assert_eq(hall.session.start(Config.MODE_CENTER_OPERATIONS, &"expert", 119), "")
	panel.open()
	assert_true(card.is_visible_in_tree())
	assert_false(panel.tools_box.is_visible_in_tree())
	for control: Control in [card.airflow, card.aging, card.apply, panel.drive_arm, panel.drive_kind]:
		assert_false(control.is_visible_in_tree())
	for button: Button in [card.mechanical, card.electrical]:
		assert_true(button.is_visible_in_tree())
		button.pressed.emit()
		assert_string_contains(card.feedback.text, "STOP")
		assert_eq(lane.displayed_code(1), "")
	card.airflow.value = 0
	card.apply.pressed.emit()
	assert_eq(lane.drive_condition(1, NexgenCycle.TABLE).airflow, 100)
	assert_eq(hall.session.start(Config.MODE_FREE_BOWLING, &"beginner", 120), "")
	panel.open()
	assert_false(card.is_visible_in_tree())
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 121, "75"), "")
	panel.open()
	assert_false(card.is_visible_in_tree())


func test_continuous_distributor_uses_duty_settings_without_a_stroke_trigger() -> void:
	var card := panel.drive_health
	assert_eq(panel.drive_component.item_count, 3)
	if panel.drive_component.item_count < 3:
		return
	_pick(panel.drive_component, 2)
	assert_eq(panel.drive_component.get_selected_metadata(), PinDeck.DISTRIBUTOR_MOTOR)
	assert_true(card.is_visible_in_tree())
	assert_false(card._stress.is_visible_in_tree())
	for control: Control in [panel.drive_kind, panel.drive_arm, panel.drive_service, panel.drive_percent, panel.drive_status, panel.drive_help]:
		assert_false(control.is_visible_in_tree())
	card.airflow.value = 0.0
	_pick(card.aging, card.aging.get_item_index(100))
	card.apply.pressed.emit()
	lane.advance_clock(0.5)
	await wait_process_frames(20)
	assert_eq(lane.drive_condition(1, PinDeck.DISTRIBUTOR_MOTOR).airflow, 0)
	assert_eq(lane.drive_condition(1, PinDeck.DISTRIBUTOR_MOTOR).aging, 100)
	assert_gt(card._heat.value, 0.0)
	assert_true((panel.get_node("Panel") as Control).get_global_rect().encloses(card.get_global_rect()))
	_pick(panel.drive_component, 0)
	assert_true(panel.drive_arm.is_visible_in_tree())
	assert_true(card._stress.is_visible_in_tree())
	assert_eq(card.airflow.value, 100.0)
	var edit := card.airflow.get_line_edit()
	edit.grab_focus()
	await wait_process_frames(3)
	edit.select_all()
	var key := InputEventKey.new()
	key.keycode = KEY_0
	key.unicode = 48
	key.pressed = true
	get_viewport().push_input(key)
	card.apply.grab_focus()
	card.apply.pressed.emit()
	assert_eq(lane.drive_condition(1, NexgenCycle.TABLE).airflow, 0, "commit the typed edit before Update")


func test_service_repairs_only_the_selected_damage_and_never_erases_heat() -> void:
	_pick(panel.drive_lane, panel.drive_lane.get_item_index(4))
	var card := panel.drive_health
	var drive := lane.machine_view(4).driver.table_condition
	drive.apply_profile(1.0)
	drive.load_step(1.1, 1.0, 0.0, 0.0, false)
	await wait_process_frames(20)
	assert_string_contains(card._state.text, "F4 open")
	assert_string_contains(card._state.text, "seized")
	assert_string_contains(card._stress.text, "CW 100.0%")
	assert_gt(card._heat.value, 0.0)
	assert_eq(card._wear.value, 100.0)
	assert_true((panel.get_node("Panel") as Control).get_global_rect().encloses(card.get_global_rect()))
	card.electrical.pressed.emit()
	assert_string_contains(card.feedback.text, "STOP")
	assert_false(drive.available(false))
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 4)), "")
	card.mechanical.pressed.emit()
	assert_eq(drive.wear, 0.0)
	assert_false(drive.available(false))
	assert_string_contains(card._state.text, "F4 open")
	card.electrical.pressed.emit()
	assert_true(drive.available(false))
	assert_gt(card._heat.value, 0.0)
	assert_true(lane.is_isolated(4))


func test_inspector_displays_all_three_motors_and_partial_return_heat_only_for_the_selected_pair() -> void:
	panel.close()
	var inspector: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	lane.block_return(3, "ball")
	lane.advance_clock(2.0)
	var key := InputEventAction.new()
	key.action = &"physics_inspector"
	key.pressed = true
	get_viewport().push_input(key)
	await wait_physics_frames(6)
	assert_string_contains(inspector.report.text, "Table    ")
	assert_string_contains(inspector.report.text, "Sweep    ")
	assert_string_contains(inspector.report.text, "Distributor    ")
	assert_string_contains(inspector.report.text, "Wear")
	assert_string_contains(inspector.report.text, "Stall 0.00 s    Heat 0%")
	for number: int in [3, 4]:
		inspector.number = number
		inspector._refresh()
		assert_string_contains(inspector.report.text, "Stall 2.00 s    Heat 50%")
		await wait_process_frames(4)
		assert_true(get_viewport().get_visible_rect().encloses(inspector._card.get_global_rect()))
