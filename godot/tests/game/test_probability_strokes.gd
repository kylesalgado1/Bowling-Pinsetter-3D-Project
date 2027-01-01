extends GutTest
## End-to-end machine opportunities from the actual mounted decks, motion
## clips and transport. No forced fault, incident or test opportunity input.
const SCENE := "res://scenes/bowling_center/main.tscn"
const SESSION_SEED := 7845
var hall: BowlingCenter
var floor_rig: BowlingLane
var control: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load(SCENE) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	floor_rig = hall.lane
	control = floor_rig.controller


func after_each() -> void:
	control = null
	floor_rig = null
	hall = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


## One guaranteed physical condition on each selected lane. The first
## machine remains a control for cross-lane, scoring and event leakage.
func _configure(jobs: Dictionary) -> void:
	control.start_lane(SESSION_SEED, Config.MODE_SANDBOX)
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	for number: int in jobs:
		var setting: Dictionary = profile.rows["%02d" % number][jobs[number]]
		setting.enabled = true
		setting.percent = 100.0
	control.configure_probabilities(profile, SESSION_SEED)
	assert_true(control.probability_history().is_empty())


func _run(jobs: Dictionary, detect: Array = []) -> void:
	_configure(jobs)
	for number: int in jobs:
		var cycle := floor_rig.cycles[number - 1]
		assert_eq(cycle.deck.standing_mask(), 1023)
		if detect.has(number):
			cycle.view.manual_cycle = true
			cycle.run_cycle(1023, true, true)
		else:
			assert_eq(floor_rig.request_set(number), "")
		assert_true(cycle.running, "a real stroke started on lane %02d" % number)


func _all_stopped(jobs: Dictionary) -> bool:
	for number: int in jobs:
		if control.machine(number).displayed_code() != jobs[number]:
			return false
	return true


func _check_stop(number: int, code: String) -> void:
	var rig := floor_rig.views[number - 1]
	var sim := control.machine(number)
	var tag := "lane %02d, %s" % [number, code]
	assert_eq(sim.displayed_code(), code, tag)
	assert_true(sim.trouble_light, tag)
	assert_true(rig.driver.paused, tag)
	assert_true(sim.draw_log.is_empty(), "no second draw on motion completion")
	assert_eq(sim.probabilities.history.size(), 1, tag)
	if sim.probabilities.history.size() != 1:
		return
	var row := sim.probabilities.history[0]
	assert_eq(row["number"], number, tag)
	assert_eq(row["code"], code, tag)
	assert_eq(row["detected_code"], code, tag)
	assert_eq(row["probability"], 1.0, tag)
	assert_false(row["resolved"], tag)
	assert_eq(rig.physical(StringName(row["component_id"]), ComponentStore.FIELD_FAULT_STATUS), "faulty", tag)
	assert_eq(rig.deck.pins.size(), PinDeck.PIN_COUNT, tag)
	assert_eq(control.machine(1).state(), &"running")
	assert_eq(control.deliveries.size(), 0)


func test_set_samples_each_contact_and_jam_on_real_motions() -> void:
	# Run in groups of three to exercise both pairs without serial waits.
	for jobs: Dictionary in [
		{2: "60", 3: "61", 4: "62"},
		{2: "63", 3: "64", 4: "65"},
		{2: "70", 3: "71", 4: "72"},
		{2: "75", 3: "74", 4: "73"},
		{2: "J1", 3: "J2"},
	]:
		_run(jobs)
		assert_true(await wait_until(_all_stopped.bind(jobs), 10.0, str(jobs)), "stops for %s" % str(jobs))
		for number: int in jobs:
			_check_stop(number, jobs[number])
		if jobs[2] == "J1":
			assert_true(floor_rig.views[1].jammed)
			assert_not_null(floor_rig.views[1].stuck_object(&"table.swing_shaft"))
			assert_true(floor_rig.views[2].table_held)
			assert_not_null(floor_rig.views[2].stuck_object(NexgenCycle.TABLE))
			assert_true(await wait_until(floor_rig.views[1].ts1.is_made, 1.0, "TS1 arm lifted on the return"))
			await _service_obstruction(2, &"table.swing_shaft")
			await _service_obstruction(3, NexgenCycle.TABLE)
			for number: int in [2, 3]:
				await _check_resumed(number)
		if jobs[2] == "75":
			assert_not_null(floor_rig.views[1].stuck_object(NexgenCycle.SWEEP))
			assert_eq(control.machine(2).sensors.reading_for(NexgenCycle.G), "open")
			await _service_obstruction(2, NexgenCycle.SWEEP)
			await _check_resumed(2)


