extends GutTest
## Exercise F9 through the actual panel. Arming a mechanical condition must
## leave the fault engine and the machine's next code entirely independent.

var _center: BowlingCenter
var _panel: SandboxPanel
var _lane: LaneController
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	_center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(_center)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	_panel = ui.panel("sandbox_panel") as SandboxPanel
	_lane = _center.lane.controller
	assert_eq(_center.session.start(Config.MODE_SANDBOX, &"beginner", 452), "")
	_lane.clock_running = false
	var show := InputEventAction.new()
	show.action = &"toggle_sandbox"
	show.pressed = true
	get_viewport().push_input(show)
	await wait_process_frames(3)
	assert_true(_panel.drive_arm.is_visible_in_tree())


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _pick(picker: OptionButton, index: int) -> void:
	picker.select(index)
	picker.item_selected.emit(index)


func test_arm_and_cancel_on_both_pairs_without_selecting_a_code() -> void:
	assert_eq(_panel.drive_lane.item_count, 4)
	assert_eq(_panel.drive_percent.value, 50.0)
	var bounds := (_panel.get_node("Panel") as Control).get_global_rect()
	assert_true(get_viewport().get_visible_rect().encloses(bounds), "Fit F9 in the viewport")
	for control: Control in [_panel.drive_lane, _panel.drive_component, _panel.drive_kind, _panel.drive_percent,
			_panel.drive_arm, _panel.drive_service, _panel.drive_status, _panel.drive_help]:
		assert_true(bounds.encloses(control.get_global_rect()), "Fit %s in F9" % control.name)
	for hint: String in ["SET", "F3", "STOP", "restart"]:
		assert_string_contains(_panel.drive_help.text, hint)
	assert_false(_panel.drive_help.text.contains("lock out"))
	_panel.code_picker.select(-1)
	for number: int in range(1, 5):
		_pick(_panel.drive_lane, _panel.drive_lane.get_item_index(number))
		_pick(_panel.drive_component, int(number > 2))
		_pick(_panel.drive_kind, number % 2)
		var idle := _lane.drive_fault_status(number)
		assert_eq(_panel.drive_status.text, idle)
		_panel.drive_percent.value = [0, 37, 64, 100][number - 1]
		_panel.drive_arm.pressed.emit()
		var fault := _lane.machine_view(number).driver.drive_fault
		assert_eq(fault.get("component"), NexgenCycle.SWEEP if number > 2 else NexgenCycle.TABLE)
		assert_eq(fault.get("kind"), &"jam" if number % 2 == 0 else &"power_loss")
		assert_eq(fault.get("phase"), [50, 370, 640, 950][number - 1])
		assert_eq(_panel.drive_status.text, _lane.drive_fault_status(number))
		assert_string_contains(_panel.drive_status.text, "armed")
		assert_true(_lane.machine_view(1 if number > 1 else 2).driver.drive_fault.is_empty())
		assert_eq(_lane.displayed_code(number), "")
		assert_true(_lane.machine(number).draw_log.is_empty())
		assert_false(_lane.machine(number).faults.has_forced())
		assert_eq(_panel.selected_code(), "")
		_panel.drive_service.pressed.emit()
		assert_true(_lane.machine_view(number).driver.drive_fault.is_empty())
		assert_eq(_panel.drive_status.text, idle)
	assert_true(_lane.probability_history().is_empty())


func test_refusal_keeps_the_same_condition_until_matching_service() -> void:
	_panel.drive_arm.pressed.emit()
	var armed := _panel.drive_status.text
	_panel.close()
	_panel.open()
	assert_eq(_panel.drive_status.text, armed)
	for picker: OptionButton in [_panel.drive_component, _panel.drive_kind]:
		_pick(picker, 1)
		_panel.drive_service.pressed.emit()
		assert_string_contains(_panel.drive_help.text, "does not address")
		assert_eq(_panel.drive_status.text, armed)
		_pick(picker, 0)
	_panel.drive_service.pressed.emit()
	assert_ne(_panel.drive_status.text, armed)
	assert_eq(_panel.drive_help.text, SandboxPanel.DRIVE_HELP)


func test_leaving_sandbox_hides_and_rejects_stale_drive_actions() -> void:
	_panel.drive_arm.pressed.emit()
	assert_eq(_center.session.start(Config.MODE_FREE_BOWLING, &"beginner", 453), "")
	_panel.open()
	assert_false(_panel.drive_arm.is_visible_in_tree())
	assert_false(_panel.drive_service.is_visible_in_tree())
	for action: Button in [_panel.drive_arm, _panel.drive_service]:
		action.pressed.emit()
		assert_string_contains(_panel.status_label.text, "only in a Sandbox session")
		assert_true(_lane.machine_view(1).driver.drive_fault.is_empty())
		assert_eq(_lane.displayed_code(1), "")
