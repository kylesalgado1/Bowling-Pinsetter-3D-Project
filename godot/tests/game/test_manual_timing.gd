extends GutTest
## Cover the menu selection and exact replay of the two pairs with timers
## already beyond the old training deadline when the save was written.

const MAIN := preload("res://scenes/bowling_center/main.tscn")
const Pages := preload("res://scripts/ui/repair_pages.gd")
var center: BowlingCenter
var menu: MainMenu
var lane: LaneController
var _mode: StringName
var _level: StringName
var _seed: int
var _reveal: bool


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	_reveal = Config.reveal_root_cause
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = MAIN.instantiate() as BowlingCenter
	add_child_autofree(center)
	center.saves.save_dir = "user://manual_timing_test_%d" % OS.get_process_id()
	await wait_physics_frames(3)
	menu = UiRoot.find(get_tree()).panel("main_menu") as MainMenu
	lane = center.lane.controller
	lane.clock_running = false


func after_each() -> void:
	var path := ProjectSettings.globalize_path(center.saves.save_dir)
	if DirAccess.dir_exists_absolute(path):
		DirAccess.remove_absolute(path.path_join("slot_0.json"))
		DirAccess.remove_absolute(path)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.set_reveal_root_cause(_reveal)
	Config.rng_seed = _seed


func _pick(picker: OptionButton, value: String) -> void:
	for i: int in picker.item_count:
		if str(picker.get_item_metadata(i)) == value:
			picker.select(i)
			picker.item_selected.emit(i)
			return
	fail_test("Missing %s" % value)


func _advance(ms: int) -> void:
	while ms > 0:
		var step := mini(ms, 5000)
		for bank: LanePair in [lane.pair, lane.second_pair]:
			bank.advance_time_ms(step)
			for side: int in 2:
				bank.handle_event(side, &"elevator_pulsed")
		ms -= step


func test_manual_timing_survives_save_and_resumes_after_the_training_deadline() -> void:
	assert_false(menu.selected_manual_timing())
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	_pick(menu.scenario_picker, "09")
	menu.timing_picker.select(1)
	menu.timing_picker.item_selected.emit(1)
	menu.start_button.pressed.emit()
	assert_true(center.session.manual_timing)
	assert_true(lane.second_pair.inject_incident(1, "03"))
	_advance(51000)
	assert_eq(center.saves.save_slot(0), "")
	assert_eq(center.session.start(Config.MODE_FREE_BOWLING, &"beginner", 4), "")
	assert_false(lane.manual_timing)
	assert_eq(center.saves.load_slot(0), "")
	for number: int in range(1, 5):
		assert_true(lane.machine(number).monitors.manual_timing)
		assert_eq(lane.machine(number).monitors.load_ms, 90000)
	assert_true(menu.selected_manual_timing())
	assert_false(menu.has_new_setup())
	assert_string_contains(menu.session_label.text, "Manual timing")
	_advance(38999)
	assert_eq(lane.displayed_code(1), "")
	assert_eq(lane.displayed_code(4), "")
	_advance(1)
	assert_eq(lane.displayed_code(1), "09")
	assert_eq(lane.displayed_code(4), "03")
	var panel := UiRoot.find(get_tree()).panel("nexgen_panel") as NexgenPanel
	panel.refresh()
	assert_string_contains(panel.code_title_label.text, "90 seconds")
	assert_string_contains(Pages.page("09", lane.machine(1).monitors).meaning, "90 seconds")
	menu.open()
	menu.timing_picker.select(0)
	menu.timing_picker.item_selected.emit(0)
	assert_true(menu.has_new_setup())
	assert_true(lane.manual_timing, "Changing the draft keeps the running controller intact")


