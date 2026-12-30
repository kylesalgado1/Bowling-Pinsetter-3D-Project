extends GutTest
## Operators request a real stroke, with the same sweep, distributor,
## holders, sensor checks and refusal paths as the mounted machines.

const TEN_PIN := 1 << 9
const SEVEN_TEN := (1 << 6) | TEN_PIN
const FULL := PinsetterCycle.FULL_RACK
var hall: BowlingCenter
var floor_rig: BowlingLane
var lane: LaneController


func before_each() -> void:
	# In the space the earlier tests leave behind, the lane shows BA at the end of
	# test_delivery_waits_at_the_pin_even_when_reset_acknowledges_75. A BA after a throw is a known
	# issue (docs/reports/M01_INSPECTION_AND_BASELINE.md, issue 3). In a fresh space it does not occur.
	TestPhysicsWorld.renew(self)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	floor_rig = hall.lane
	lane = floor_rig.controller


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _ready_again(cycle: PinsetterCycle) -> bool:
	# The second stroke may have to wait for the distributor.
	return await wait_until(cycle.is_ready, 40.0, "waiting for the physical cycle")


func test_nexgen_reset_sets_ten_then_set_restores_the_scored_single_pin_leave() -> void:
	var save := lane.to_save()
	save.deliveries = [{"before": FULL, "after": TEN_PIN, "foul": false}]
	assert_true(lane.load_save(save))
	await wait_physics_frames(4)
	assert_eq(floor_rig.deck.standing_mask(), TEN_PIN)
	var panel := UiRoot.find(get_tree()).panel("nexgen_panel") as NexgenPanel
	panel.open()
	panel.reset_button.pressed.emit()
	assert_true(floor_rig.cycle.running)
	assert_true(floor_rig.view.driver.is_active(NexgenCycle.SWEEP, &"lower_guard"))
	assert_eq(floor_rig.deck.standing_mask(), TEN_PIN, "no instantly spawned rack")
	assert_ne(hall.controls.operate(OperatorControls.SET_PINS), "", "busy")
	assert_ne(hall.controls.operate(OperatorControls.RESET), "", "busy")
	assert_true(await _ready_again(floor_rig.cycle))
	assert_eq(floor_rig.deck.standing_mask(), FULL)
	assert_eq(lane.scoring.expected_standing_mask(), TEN_PIN)
	# The swept rack and the pins from the pit travel up again first. Twenty at once can pile up.
	assert_true(await wait_until(func() -> bool: return floor_rig.deck.next_pin(10) != null, 40.0))
	panel.set_button.pressed.emit()
	assert_true(floor_rig.cycle.running)
	assert_true(await _ready_again(floor_rig.cycle))
	assert_eq(floor_rig.deck.standing_mask(), TEN_PIN)
	assert_eq(floor_rig.deck.pins.size(), PinDeck.PIN_COUNT)
	assert_eq(lane.scoring.rolls(), PackedInt32Array([9]))
	assert_eq(lane.deliveries.size(), 1)
	assert_eq(lane.scoring.ball_in_frame(), 2)
	assert_eq(lane.scoring.current_frame(), 1)
	panel.close()


