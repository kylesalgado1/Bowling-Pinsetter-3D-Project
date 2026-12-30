extends GutTest
## Go through the title screen, including the default Free Bowling selection.
var hall: BowlingCenter
var ui: UiRoot
var menu: MainMenu
var panel: FaultSettings
var previous_path: String


func before_each() -> void:
	ComponentRegistry.clear()
	previous_path = Config.fault_profiles_path
	Config.fault_profiles_path = "user://practice_start_%d.json" % OS.get_process_id()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var profile := FaultProfiles.factory(0)
	for code: String in ["EJ", "EL", "J1", "J2", "P0", "01", "02", "03", "04", "05", "06", "07", "08", "09"]:
		profile.rows["01"][code] = {"percent": 100.0, "enabled": true}
	assert_eq(FaultProfiles.new().persist(Config.fault_profiles_path, profile), "")
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	ui = UiRoot.find(get_tree())
	menu = ui.panel("main_menu") as MainMenu
	panel = ui.panel("fault_settings") as FaultSettings
	assert_true(menu.at_title())
	assert_eq(menu.selected_mode(), Config.MODE_FREE_BOWLING)


func after_each() -> void:
	PinDeck.loads_early = false
	ui.close_all()
	await wait_physics_frames(2)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Config.fault_profiles_path))
	Config.fault_profiles_path = previous_path
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()


func test_saved_rates_start_one_physical_cycle_from_title_without_automatic_traffic() -> void:
	# With every rate at 100% a rack that drops first jams at station 01, before the table can set.
	# Start with that rack in the holders, so that the set stroke draws the first trial.
	PinDeck.loads_early = true
	var before := FileAccess.get_sha256(Config.fault_profiles_path)
	menu.fault_button.pressed.emit()
	assert_true(panel.start_practice_button.is_visible_in_tree())
	assert_false(panel.auto_cycle.button_pressed)
	assert_string_contains(panel.start_practice_button.text, "01")
	panel.start_practice_button.pressed.emit()
	assert_false(ui.has_modal())
	assert_eq(hall.session.mode, Config.MODE_CENTER_OPERATIONS)
	assert_eq(PlayerController.find(get_tree()).role, PlayerController.ROLE_MECHANIC)
	assert_true(hall.lane.cycle.running)
	assert_eq(hall.lane.controller.displayed_code(1), "")
	# Leave history open before the first trial. Both the new condition
	# and the later controller display must appear without user refresh.
	panel.open()
	panel.show_history()
	assert_true(await wait_until(func() -> bool: return hall.lane.controller.displayed_code(1) == "J1", 8.0))
	assert_true(await wait_until(_history_shows.bind("Code J1"), 1.0))
	panel.close()
	assert_not_null(hall.lane.view.stuck_object(&"table.swing_shaft"))
	assert_true(hall.lane.controller.deliveries.is_empty())
	assert_eq(FileAccess.get_sha256(Config.fault_profiles_path), before)
	panel.open()
	assert_false(panel.start_practice_button.is_visible_in_tree())
	assert_true(panel.cycle_button.is_visible_in_tree())


func _history_shows(text: String) -> bool:
	for label: Label in panel.history_list.find_children("*", "Label", true, false):
		if label.text == text:
			return true
	return false


func test_start_with_an_edited_pair_uses_that_pair_and_selected_sandbox() -> void:
	menu.mode_picker.select(Config.MODE_TITLES.keys().find(Config.MODE_SANDBOX))
	menu.fault_button.pressed.emit()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.select_scope("03/04")
	panel.rates["JAM"].value = 100.0
	assert_string_contains(panel.start_practice_button.text, "04")
	panel.start_practice_button.pressed.emit()
	assert_eq(hall.session.mode, Config.MODE_SANDBOX)
	assert_true(hall.lane.cycles[3].running)
	# Mostly the first ball jams after 4.5 s. It can also push the pin aside first, and then it takes longer.
	assert_true(await wait_until(hall.lane.controller.service_for(3).blocked, 30.0))
	assert_false(hall.lane.controller.service_for(1).blocked())
	assert_eq(hall.lane.controller.displayed_code(4), "")
	panel.open()
	panel.show_history()
	assert_true(_history_shows("No code"), "A cold jam is visible before a thermal trip")
	assert_true(await wait_until(_history_shows.bind("Code BA"), 6.0), "The same row updates on trip")
	assert_true(_history_shows("Lane 04"))
	assert_eq(hall.lane.controller.machine_state(3), &"running")
	assert_false(_history_shows("No code"))
	assert_eq(panel.history_list.get_child_count(), 1)
	assert_true(hall.lane.controller.deliveries.is_empty())