func test_live_inspector_tracks_the_waiting_holder_until_the_lane_stops() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 10, "09", false, 1, true), "")
	UiRoot.find(get_tree()).close_all()
	lane.clock_running = false
	_advance(21500)
	var panel: Variant = UiRoot.find(get_tree()).panel("physics_inspector")
	var show := InputEventAction.new()
	show.action = &"physics_inspector"
	show.pressed = true
	get_viewport().push_input(show)
	await wait_physics_frames(4)
	assert_string_contains(panel.report.text, "Holder 09    Waiting    21.5 / 90 s")
	_advance(68500)
	await wait_physics_frames(16)
	assert_eq(lane.displayed_code(), "09")
	assert_false(panel.report.text.contains("Waiting    "))


func test_manual_service_waits_for_a_real_pin_after_removing_the_station_obstruction() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 10, "09", false, 1, true), "")
	UiRoot.find(get_tree()).close_all()
	lane.clock_running = false
	var deck := center.lane.views[0].deck
	var contact := NexgenCycle.holder(9)
	await wait_physics_frames(5)
	assert_null(deck.holder_pin(9))
	_advance(90000)
	assert_eq(lane.displayed_code(), "09")
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.verification_status(), &"pending")
	_advance(90000)
	assert_eq(lane.displayed_code(), "09")
	var station := NexgenCycle.station(9)
	assert_true(lane.interact(station, &"inspect").allowed)
	assert_true(lane.interact(station, &"clear_obstruction").validated)
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.sensor_reading(contact), "open")
	assert_eq(lane.verification_status(), &"pending")
	lane.clock_running = true
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(9) != null, 35.0, "physical transfer"))
	assert_eq(lane.sensor_reading(contact), "closed")
	assert_eq(lane.verification_status(), &"passed")
	assert_false(lane.is_case_open())
	assert_true(lane.deliveries.is_empty())


func test_manual_detector_reports_on_the_sample_and_sandbox_edits_keep_timing() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 4, "", false, 1, true), "")
	assert_eq(center.session.sandbox.apply(35), "")
	assert_true(center.session.manual_timing)
	assert_eq(center.session.sandbox.inject_incident("50"), "")
	assert_eq(lane.displayed_code(), "50")
	assert_string_contains(Pages.page("50", lane.machine(1).monitors).check, "next sample")
	assert_true(lane.can_request_restart(1))
	lane.request_restart(1)
	assert_eq(lane.displayed_code(), "50", "Retry samples the same missed detector immediately")
	assert_ne(lane.verification_status(), &"passed")


func test_older_save_uses_training_timing_and_bad_profile_is_refused() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 10, "09"), "")
	var saved := lane.to_save()
	saved.manual_timing = "false"
	assert_ne(LaneController.check_save_shape(saved), "")
	saved.erase("manual_timing")
	assert_eq(center.session.start(Config.MODE_FREE_BOWLING, &"beginner", 9, "", false, 1, true), "")
	assert_true(lane.load_save(saved))
	assert_false(lane.manual_timing)
	_advance(39999)
	assert_eq(lane.displayed_code(), "")
	_advance(1)
	assert_eq(lane.displayed_code(), "09")


func test_malformed_travel_rejected_before_rebuilding_either_pair() -> void:
	var save := lane.to_save()
	var sample := {"component_id": "sweep.assembly", "action": "sweep_once", "excursion": 1000.0, "endpoint": 0.0}
	save.second_pair_log.append({"lane": 1, "entry": {"event": "motion_completed", "payload": sample}})
	assert_eq(LaneController.check_save_shape(save), "")
	sample.endpoint = 0.25
	assert_string_contains(LaneController.check_save_shape(save), "integer")
	sample.endpoint = 1010
	assert_string_contains(LaneController.check_save_shape(save), "endpoint")
	sample.erase("excursion")
	assert_string_contains(LaneController.check_save_shape(save), "together")
	var entry: Dictionary = save.second_pair_log.back().entry
	entry.event = "motion_blocked"
	entry.payload = {"component_id": "sweep.assembly", "drive_resisted": true, "blocker_id": null}
	assert_string_contains(LaneController.check_save_shape(save), "drive resistance")
	entry.payload.blocker_id = ""
	assert_eq(LaneController.check_save_shape(save), "")