func test_four_unscored_racks_remember_different_leaves_across_full_resets() -> void:
	var patterns := [TEN_PIN, SEVEN_TEN, 1, (1 << 1) | (1 << 7)]
	for i: int in 4:
		floor_rig.cycles[i].deck.reset_all(patterns[i])
	await wait_physics_frames(4)
	for i: int in 4:
		var id := OperatorControls.RESET if i == 0 else ComponentRegistry.instance_id(OperatorControls.RESET, i + 1)
		assert_eq(hall.controls.operate(id), "")
		assert_true(floor_rig.cycles[i].running)
	for cycle: PinsetterCycle in floor_rig.cycles:
		assert_true(await _ready_again(cycle))
		assert_eq(cycle.deck.standing_mask(), FULL)
	for i: int in 4:
		var id := OperatorControls.SET_PINS if i == 0 else ComponentRegistry.instance_id(OperatorControls.SET_PINS, i + 1)
		assert_eq(hall.controls.operate(id), "")
	for i: int in 4:
		var cycle := floor_rig.cycles[i]
		assert_true(await _ready_again(cycle))
		assert_eq(cycle.deck.standing_mask(), patterns[i], "lane %02d" % (i + 1))
		assert_eq(cycle.deck.pins.size(), PinDeck.PIN_COUNT)
	assert_eq(lane.deliveries.size(), 0)
	lane.start_lane(555, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(3)
	assert_eq(hall.controls.operate(OperatorControls.PARTNER_RESET), "")
	assert_true(await _ready_again(floor_rig.cycles[1]))
	assert_true(await wait_until(floor_rig.cycles[1].deck.rack_ready, 60.0), "the next ten are on their way up")
	assert_eq(hall.controls.operate(ComponentRegistry.instance_id(OperatorControls.SET_PINS, 2)), "")
	assert_true(await _ready_again(floor_rig.cycles[1]))
	assert_eq(floor_rig.cycles[1].deck.standing_mask(), FULL, "new session forgets previous leave")


func _stop_on_el() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 182, "EL"), "")
	lane.clock_running = false
	lane.advance_clock(5.0)
	await wait_physics_frames(65)
	assert_eq(lane.displayed_code(), "EL")
	assert_true(floor_rig.cycle.guard_down)


## Take both pins out by hand, as a player has to. Clearing only the record
## leaves the real bodies in the guide, with one of them on the count rod.
func _clear_guide() -> void:
	assert_true(lane.interact(&"shark.pin_guide", &"inspect").allowed)
	TestPhysicsWorld.empty_guide(self, floor_rig.view, floor_rig.deck)
	assert_eq(lane.sensor_reading(&"shark.pin_count_switch"), "open")
	assert_eq(lane.verification_status(), &"pending")


func _assert_waiting(number: int = 1) -> void:
	var rig := floor_rig.views[number - 1]
	assert_ne(lane.machine_state(number), &"running")
	assert_false(rig.elevator.is_turning())
	await wait_physics_frames(6)
	assert_true(lane.can_request_restart(number))
	assert_false(rig.elevator.is_turning())
	assert_false(CenterBuilding.find(get_tree()).pin_lights[number - 1].is_visible_in_tree())


func test_cleared_guide_only_recloses_if_another_pin_stops_the_rod(load_state: Variant = use_parameters(["immediate", "settled", "blocked"])) -> void:
	if load_state == "immediate":
		lane.clock_running = false
		assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
		lane.advance_clock(5.0)
	else:
		await _stop_on_el()
	hall.controls.set_mechanic_stop_switch(false)
	var deck := floor_rig.deck
	var loaded_pose := deck.shark_pins()[-1].global_transform
	_clear_guide()
	if load_state == "blocked":
		# A different pin in the mechanic's hand can arrest the return stroke.
		var pin := deck.pins[0]
		pin.hold()
		pin.collision_layer = PhysicsLayers.HELD_PIN
		pin.place(loaded_pose)
	await wait_physics_frames(6)
	assert_gt(deck.count_rod.lift(), SharkDrive.Actuator.RELEASE_AT)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed" if load_state == "blocked" else "open")


func test_both_switches_must_be_on_then_a_key_starts_the_lane() -> void:
	hall.controls.set_mechanic_stop_switch(false)
	assert_false(floor_rig.view.elevator.is_turning())
	await wait_physics_frames(3)
	assert_false(CenterBuilding.find(get_tree()).pin_lights[0].is_visible_in_tree())
	hall.controls.set_mechanic_stop_switch(true)
	await _assert_waiting()
	assert_false(floor_rig.cycle.running)
	hall.controls.set_stop_run(false)
	hall.controls.set_mechanic_stop_switch(false)
	hall.controls.set_mechanic_stop_switch(true)
	assert_false(hall.controls.stop_run_at_run())
	assert_false(floor_rig.view.elevator.is_turning())
	assert_eq(lane.machine_state(), &"stopped_by_operator")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_false(floor_rig.view.elevator.is_turning())
	hall.controls.set_stop_run(true)
	await _assert_waiting()
	assert_ne(floor_rig.request_set(1), "", "background traffic cannot start a stopped machine")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_true(floor_rig.view.elevator.is_turning())
	assert_true(floor_rig.cycle.running)
	await wait_physics_frames(3)
	assert_true(CenterBuilding.find(get_tree()).pin_lights[0].is_visible_in_tree())