func test_mechanic_role_alone_preserves_free_bowling_and_never_auto_restarts() -> void:
	menu.mechanic_button.pressed.emit()
	assert_eq(hall.session.mode, Config.MODE_FREE_BOWLING)
	assert_false(hall.lane.controller.probability_enabled)
	panel.open()
	assert_false(panel.start_practice_button.is_visible_in_tree())
	assert_false(menu.start_practice().is_empty())
	assert_eq(hall.session.mode, Config.MODE_FREE_BOWLING)


func test_all_rates_at_100_show_real_controller_code_from_the_title_shortcut() -> void:
	# A rack that drops first can lodge at a station, and that code only shows after its timeout.
	# Start with the rack in the holders, so that the set stroke draws the first trial.
	PinDeck.loads_early = true
	menu.open_fault_settings()
	panel.select_profile(4)
	for entry: Dictionary in panel.draft.rows["01"].values():
		entry.enabled = true
		entry.percent = 100.0
	assert_eq(panel.apply(), "")
	panel.close()
	var before := FileAccess.get_sha256(Config.fault_profiles_path)
	var display := ui.panel("practice_display")
	assert_false(display.is_visible_in_tree())
	assert_true(menu.practice_button.is_visible_in_tree())
	assert_string_contains(menu.practice_button.text, "01")
	menu.practice_button.pressed.emit()
	assert_true(hall.lane.cycle.running)
	assert_eq(hall.lane.controller.displayed_code(1), "")
	assert_true(await wait_until(func() -> bool: return hall.lane.controller.displayed_code(1) != "", 10.0))
	await wait_physics_frames(20)
	var code := hall.lane.controller.displayed_code(1)
	assert_true(code in ["65", "75"])
	assert_true(display.is_visible_in_tree())
	assert_eq((display.find_child("Lane01", true, false) as Label).text, code)
	assert_eq((display.find_child("Lane04", true, false) as Label).text, "–")
	assert_eq(FileAccess.get_sha256(Config.fault_profiles_path), before)
	menu.open()
	await wait_physics_frames(2)
	assert_false(display.is_visible_in_tree())
	assert_false(menu.practice_button.is_visible_in_tree())


func test_quick_practice_follows_an_enabled_off_camera_lane() -> void:
	menu.open_fault_settings()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.select_scope("04")
	panel.rates["75"].value = 100.0
	assert_eq(panel.apply(), "")
	panel.close()
	assert_string_contains(menu.practice_button.text, "04")
	menu.practice_button.pressed.emit()
	assert_true(await wait_until(func() -> bool: return hall.lane.controller.displayed_code(4) == "75", 3.0))
	await wait_physics_frames(20)
	var display := ui.panel("practice_display")
	assert_true(display.is_visible_in_tree())
	assert_eq((display.find_child("Lane04", true, false) as Label).text, "75")
	assert_eq((display.find_child("Lane01", true, false) as Label).text, "–")
	assert_eq(hall.lane.controller.displayed_code(1), "")


func test_quick_practice_el_stops_only_the_jammed_lane_after_five_seconds() -> void:
	menu.open_fault_settings()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.select_scope("01")
	panel.rates["EL"].value = 100.0
	assert_eq(panel.apply(), "")
	panel.close()
	menu.practice_button.pressed.emit()
	var lane := hall.lane
	var controller := lane.controller
	var elevator := lane.view.elevator
	var building := CenterBuilding.find(get_tree())
	assert_eq(controller.sensor_reading(&"shark.pin_count_switch"), "open")
	# Wait for the returning rack to reach the guides before stepping the watchdog.
	var held: bool = await wait_until(func() -> bool:
		return controller.sensor_reading(&"shark.pin_count_switch") == "closed",
		30.0, "A returning pin holds the shark switch")
	assert_true(held)
	if not held:
		return
	assert_true(lane.view.shark.linkage_held())
	assert_false(lane.deck.shark_pins().is_empty())
	await _run_el_timer(4999)
	assert_eq(controller.displayed_code(), "")
	assert_true(elevator.is_turning())
	assert_true(building.pin_lights[0].is_visible_in_tree())
	controller.advance_clock(0.001)
	assert_eq(controller.displayed_code(), "EL")
	assert_eq(controller.machine_state(), &"stopped_fault")
	assert_true(lane.view.driver.paused)
	assert_false(elevator.is_turning())
	var stopped_at := elevator.advance
	var pulses := elevator.pulses_sent
	# More than one shovel pitch passes on a healthy machine.
	controller.advance_clock(3.0)
	await wait_physics_frames(3)
	assert_eq(elevator.advance, stopped_at)
	assert_eq(elevator.pulses_sent, pulses)
	assert_eq(lane.view.shark.pins_passed, 0)
	assert_false(building.pin_lights[0].is_visible_in_tree())
	for index: int in range(1, 4):
		assert_true(lane.views[index].elevator.is_turning())
		assert_true(building.pin_lights[index].is_visible_in_tree())
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	await wait_physics_frames(3)
	assert_eq(controller.displayed_code(), "")
	assert_eq(controller.machine_state(), &"running")
	assert_true(lane.view.shark.linkage_held())
	assert_true(elevator.is_turning())
	assert_true(building.pin_lights[0].is_visible_in_tree())
	await _run_el_timer(4999)
	assert_eq(controller.displayed_code(), "")
	assert_gt(elevator.advance, stopped_at)
	controller.advance_clock(0.001)
	await wait_physics_frames(3)
	assert_eq(controller.displayed_code(), "EL")
	assert_true(controller.is_case_open())
	assert_true(lane.view.driver.paused)
	assert_false(elevator.is_turning())
	assert_false(building.pin_lights[0].is_visible_in_tree())


