extends GutTest
## Retry through the real SET and RESET controls. A successful key press
## can still leave the same physical fault on the machine.

var center: BowlingCenter
var lane: LaneController
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = center.lane.controller
	lane.clock_running = false
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 439), "")


func after_each() -> void:
	center = null
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _operate(number: int, key: StringName) -> String:
	return center.controls.operate(ComponentRegistry.mounted_id(key, number))


func _assert_stopped(number: int, code: String) -> void:
	assert_eq(lane.displayed_code(number), code)
	assert_eq(lane.machine_state(number), &"stopped_fault")
	assert_true(lane.is_case_open(number))
	assert_true(lane.machine_view(number).driver.paused)
	assert_false(CenterBuilding.find(get_tree()).pin_lights[number - 1].is_visible_in_tree())
	assert_true(lane.deliveries.is_empty())


func test_repeated_keys_resample_the_same_pin_under_the_sweep_on_lane_four() -> void:
	assert_true(lane.second_pair.inject_incident(1, "75"))
	await wait_physics_frames(3)
	var rig := lane.machine_view(4)
	var pin := rig.stuck_object(NexgenCycle.SWEEP)
	assert_not_null(pin)
	_assert_stopped(4, "75")
	watch_signals(center.controls)
	for key: StringName in [OperatorControls.SET_PINS, OperatorControls.RESET]:
		assert_eq(_operate(4, key), "")
		await wait_physics_frames(3)
		_assert_stopped(4, "75")
		assert_eq(lane.verification_status(4), &"failed")
		assert_same(rig.stuck_object(NexgenCycle.SWEEP), pin)
		assert_eq(lane.sensor_reading(NexgenCycle.G, 4), "open")
		assert_false(rig.driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
		assert_eq(lane.machine_state(3), &"running")
	assert_signal_emit_count(center.controls, "operated", 2)
	assert_signal_not_emitted(center.controls, "refused")
	assert_true(lane.interact(ComponentRegistry.mounted_id(NexgenCycle.SWEEP, 4), &"clear_obstruction").validated)
	assert_eq(_operate(4, OperatorControls.RESET), "")
	assert_eq(lane.machine_state(4), &"running")
	assert_eq(lane.verification_status(4), &"passed")


func test_set_and_reset_recheck_the_open_as_cable_without_a_repair_refusal() -> void:
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"))
	await wait_physics_frames(2)
	var plug := lane.machine_view(1).code_visuals.unplugged_plug()
	assert_not_null(plug)
	var panel := UiRoot.find(get_tree()).panel("nexgen_panel") as NexgenPanel
	panel.open()
	watch_signals(center.controls)
	for button: Button in [panel.set_button, panel.reset_button]:
		button.pressed.emit()
		await wait_process_frames(2)
		assert_eq(panel.refusal_label.text, "")
		assert_eq(panel.lcd_label.text, "BA")
		assert_same(lane.machine_view(1).code_visuals.unplugged_plug(), plug)
		assert_eq(lane.verification_status(), &"failed")
		_assert_stopped(1, "BA")
		_assert_stopped(2, "BA")
		assert_eq(lane.machine_state(3), &"running")
	assert_signal_not_emitted(center.controls, "refused")
	assert_signal_emit_count(center.controls, "operated", 2)


func test_expert_can_retry_a_still_blocked_return_after_the_overload_reset(power_cycle: Variant = use_parameters([false, true])) -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	assert_eq(lane.displayed_code(), "BA")
	var ball := lane.accelerator._pending.front() as BowlingBall
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	if power_cycle:
		assert_eq(center.controls.set_main_power(false), "")
		assert_eq(center.controls.set_main_power(true), "")
		assert_eq(center.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "")
		assert_eq(center.controls.operate(OperatorControls.SAFETY_RESTART), "")
	else:
		lane.advance_clock(5.0)
	assert_false(lane.pair.link.latched)
	center.controls.set_stop_run(true)
	center.controls.set_partner_stop_run(true)
	assert_eq(_operate(1, OperatorControls.SET_PINS), "")
	await wait_physics_frames(2)
	assert_same(lane.accelerator._pending.front(), ball)
	_assert_stopped(1, "BA")
	assert_eq(lane.verification_status(), &"failed")


func test_a_live_switch_c_reading_drives_the_retry_and_replays_on_lane_two() -> void:
	lane.machine_input(2, &"switch_changed", {"component_id": NexgenCycle.C, "closed": false})
	lane.machine_input(2, &"motion_completed", {"component_id": NexgenCycle.TABLE, "action": &"lower_to_detect"})
	assert_eq(lane.displayed_code(2), "72")
	assert_eq(_operate(2, OperatorControls.RESET), "")
	assert_eq(lane.displayed_code(2), "72")
	assert_eq(lane.machine_state(2), &"stopped_fault")
	assert_eq(lane.verification_status(2), &"failed")
	# A continuously closed C now misses the opposite cam edge. The key must
	# report the newly measured code even though no repair step was recorded.
	lane.machine_input(2, &"switch_changed", {"component_id": NexgenCycle.C, "closed": true})
	assert_eq(lane.displayed_code(2), "72")
	assert_eq(_operate(2, OperatorControls.SET_PINS), "")
	assert_eq(lane.displayed_code(2), "62")
	assert_eq(lane.machine_state(2), &"stopped_fault")
	assert_ne(lane.verification_status(2), &"passed")
	var inputs: Array = JSON.parse_string(JSON.stringify(lane.pair.input_log))
	var replayed := LanePair.replay(lane.data, lane.sim.rng_seed, lane.sim.mode, lane.sim.initial_state, inputs)
	assert_eq(JSON.stringify(replayed.lane(1).snapshot()), JSON.stringify(lane.machine(2).snapshot()))


func test_each_retry_times_the_still_missing_ninth_pin_for_another_forty_seconds() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 89, "09", true), "")
	var rig := lane.machine_view(1)
	var station := NexgenCycle.station(9)
	var pin := rig.stuck_object(station)
	assert_not_null(pin)
	lane.advance_clock(40.0)
	await wait_physics_frames(2)
	_assert_stopped(1, "09")
	for key: StringName in [OperatorControls.RESET, OperatorControls.SET_PINS]:
		assert_eq(_operate(1, key), "")
		assert_eq(lane.machine_state(), &"running")
		assert_eq(lane.displayed_code(), "")
		assert_ne(lane.verification_status(), &"passed")
		lane.advance_clock(39.999)
		assert_eq(lane.displayed_code(), "")
		assert_null(rig.deck.holder_pin(9))
		assert_eq(lane.sensor_reading(NexgenCycle.holder(9)), "open")
		lane.advance_clock(0.001)
		await wait_physics_frames(2)
		_assert_stopped(1, "09")
		assert_same(rig.stuck_object(station), pin)
		assert_eq(lane.machine_state(2), &"running")