func test_repaired_el_stays_dark_after_rear_on_until_set_or_reset(reset: Variant = use_parameters([false, true])) -> void:
	await _stop_on_el()
	var panel := UiRoot.find(get_tree()).panel("nexgen_panel") as NexgenPanel
	panel.open()
	panel.mechanic_stop_button.pressed.emit()
	panel.reset_button.pressed.emit()
	assert_eq(lane.displayed_code(), "")
	_clear_guide()
	panel.mechanic_stop_button.pressed.emit()
	assert_true(hall.controls.stop_run_at_run() and hall.controls.mechanic_stop_switch_on())
	await _assert_waiting()
	assert_true(CenterBuilding.find(get_tree()).pin_lights[1].is_visible_in_tree())
	assert_eq(lane.verification_status(), &"pending")
	assert_true(floor_rig.cycle.guard_down)
	assert_false(floor_rig.cycle.running)
	assert_string_contains(panel.set_button.text, "Restart")
	assert_string_contains(panel.reset_button.text, "Restart")
	watch_signals(floor_rig.cycle)
	var button := panel.reset_button if reset else panel.set_button
	button.pressed.emit()
	assert_eq(panel.refusal_label.text, "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	assert_false(lane.is_case_open())
	assert_true(floor_rig.view.elevator.is_turning())
	await wait_physics_frames(3)
	assert_true(CenterBuilding.find(get_tree()).pin_lights[0].is_visible_in_tree())
	assert_string_contains(panel.set_button.text, "Last leave")
	assert_true(floor_rig.cycle.running)
	panel.close()
	if not floor_rig.cycle.running:
		return
	assert_ne(hall.controls.operate(OperatorControls.SET_PINS), "", "ignore a duplicate press")
	lane.clock_running = true
	assert_true(await _ready_again(floor_rig.cycle))
	assert_signal_emit_count(floor_rig.cycle, "cycle_finished", 1)
	assert_eq(floor_rig.deck.standing_mask(), FULL)
	assert_true(lane.deliveries.is_empty())
	assert_eq(lane.machine_state(2), &"running")


func test_front_run_waits_for_reset_and_replays_the_wait() -> void:
	await _stop_on_el()
	hall.controls.set_stop_run(false)
	_clear_guide()
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "STOP/RUN")
	hall.controls.set_stop_run(true)
	await _assert_waiting()
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	await _assert_waiting()
	assert_true(hall.controls.stop_run_at_run())
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_true(floor_rig.view.driver.is_active(NexgenCycle.SWEEP, &"recover_parked_guard"))
	assert_true(floor_rig.cycle.running)
	assert_false(floor_rig.view.driver.is_active(NexgenCycle.SWEEP, &"lower_guard"))
	if floor_rig.cycle.running:
		lane.clock_running = true
		assert_true(await _ready_again(floor_rig.cycle))
		assert_eq(floor_rig.deck.standing_mask(), FULL)


func test_set_retries_an_uncleared_el_only_after_rear_run() -> void:
	await _stop_on_el()
	hall.controls.set_mechanic_stop_switch(false)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "rear")
	hall.controls.set_mechanic_stop_switch(true)
	await _assert_waiting()
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.sensor_reading(&"shark.pin_count_switch"), "closed")
	assert_true(floor_rig.view.elevator.is_turning())
	lane.advance_clock(5.0)
	assert_eq(lane.displayed_code(), "EL")
	assert_false(floor_rig.view.elevator.is_turning())


