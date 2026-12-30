extends GutTest
## Expert can see the same display, switch trace and measurements. The
## overlays must never identify a hidden cause, even across a level change.

var hall: BowlingCenter
var lane: LaneController
var ui: UiRoot
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.reveal_root_cause, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	ui = UiRoot.find(get_tree())
	ui.close_all()
	lane = hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 3081), "")
	lane.clock_running = false


func after_each() -> void:
	ui.close_all()
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.set_reveal_root_cause(before[2])
	Config.rng_seed = before[3]


func _visible_text(root: Control) -> String:
	var lines := PackedStringArray()
	for label: Label in root.find_children("*", "Label", true, false):
		if label.is_visible_in_tree():
			lines.append(label.text)
	return " ".join(lines)


func test_expert_keeps_circuit_legend_without_remote_diagnosis_or_repair() -> void:
	var panel := ui.panel("sandbox_panel") as SandboxPanel
	var card := panel.drive_health
	var motor := lane.machine_view().driver.table_condition
	motor.fuse_cw = 1.0
	motor.wear = 1.0
	panel.open()
	assert_string_contains(card._state.text, "F1 open")
	assert_eq(hall.session.set_level(&"expert"), "")
	await wait_process_frames(18)
	assert_string_contains(card.circuits.text, "F1")
	assert_false(card._stress.is_visible_in_tree())
	assert_false(card._wear.is_visible_in_tree())
	assert_false(_visible_text(card).contains("F1 open"))
	assert_false(_visible_text(card).contains("seized"))
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	assert_true(lane.machine_pair(1).power.main_power_on)
	for button: Button in [card.electrical, card.mechanical]:
		button.pressed.emit()
		assert_string_contains(card.feedback.text, "Field service")
		assert_string_contains(card.feedback.text, "STOP")
		assert_false(card.feedback.text.contains("lock out"))
	assert_eq(motor.fuse_cw, 1.0)
	assert_eq(motor.wear, 1.0)


func test_expert_guide_distinguishes_shared_stops_and_optional_power_controls() -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	var guide := ui.panel("repair_guide")
	guide.call("open")
	guide.call("show_code", "BA")
	var text := _visible_text(guide.get("steps_box"))
	assert_string_contains(text, "both lanes to STOP")
	assert_string_contains(text, "01 and 02 or 03 and 04")
	assert_string_contains(text, "lockout are optional")
	assert_string_contains(text, "If you switched off MAIN POWER")
	assert_string_contains(text, "affected NEXGEN switches at STOP together for five seconds")
	assert_true(lane.machine_pair(1).power.main_power_on)
	guide.call("close")


func test_assistant_keeps_manual_text_separate_from_simulator_exception() -> void:
	var panel := ui.panel("assistant_panel") as AssistantPanel
	panel.toggle()
	const REFERENCE := "CE manual, p. 38 · Lockout"
	panel._on_answered({"message": REFERENCE})
	assert_string_contains(_visible_text(panel), REFERENCE)
	assert_string_contains(_visible_text(panel), MechanicUiText.GAME_STOP_NOTE)
	assert_eq(panel.entries.back().text, REFERENCE)


func test_quick_service_cannot_restore_multiple_open_links() -> void:
	var panel := ui.panel("sandbox_panel") as SandboxPanel
	var motor := lane.machine_view().driver.table_condition
	motor.fuse_cw = 1.0
	motor.contact_wear = 1.0
	assert_eq(hall.controls.operate(OperatorControls.STOP_RUN), "")
	panel.open()
	panel.drive_health.electrical.pressed.emit()
	assert_eq(motor.fuse_cw, 1.0)
	assert_eq(motor.contact_wear, 1.0)
	assert_string_contains(panel.drive_health.feedback.text, "[F]")


func test_live_inspector_keeps_switch_feedback_without_auto_locating_faults() -> void:
	var inspector: Variant = ui.panel("physics_inspector")
	var panel := ui.panel("sandbox_panel") as SandboxPanel
	assert_eq(lane.configure_drive_fault(1, NexgenCycle.SWEEP, &"power_loss", 400), "")
	lane.machine_view().driver.table_condition.fuse_cw = 1.0
	assert_true(lane.inject_incident("EJ", "pin_caught", 1))
	lane.advance_clock(6.1)
	var key := InputEventAction.new()
	key.action = &"physics_inspector"
	key.pressed = true
	get_viewport().push_input(key)
	await wait_physics_frames(5)
	assert_same(inspector.target(), hall.lane.view.stuck_object(&"elevator.assembly"))
	assert_string_contains(inspector.report.text, "F1 open")
	assert_string_contains(inspector.report.text, "power loss")
	assert_eq(hall.session.set_level(&"expert"), "")
	await wait_physics_frames(18)
	assert_string_contains(inspector.report.text, "EJ")
	assert_string_contains(inspector.report.text, "EC")
	assert_string_contains(inspector.report.text, "TS2")
	assert_ne(inspector.target(), hall.lane.view.stuck_object(&"elevator.assembly"))
	for hidden: String in ["Elevator blocked", "F1 open", "power loss", "Wear", "Heat"]:
		assert_false(inspector.report.text.contains(hidden), hidden)
	panel.open()
	assert_false(panel.drive_status.text.contains("power loss"))


func test_profile_history_shows_detected_code_without_unresolved_cause_or_odds() -> void:
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["03"].EJ = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 3081)
	lane.opportunity(3, &"elevator")
	assert_eq(lane.probability_history().size(), 1)
	var journal := ui.panel("fault_settings") as FaultSettings
	assert_eq(hall.session.set_level(&"expert"), "")
	journal.open()
	journal.show_history()
	assert_false(journal.show_open_causes.is_visible_in_tree())
	assert_false(_visible_text(journal.history_list).contains("Lane 03"))
	lane.advance_clock(6.1)
	journal.show_open_causes.button_pressed = true
	await wait_process_frames(36)
	var text := _visible_text(journal.history_list)
	assert_string_contains(text, "Code EJ")
	assert_string_contains(text, "Lane 03")
	assert_false(text.contains("100.00%"))
	assert_false(text.contains("elevator.assembly"))
	assert_false(text.contains(MachineProbabilities.label_for("EJ")))


func test_old_assistant_guidance_is_hidden_when_entering_expert() -> void:
	var assistant := ui.panel("assistant_panel") as AssistantPanel
	assistant.toggle()
	assert_true(lane.inject_incident("J1", "foreign_object", 0))
	hall.runner.run([{"type": "show_repair_step", "step_id": "remove_stuck_object"}])
	var step := "Remove the pin, broken part or tool"
	assert_string_contains(_visible_text(assistant.conversation), step)
	assert_eq(hall.session.set_level(&"expert"), "")
	hall.runner.run([{"type": "show_info", "component_id": "table.switch_ts1"}])
	var text := _visible_text(assistant.conversation)
	assert_false(text.contains(step))
	assert_string_contains(text, "Reading")