func test_shark_and_elevator_jams_keep_their_pins_and_restart_independent_timers() -> void:
	assert_true(lane.pair.inject_variant(1, "EL", "pin_jam_at_shark_guides"))
	assert_true(lane.second_pair.inject_variant(1, "EJ", "pin_at_bottom"))
	lane.advance_clock(6.0)
	await wait_physics_frames(3)
	_assert_stopped(2, "EL")
	_assert_stopped(4, "EJ")
	var guide_pins := lane.machine_view(2).deck.shark_pins().duplicate()
	var elevator_pin := lane.machine_view(4).stuck_object(&"elevator.assembly")
	assert_eq(guide_pins.size(), 2)
	assert_not_null(elevator_pin)
	assert_eq(_operate(2, OperatorControls.SET_PINS), "")
	assert_eq(_operate(4, OperatorControls.RESET), "")
	lane.advance_clock(4.999)
	for number: int in [2, 4]:
		assert_eq(lane.machine_state(number), &"running")
		assert_eq(lane.displayed_code(number), "")
		assert_ne(lane.verification_status(number), &"passed")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(2), "EL")
	lane.advance_clock(0.999)
	assert_eq(lane.displayed_code(4), "")
	lane.advance_clock(0.001)
	await wait_physics_frames(3)
	_assert_stopped(2, "EL")
	_assert_stopped(4, "EJ")
	assert_eq(lane.machine_view(2).deck.shark_pins(), guide_pins)
	assert_same(lane.machine_view(4).stuck_object(&"elevator.assembly"), elevator_pin)


func test_retry_respects_both_stop_switches_and_pair_power() -> void:
	assert_true(lane.pair.inject_incident(1, "75"))
	for switch: StringName in [OperatorControls.STOP_RUN, OperatorControls.MECHANIC_STOP]:
		assert_eq(_operate(2, switch), "")
		assert_true(lane.is_isolated(2))
		assert_ne(_operate(2, OperatorControls.SET_PINS), "")
		_operate(2, OperatorControls.RESET)
		assert_true(lane.is_isolated(2))
		assert_true(lane.is_case_open(2))
		assert_ne(lane.machine_state(2), &"running")
		assert_eq(_operate(2, switch), "")
		assert_false(lane.is_isolated(2))
		assert_ne(lane.machine_state(2), &"running")
		assert_eq(_operate(2, OperatorControls.SET_PINS), "")
		assert_eq(lane.displayed_code(2), "75")
	assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "")
	assert_ne(_operate(2, OperatorControls.SET_PINS), "")
	_operate(2, OperatorControls.RESET)
	assert_eq(lane.machine_state(2), &"powered_off")
	assert_true(lane.is_case_open(2))
	assert_eq(lane.machine_state(3), &"running")