func test_set_cannot_bypass_power_recovery_after_clearing_el() -> void:
	await _stop_on_el()
	hall.controls.set_mechanic_stop_switch(false)
	_clear_guide()
	assert_eq(hall.controls.set_main_power(false), "")
	hall.controls.set_mechanic_stop_switch(true)
	assert_eq(lane.verification_status(), &"pending")
	assert_false(floor_rig.view.elevator.is_turning())
	assert_eq(hall.controls.set_main_power(true), "")
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "PHOTO RESTART")
	assert_eq(hall.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "")
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "Restart")
	assert_eq(hall.controls.operate(OperatorControls.SAFETY_RESTART), "")
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "PF")
	assert_eq(lane.displayed_code(), "PF")
	assert_false(floor_rig.cycle.running)
	hall.controls.set_stop_run(false)
	hall.controls.set_stop_run(true)
	await _assert_waiting()
	assert_eq(lane.verification_status(), &"pending")
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_true(floor_rig.cycle.running)


func test_restart_key_resumes_the_interrupted_cycle_once() -> void:
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 42), "")
	lane.clock_running = false
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(75)
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	lane.advance_clock(5.0)
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_true(floor_rig.cycle.running)
	var generation := floor_rig.cycle._generation
	hall.controls.set_mechanic_stop_switch(false)
	_clear_guide()
	hall.controls.set_mechanic_stop_switch(true)
	await _assert_waiting()
	assert_true(floor_rig.view.driver.paused)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_true(floor_rig.view.elevator.is_turning())
	assert_eq(floor_rig.cycle._generation, generation)
	lane.clock_running = true
	assert_true(await _ready_again(floor_rig.cycle))
	assert_eq(lane.deliveries.size(), 0)


func test_second_pair_waits_for_its_own_key_after_save_and_reload() -> void:
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 42), "")
	lane.clock_running = false
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["04"]["EL"] = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 182)
	lane.opportunity(4, &"shark")
	lane.advance_clock(5.0)
	assert_eq(lane.displayed_code(4), "EL")
	await wait_physics_frames(65)
	var rear := ComponentRegistry.mounted_id(OperatorControls.MECHANIC_STOP, 4)
	var key := ComponentRegistry.mounted_id(OperatorControls.SET_PINS, 4)
	var guide := ComponentRegistry.mounted_id(&"shark.pin_guide", 4)
	assert_eq(hall.controls.operate(rear), "")
	assert_true(lane.interact(guide, &"inspect").allowed)
	assert_true(lane.interact(guide, &"clear_obstruction").validated)
	assert_eq(hall.controls.operate(rear), "")
	await _assert_waiting(4)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	await _assert_waiting(4)
	assert_eq(lane.verification_status(4), &"pending")
	assert_false(floor_rig.cycles[3].running)
	assert_eq(hall.controls.operate(key), "")
	assert_eq(lane.machine_state(4), &"running")
	assert_eq(lane.verification_status(4), &"passed")
	assert_true(floor_rig.cycles[3].running)
	for i: int in 3:
		assert_false(floor_rig.cycles[i].running)
		assert_eq(lane.machine_state(i + 1), &"running")


func test_set_still_recovers_an_older_save_waiting_with_both_switches_on() -> void:
	await _stop_on_el()
	hall.controls.set_mechanic_stop_switch(false)
	_clear_guide()
	# Earlier saves only recorded the rear switch release, with no RUN request.
	lane.pair.handle_event(0, &"mechanic_stop_switch_changed", {"on": true})
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	await wait_physics_frames(3)
	assert_eq(lane.verification_status(), &"pending")
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")