func _service_obstruction(number: int, component: StringName) -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	var target := ComponentRegistry.instance_id(component, number)
	var pair := 1 if number <= 2 else 3
	var odd := OperatorControls.STOP_RUN if pair == 1 else ComponentRegistry.instance_id(OperatorControls.STOP_RUN, pair)
	var even := ComponentRegistry.instance_id(OperatorControls.STOP_RUN, pair + 1)
	var main := OperatorControls.MAIN_POWER if pair == 1 else ComponentRegistry.instance_id(OperatorControls.MAIN_POWER, pair)
	assert_false(control.interact(target, &"clear_obstruction").allowed)
	for id: StringName in [odd, even, main]:
		assert_eq(hall.controls.operate(id), "")
	assert_eq(hall.controls.toggle_lockout(main), "")
	assert_true(control.interact(target, &"inspect").allowed)
	var result := control.interact(target, &"clear_obstruction")
	assert_true(result.validated, result.reason)
	if component == &"table.swing_shaft":
		# Clearing the pin releases the spring. The contact opens as the
		# actuator arm drops, not in the input event that removes the pin.
		var rig := floor_rig.views[number - 1]
		assert_true(await wait_until(func() -> bool: return not rig.ts1.is_made(), 2.0, "TS1 released"))
		assert_eq(control.machine(number).sensors.reading_for(Ts1JamSensor.SWITCH_ID), "open")
	assert_eq(hall.controls.toggle_lockout(main), "")
	for id: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]:
		assert_eq(hall.controls.operate(id if pair == 1 else ComponentRegistry.instance_id(id, pair)), "")
	for id: StringName in [odd, even]:
		assert_eq(hall.controls.operate(id), "")
	for n: int in [pair, pair + 1]:
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, n)), "")
	var sim := control.machine(number)
	assert_eq(sim.state(), &"running", "lane %d after %s service, displaying %s" % [number, component, sim.displayed_code()])
	assert_true(sim.probabilities.history[0]["resolved"])
	assert_null(floor_rig.views[number - 1].stuck_object(component))


func _check_resumed(number: int) -> void:
	var cycle := floor_rig.cycles[number - 1]
	assert_true(await wait_until(cycle.is_ready, 8.0, "guard raised after repair on lane %02d" % number))
	assert_false(cycle.guard_down)
	assert_false(cycle.view.jammed or cycle.view.table_held)
	assert_eq(cycle.deck.standing_mask(), 1023)
	assert_eq(control.deliveries.size(), 0)


func test_tong_and_oor_opportunities_need_the_respective_stroke() -> void:
	var jobs := {2: "P0", 3: "66", 4: "76"}
	_run(jobs, [2, 3, 4])
	assert_true(await wait_until(_all_stopped.bind(jobs), 11.0, "detection and respot"))
	for number: int in jobs:
		_check_stop(number, jobs[number])
	var failed := floor_rig.cycles[1]
	assert_eq(failed.last_kind, "out_of_range")
	assert_true(failed.guard_down)
	assert_false(failed.deck.has_gripped())
	assert_eq(failed.deck.standing_mask(), 1023)
	assert_eq(floor_rig.cycles[3].last_kind, "respot")
	assert_true(floor_rig.views[2].deck.has_gripped())
	assert_not_null(failed.view.stuck_object(NexgenCycle.SURFACE))
	await _service_obstruction(2, NexgenCycle.SURFACE)
	await _check_resumed(2)
	for number: int in [3, 4]:
		_check_stop(number, jobs[number])
	_run({2: "67", 3: "76", 4: "66"}, [2])
	assert_true(await wait_until(_all_stopped.bind({2: "67"}), 5.0))
	_check_stop(2, "67")
	for number: int in [3, 4]:
		assert_true(await wait_until(floor_rig.cycles[number - 1].is_ready, 8.0))
		assert_true(control.machine(number).probabilities.history.is_empty(), "SET did not use tongs")
		assert_eq(control.machine(number).displayed_code(), "")


func test_returning_pins_trigger_elevator_shark_and_missing_station() -> void:
	_run({2: "EJ", 3: "EL", 4: "01"})
	assert_true(await wait_until(_all_stopped.bind({2: "EJ", 3: "EL"}), 28.0, "shovel and guide watchdogs"))
	_check_stop(2, "EJ")
	_check_stop(3, "EL")
	assert_not_null(floor_rig.views[1].stuck_object(&"elevator.assembly"))
	assert_not_null(floor_rig.views[2].stuck_object(&"shark.pin_guide"))
	var rig := floor_rig.views[3]
	var sim := control.machine(4)
	assert_true(sim.monitors.is_armed("01"))
	assert_null(rig.deck.holder_pin(1))
	assert_not_null(rig.stuck_object(NexgenCycle.station(1)))
	var held: Pin = rig.deck._waiting_on_station.get(1)
	assert_not_null(held)
	if held != null:
		assert_eq(held.state, Pin.State.DISTRIBUTOR, "The failed transfer cannot supply another holder")
		for pin: Pin in rig.deck.pins:
			if pin.state == Pin.State.DISTRIBUTOR:
				assert_ne(pin.spot, 1, "The lodged pin occupies station 1")
	assert_eq(sim.displayed_code(), "")
	# The pin actually missed its holder. Step the remaining watchdog wait
	# through the game clock so other machines still get their EC pulses.
	# A pin that is just passing the shark would hold its switch through that jump.
	assert_true(await wait_until(func() -> bool: return control.sensor_reading(SharkDrive.SWITCH, 4) == "open", 3.0))
	control.clock_running = false
	control.flush_clock()
	var remaining := ControllerMonitors.LOAD_MS - sim.monitors.elapsed_ms("01")
	assert_gt(remaining, 1)
	control.advance_clock(float(remaining - 1) / 1000.0)
	assert_eq(sim.displayed_code(), "")
	control.advance_clock(0.001)
	_check_stop(4, "01")
	assert_eq(control.probability_history().size(), 3)