## Let the pin-count switch stay closed until the EL timer reads `ms`, then hold the clock.
## The chain pulls each loaded shovel through a spring, and the drive slips when a shovel
## lags (docs/RIGID_MACHINE.md, "Pit and elevator"). A clock that jumps ahead of the physics
## leaves the shovels behind and stops the chain. So the time passes with the frames, as in play.
func _run_el_timer(ms: int) -> void:
	var controller := hall.lane.controller
	var monitors := controller.machine(1).monitors
	var tick_ms := 1000.0 / Engine.physics_ticks_per_second
	var started := monitors.elapsed_ms("EL")
	controller.clock_running = true
	for tick: int in floori((ms - started) / tick_ms) - 1:
		await get_tree().physics_frame
	controller.clock_running = false
	controller.flush_clock()
	# Three causes leave at most one tick each: the loop ends one early, its count is rounded
	# down, and the frame signal comes before its own tick is counted.
	var left := ms - monitors.elapsed_ms("EL")
	assert_between(left, 1, ceili(3.0 * tick_ms), "the jam held the switch closed all the time")
	controller.advance_clock(left / 1000.0)
	assert_eq(monitors.elapsed_ms("EL"), ms)


func test_quick_practice_09_stops_after_40_seconds_and_blocks_premature_throws() -> void:
	menu.open_fault_settings()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.select_scope("01")
	panel.rates["09"].value = 100.0
	panel.start_practice_button.pressed.emit()
	var lane := hall.lane
	var controller := lane.controller
	assert_eq(hall.session.mode, Config.MODE_CENTER_OPERATIONS)
	assert_true(lane.bowler.allow_premature)
	# Let the real rack and elevator feed station 9. The timeout starts at the
	# blocked transfer, regardless of how long the pin spent on the way there.
	var jammed: bool = await wait_until(func() -> bool:
		return controller.physical_field(&"distributor.pin_station.09", &"obstruction") == "pin",
		60.0, "station 9 feed")
	assert_true(jammed)
	if not jammed:
		return
	assert_null(lane.deck.holder_pin(9))
	controller.clock_running = false
	controller.flush_clock()
	var started := int(controller.probability_history()[0].clock_ms)
	controller.advance_clock((started + 39999 - controller.clock_ms()) / 1000.0)
	assert_eq(controller.displayed_code(), "")
	assert_true(lane.view.elevator.is_turning())
	assert_true(lane.bowler.can_throw())
	controller.advance_clock(0.001)
	assert_eq(controller.displayed_code(), "09")
	assert_eq(controller.machine_state(), &"stopped_fault")
	assert_true(lane.view.driver.paused)
	assert_false(lane.view.elevator.is_turning())
	assert_true(lane.views[1].elevator.is_turning())
	assert_false(lane.bowler.can_throw())
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(controller.displayed_code(), "")
	assert_false(controller.is_case_open())
	assert_eq(controller.machine_state(), &"running")
	assert_eq(controller.verification_status(), &"pending")
	assert_false(lane.view.driver.paused)
	controller.advance_clock(40.0)
	assert_eq(controller.displayed_code(), "09")
	assert_true(controller.is_case_open())
	assert_true(lane.view.driver.paused)
	assert_false(lane.bowler.can_throw())


func test_title_practice_with_only_59_runs_the_detector_test() -> void:
	menu.open_fault_settings()
	panel.select_profile(FaultProfiles.CUSTOM)
	panel.select_scope("03")
	panel.rates["59"].value = 100.0
	panel.start_practice_button.pressed.emit()
	var lane := hall.lane.controller
	lane.clock_running = false
	assert_eq(lane.machine_state(3), &"machine_cycling_diagnostics")
	lane.advance_clock(40.0)
	assert_eq(lane.displayed_code(3), "59")
	assert_eq(lane.displayed_code(1), "")
	assert_false(lane.machine(3).safety.stop_run_at_stop, "the practice rack returns its own switch to RUN")