func test_stopped_and_in_flight_controls_never_begin_a_rack() -> void:
	hall.controls.set_stop_run(false)
	assert_ne(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_false(floor_rig.cycle.running)
	hall.controls.set_stop_run(true)
	assert_false(floor_rig.bowler.throw_ball(0.7))
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_true(await _ready_again(floor_rig.cycle))
	assert_true(floor_rig.bowler.throw_ball(0.7))
	assert_ne(hall.controls.operate(OperatorControls.RESET), "")
	assert_ne(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_false(floor_rig.cycle.running)


## On a real delivery the guard can hit the pin before the ball settles.
## Neither its shortened stroke nor a display acknowledgement permits
## the horizontal sweep or table to start.
func test_delivery_waits_at_the_pin_even_when_reset_acknowledges_75() -> void:
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 7521), "")
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["01"]["75"] = {"percent": 100.0, "enabled": true}
	lane.configure_probabilities(profile, 751)
	var rig := floor_rig.view
	var driver := rig.driver
	var board := rig._rig_node(&"sweep.board")
	floor_rig.bowler.set_aim(0.0)
	floor_rig.bowler.set_spin(0.0)
	assert_true(floor_rig.bowler.throw_ball(0.9))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "75", 9.0))
	var held := board.global_transform
	var obstruction := rig.stuck_object(NexgenCycle.SWEEP)
	assert_not_null(obstruction)
	# A ray with the ball's pin mask must find the solid pin itself
	# without relying on the larger grab target or the sweep's hull.
	var belly := obstruction.global_transform * Vector3(0.075, 0.0, 0.0)
	var ray := PhysicsRayQueryParameters3D.create(belly + Vector3.BACK * 0.3, belly, PhysicsLayers.PINS)
	await wait_physics_frames(2)
	var hit := obstruction.get_world_3d().direct_space_state.intersect_ray(ray)
	assert_false(hit.is_empty())
	if not hit.is_empty():
		assert_true(obstruction.is_ancestor_of(hit.collider))
	assert_true(rig.guard_held)
	assert_true(await wait_until(func() -> bool: return lane.deliveries.size() == 1, 18.0))
	assert_true(floor_rig.cycle.running)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	assert_eq(lane.displayed_code(), "75")
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.displayed_code(), "75")
	await wait_physics_frames(12)
	assert_true(board.global_transform.is_equal_approx(held))
	assert_same(rig.stuck_object(NexgenCycle.SWEEP), obstruction)
	assert_true(lane.is_case_open())
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
	assert_false(driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
	assert_false(driver.is_active(NexgenCycle.TABLE, &"lower_to_detect"))
	assert_false(driver.is_active(NexgenCycle.TABLE, &"lower_to_set"))
	hall.controls.set_stop_run(false)
	hall.controls.set_partner_stop_run(false)
	assert_eq(hall.controls.operate(OperatorControls.MAIN_POWER), "")
	assert_eq(hall.controls.toggle_lockout(), "")
	assert_true(lane.interact(NexgenCycle.SWEEP, &"inspect").allowed)
	assert_true(lane.interact(NexgenCycle.SWEEP, &"clear_obstruction").validated)
	await wait_physics_frames(10)
	assert_false(board.global_transform.is_equal_approx(held), "the blade drops without motor power")
	await wait_physics_frames(40)
	var down := board.global_transform
	assert_eq(lane.sensor_reading(NexgenCycle.G), "closed")
	assert_true(driver.paused)
	assert_false(driver.shaft.running)
	assert_true(driver.is_active(NexgenCycle.SWEEP, &"lower_guard"))
	assert_eq(hall.controls.toggle_lockout(), "")
	for key: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]:
		assert_eq(hall.controls.operate(key), "")
	hall.controls.set_stop_run(true)
	hall.controls.set_partner_stop_run(true)
	await _assert_waiting()
	assert_true(board.global_transform.is_equal_approx(down))
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	await wait_physics_frames(5)
	assert_false(driver.is_active(NexgenCycle.SWEEP, &"lower_guard"), "restart uses the completed drop")
	assert_true(await wait_until(func() -> bool: return lane.sensor_reading(NexgenCycle.G) == "closed", 1.0))
	assert_false(rig.guard_held)
	assert_true(await _ready_again(floor_rig.cycle))
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.deliveries.size(), 1)
	assert_eq(floor_rig.deck.standing_mask(), lane.scoring.expected_standing_mask())
