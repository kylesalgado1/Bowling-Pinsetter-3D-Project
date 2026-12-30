extends GutTest
## The GS-X lane pair and the Safety Power Controller in the real main scene (docs/adr/0005,
## docs/adr/0006). Where a test is about input, the input is the world's: a ray picks the control's
## own collision shape (the partner's controls carry instance ids, "nexgen.stop_run_switch@2"), the
## InteractionSystem selects it and operate_control sends the event through OperatorControls.
## Time is the game clock (LaneController.advance_clock), the same path physics frames take.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const SEED: int = 7
const OPERATE: StringName = &"operate_control"

var center: BowlingCenter = null
var lane: LaneController = null
var controls: OperatorControls = null
var interaction: InteractionSystem = null
var view: LanePairView = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = LaneController.find(get_tree())
	controls = OperatorControls.find(get_tree())
	interaction = center.services["interaction"] as InteractionSystem
	view = LanePairView.find(get_tree())
	lane.start_lane(SEED, Config.MODE_FREE_BOWLING)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(1)


func after_each() -> void:
	center = null
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


# --- Helpers ------------------------------------------------------------------------------------

## The core times (pair clock, ms) of the elevator_pulsed inputs of a lane in the pair's input log,
## from `from_ms` on: the clock records before each input give its time.
func _pulse_times(lane_index: int, from_ms: int = 0) -> Array:
	var result: Array = []
	var now: int = 0
	for item: Variant in lane.pair.input_log:
		var record: Dictionary = item
		if bool(record.get("clock", false)):
			now += int(record["ms"])
			continue
		if int(record["lane"]) == lane_index and str((record["entry"] as Dictionary).get("event", "")) == "elevator_pulsed" and now >= from_ms:
			result.append(now)
	return result

## A ray pick that lands on the control's own collision shape: tried from in front, behind, the
## sides and above its bounds. {} when nothing of the control is hit.
func _pick(component_id: StringName) -> Dictionary:
	var box: AABB = ComponentRegistry.world_aabb(component_id)
	if box.size == Vector3.ZERO:
		return {}
	var target: Vector3 = box.get_center()
	for offset: Vector3 in [Vector3(0, 0, 0.6), Vector3(0, 0, -0.6), Vector3(0.6, 0, 0), Vector3(-0.6, 0, 0), Vector3(0, 0.6, 0)]:
		var origin: Vector3 = target + offset
		var hit: Dictionary = interaction.pick(origin, target - origin, 1.5)
		if hit.get("component_id", &"") == component_id:
			return hit
	return {}


## Operates a world control the way the player does: pick, select, operate_control.
func _operate(component_id: StringName) -> InteractionResult:
	var hit: Dictionary = _pick(component_id)
	assert_false(hit.is_empty(), "the ray reaches %s's own geometry" % component_id)
	# A second click on the selected part selects its assembly (InteractionSystem.activate), so
	# each operation starts from no selection, like a player who looked away.
	interaction.select(&"")
	interaction.activate(hit)
	assert_eq(interaction.selected_id, component_id, "selected by the pick")
	return interaction.perform(OPERATE)


func _both(code: String) -> void:
	for i: int in 2:
		assert_eq(lane.lane_view(i)["displayed_code"], code, "lane %d displays '%s'" % [i + 1, code])


func _start_pair(expect_running: bool) -> void:
	for number: int in [1, 2]:
		assert_ne(lane.machine_state(number), &"running", "RUN waits for a key on lane %d" % number)
		var key := ComponentRegistry.mounted_id(OperatorControls.SET_PINS, number)
		assert_eq(controls.operate(key), "", "lane %d accepts SET for a fresh check" % number)
		assert_eq(lane.machine_state(number) == &"running", expect_running)
		if not expect_running:
			assert_eq(lane.displayed_code(number), "BA")
			assert_true(lane.pair.link.latched)


## Restores power after the main switch was off: photosensor restart (green LED), then the blue
## restart button (yellow LED) (bb_om_47_902005_gbr p.17).
func _restart_controller() -> void:
	assert_true(lane.safety_controller_state()["restart_photosensors_led"], "green Restart Photosensors LED")
	assert_true(_operate(OperatorControls.PHOTOSENSOR_RESTART).allowed)
	assert_true(lane.safety_controller_state()["ready_for_restart_led"], "yellow Ready For Restart LED")
	assert_true(_operate(OperatorControls.SAFETY_RESTART).allowed)
	assert_true(lane.safety_controller_state()["power_on_led"], "red Power On LED")


# --- The pair ------------------------------------------------------------------------------------

func test_the_partner_lane_controls_are_world_controls() -> void:
	for id: StringName in [OperatorControls.PARTNER_STOP_RUN, OperatorControls.PARTNER_RESET]:
		assert_true(ComponentRegistry.has_component(id), "%s is registered" % id)
		assert_eq(lane.route(id), {"lane": LaneController.PARTNER, "component_id": ComponentRegistry.base_id(id)})
	assert_eq(lane.route(&"nexgen.stop_run_switch"), {"lane": LaneController.PLAYABLE, "component_id": &"nexgen.stop_run_switch"})
	assert_true(lane.lane_view(LaneController.PARTNER)["machine_state"] == &"running")
	var result: InteractionResult = _operate(OperatorControls.PARTNER_STOP_RUN)
	assert_true(result.allowed, result.reason)
	assert_true(bool(lane.lane_view(LaneController.PARTNER)["stop_run_at_stop"]), "lane 2's switch at STOP")
	assert_false(bool(lane.safety_flags().get("stop_run_at_stop", true)), "lane 1 untouched")
	assert_eq(lane.machine_state(), &"running", "lane 1 runs on")
	# Lane 2's last input is in the pair's log, so a save replays it.
	var last: Dictionary = lane.pair.input_log[lane.pair.input_log.size() - 1]
	assert_eq(int(last.get("lane", -1)), LaneController.PARTNER)


func test_ba_stops_both_lanes_and_clears_only_after_both_off_for_5_s() -> void:
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"), lane.sim.last_event_error)
	await wait_physics_frames(2)
	_both("BA")
	for i: int in 2:
		assert_true(String(lane.lane_view(i)["machine_state"]).begins_with("stopped"), "lane %d stopped" % (i + 1))
		assert_eq(view.display_text(i), "BA", "lane %d's LCD shows BA" % (i + 1))
		assert_true(bool(lane.lane_view(i)["trouble_light"]), "lane %d's trouble light" % (i + 1))
	# Accelerator parts go to the lane that owns the accelerator's state.
	var owner: int = lane.accelerator_owner()
	assert_eq(int(lane.route(&"ball_accelerator.as_cable")["lane"]), owner)
	# Repair: lane 1 at STOP, reconnect the AS cable.
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(lane.interact(&"ball_accelerator.as_cable", &"inspect").allowed)
	assert_eq(lane.confirmed_root_cause(), {"code": "BA", "cause_id": "as_cable"}, "diagnosed")
	var fixed: InteractionResult = lane.interact(&"ball_accelerator.as_cable", &"connect")
	assert_true(fixed.allowed, fixed.reason)
	# Too early: both at STOP for 2 s, then both on. The latch holds and both stop again.
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	lane.advance_clock(2.0)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	_start_pair(false)
	_both("BA")
	# The clear: both off, wait 5 s, both on.
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	lane.advance_clock(5.1)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	_start_pair(true)
	_both("")
	for i: int in 2:
		assert_eq(lane.lane_view(i)["machine_state"], &"running", "lane %d runs" % (i + 1))
	assert_eq(lane.verification_status(), &"passed")


## The BA clear needs BOTH lanes of the pair off for 5 s (AcceleratorLink, Kyle field_experience),
## and the partner's switch is the world's PARTNER_STOP_RUN: lane 1 off for 6 s while lane 2 is off
## only for the last 2 s is too early, and BA stays.
func test_ba_needs_the_partner_lane_off_for_the_whole_5_s() -> void:
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"), lane.sim.last_event_error)
	await wait_physics_frames(2)
	_both("BA")
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(lane.interact(&"ball_accelerator.as_cable", &"inspect").allowed)
	assert_true(lane.interact(&"ball_accelerator.as_cable", &"connect").allowed)
	# Lane 1 at STOP 6 s; lane 2 to STOP only for the last 2 s.
	lane.advance_clock(4.0)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	assert_true(bool(lane.lane_view(LaneController.PARTNER)["stop_run_at_stop"]), "lane 2 at STOP")
	lane.advance_clock(2.0)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	_start_pair(false)
	_both("BA")
	assert_ne(lane.verification_status(), &"passed", "lane 2 was off for 2 s only")
	# Both off for 5.1 s, both on: the clear.
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	lane.advance_clock(5.1)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	_start_pair(true)
	_both("")
	assert_eq(lane.verification_status(), &"passed")


func test_practice_ba_reset_checks_the_return_even_after_a_fast_stop_run_toggle() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 64), "")
	lane.clock_running = false
	lane.block_return(2, "pin")
	lane.advance_clock(5.0)
	assert_eq(lane.displayed_code(2), "")
	assert_true(center.lane.ball_return.feed_spare(2))
	assert_true(await wait_until(func() -> bool: return lane.pair.link.blocked(), 6.0))
	lane.advance_clock(4.0)
	assert_eq(lane.displayed_code(2), "BA")
	assert_false(lane.interact(&"ball_accelerator.assembly", &"clear_obstruction").allowed)
	var delivery := lane.accelerator.waiting_ball()
	lane.accelerator.pull_ball(delivery)
	delivery.launch(Vector3(1.8, -0.20, -19.76), Vector3.ZERO, Vector3.ZERO)
	lane.accelerator.placed(delivery)
	assert_true(lane.interact(&"ball_accelerator.assembly", &"clear_obstruction").validated)
	assert_eq(controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_ne(lane.machine_state(2), &"running")
	assert_eq(controls.operate(OperatorControls.PARTNER_RESET), "")
	assert_eq(lane.machine_state(2), &"running")
	assert_eq(lane.verification_status(2), &"passed")
	lane.advance_clock(8.0)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	assert_false(lane.pair.link.blocked())
	assert_false(lane.is_case_open(2))


func test_practice_ba_set_starts_a_fresh_stall_check_on_the_same_ball() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 43, "BA", true, 1), "")
	lane.clock_running = false
	lane.advance_clock(4.0)
	assert_eq(lane.displayed_code(1), "BA")
	var ball := lane.accelerator._pending.front() as BowlingBall
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(1), &"running")
	assert_ne(lane.verification_status(), &"passed")
	assert_true(lane.pair.link.blocked())
	lane.advance_clock(3.999)
	assert_eq(lane.displayed_code(1), "")
	lane.advance_clock(0.001)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["BA", ""]))
	assert_eq(lane.machine_state(1), &"stopped_fault")
	assert_eq(lane.accelerator._pending, [ball])


func test_practice_ba_power_cycle_times_the_current_ball_without_replacing_it() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 44, "BA", true, 2), "")
	lane.clock_running = false
	lane.advance_clock(4.0)
	var ball := lane.accelerator._pending.front() as BowlingBall
	assert_eq(controls.operate(OperatorControls.MAIN_POWER), "")
	assert_eq(lane.machine_state(2), &"powered_off")
	assert_eq(controls.operate(OperatorControls.MAIN_POWER), "")
	_restart_controller()
	_both("PF")
	assert_eq(controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(controls.operate(OperatorControls.PARTNER_RESET), "")
	assert_eq(lane.machine_state(2), &"running")
	lane.advance_clock(1.0)
	assert_eq(lane.displayed_code(2), "")
	assert_eq(lane.accelerator._pending, [ball])
	ball.global_position += Vector3(-0.5, 0, -1)
	await wait_physics_frames(4)
	assert_false(lane.pair.link.blocked())
	lane.advance_clock(4.0)
	assert_eq(lane.machine_state(2), &"running")
	assert_eq(lane.verification_status(2), &"passed")
	assert_eq(lane.displayed_code(1), "PF", "the other lane still needs its own power acknowledgement")


func test_a_controller_reset_never_clears_ba() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"expert", SEED), "")
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"), lane.sim.last_event_error)
	await wait_physics_frames(1)
	_both("BA")
	assert_true(_operate(OperatorControls.RESET).allowed)
	assert_true(_operate(OperatorControls.PARTNER_RESET).allowed)
	_both("BA")
	assert_true(lane.pair.link.latched)
	lane.advance_clock(6.0)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.displayed_code(), "BA", "the ball is still in the accelerator")
	assert_true(lane.pair.link.latched)
	assert_true(lane.pair.link.blocked())
	for number: int in [1, 2]:
		assert_ne(lane.machine_state(number), &"running")
		assert_ne(lane.verification_status(number), &"passed")


# --- Safety Power Controller -----------------------------------------------------------------------

func test_power_loss_blanks_both_displays_and_restores_to_pf() -> void:
	var off: InteractionResult = _operate(OperatorControls.MAIN_POWER)
	assert_true(off.allowed, off.reason)
	await wait_physics_frames(1)
	assert_false(lane.nexgen_powered())
	_both("")
	for i: int in 2:
		assert_eq(view.display_text(i), "", "lane %d's LCD is dark" % (i + 1))
		assert_false(bool(lane.lane_view(i)["nexgen_powered"]))
	assert_false(view.led_lit("power_on"))
	assert_almost_eq(float(view.control_pose(OperatorControls.MAIN_POWER).get("turn_rad", 0.0)), LanePairView.SWITCH_OFF_TURN_RAD, 0.01, "the switch is turned to off")
	# Restart before power is back is refused by the controller (p.17).
	var early: InteractionResult = _operate(OperatorControls.SAFETY_RESTART)
	assert_false(early.allowed)
	assert_string_contains(early.reason, "main power switch is off")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	_restart_controller()
	await wait_physics_frames(1)
	_both("PF")
	assert_eq(lane.machine_state(), &"power_failure")
	assert_eq(view.display_text(0), "PF")
	# Each side needs its own PF acknowledgement and start key.
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_false(lane.elevator_turning())
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.lane_view(LaneController.PARTNER)["displayed_code"], "PF", "lane 2 needs its own switch")
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	assert_false(lane.elevator_turning(LaneController.PARTNER))
	assert_eq(controls.operate(OperatorControls.PARTNER_RESET), "")
	_both("")


func test_the_lockout_needs_the_switch_off_and_blocks_power_on() -> void:
	assert_ne(controls.toggle_lockout(), "", "the switch is on: no lockout")
	assert_false(bool(lane.safety_controller_state()["locked_out"]))
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	assert_eq(controls.toggle_lockout(), "")
	assert_true(bool(lane.safety_controller_state()["locked_out"]))
	assert_true(bool(lane.safety_flags()["main_power_locked_out"]))
	await wait_physics_frames(1)
	assert_true(view.lockout_tag != null and view.lockout_tag.visible, "the lockout device hangs on the switch")
	var on: InteractionResult = _operate(OperatorControls.MAIN_POWER)
	assert_false(on.allowed)
	assert_string_contains(on.reason, "locked off")
	assert_eq(controls.toggle_lockout(), "")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)


func test_the_emergency_stop_drops_power_and_needs_a_twist_and_a_restart() -> void:
	assert_true(_operate(OperatorControls.EMERGENCY_STOP).allowed)
	assert_false(lane.nexgen_powered())
	await wait_physics_frames(1)
	assert_almost_eq(float(view.control_pose(OperatorControls.EMERGENCY_STOP).get("depth_m", 0.0)), LanePairView.PUSH_DEPTH_M, 0.001, "pushed in")
	var refused: InteractionResult = _operate(OperatorControls.SAFETY_RESTART)
	assert_false(refused.allowed)
	assert_string_contains(refused.reason, "emergency stop")
	assert_true(_operate(OperatorControls.EMERGENCY_STOP).allowed)
	assert_true(_operate(OperatorControls.SAFETY_RESTART).allowed)
	assert_true(lane.nexgen_powered())
	_both("PF")


func test_the_player_breaking_the_beam_drops_power() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var beam: SafetyBeamSensor = SafetyBeamSensor.find(get_tree())
	assert_true(beam.has_beam(), "the photo sensor's lenses were found")
	var player: PlayerController = get_tree().get_first_node_in_group(PlayerController.GROUP) as PlayerController
	var home: Vector3 = player.global_position
	var middle: Vector3 = (beam.sender + beam.receiver) * 0.5
	player.global_position = Vector3(middle.x, middle.y - 1.0, middle.z)
	await wait_physics_frames(3)
	if not beam.interrupted:
		player.global_position = middle - Vector3(0, 0.9, 0)
		await wait_physics_frames(3)
	assert_true(beam.interrupted, "the player's body interrupts the beam")
	assert_eq(lane.sensor_reading(SafetyBeamSensor.PHOTOSENSOR), "closed")
	assert_false(lane.nexgen_powered(), "the contactors drop out (p.16 item 11)")
	var refused: InteractionResult = _operate(OperatorControls.PHOTOSENSOR_RESTART)
	assert_false(refused.allowed, "still interrupted")
	player.global_position = home
	await wait_physics_frames(3)
	assert_false(beam.interrupted)
	_restart_controller()
	_both("PF")


## A save taken with the beam broken, loaded with nobody in it: the replayed core holds the saved
## "interrupted" reading, the scene's sensor starts from it (not from "clear") and reports the beam
## clear, so the controller's photosensor restart works without walking back into the beam.
func test_a_save_with_the_beam_broken_loads_and_the_beam_clears() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var beam: SafetyBeamSensor = SafetyBeamSensor.find(get_tree())
	var player: PlayerController = get_tree().get_first_node_in_group(PlayerController.GROUP) as PlayerController
	var home: Vector3 = player.global_position
	var middle: Vector3 = (beam.sender + beam.receiver) * 0.5
	player.global_position = Vector3(middle.x, middle.y - 1.0, middle.z)
	await wait_physics_frames(3)
	if not beam.interrupted:
		player.global_position = middle - Vector3(0, 0.9, 0)
		await wait_physics_frames(3)
	assert_true(beam.interrupted, "the player's body interrupts the beam")
	assert_eq(lane.sensor_reading(SafetyBeamSensor.PHOTOSENSOR), "closed")
	lane.clock_running = false
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	# The player crawls out; then the load (the player stays out of the beam).
	player.global_position = home
	player.velocity = Vector3.ZERO
	await wait_physics_frames(3)
	lane.start_lane(SEED + 50, Config.MODE_FREE_BOWLING)
	assert_true(lane.load_save(save))
	assert_eq(lane.reported_switch(SafetyBeamSensor.PHOTOSENSOR), "closed", "the replayed core holds the saved reading")
	assert_false(beam.beam_blocked(), "nobody in the beam at the load")
	assert_true(beam.interrupted, "the sensor starts from the core's reading")
	await wait_physics_frames(3)
	assert_false(beam.interrupted, "nobody in the beam")
	assert_eq(lane.sensor_reading(SafetyBeamSensor.PHOTOSENSOR), "open", "reported clear to the core")
	assert_true(lane.safety_controller_state()["restart_photosensors_led"], "green Restart Photosensors LED")
	assert_true(_operate(OperatorControls.PHOTOSENSOR_RESTART).allowed, lane.safety_controller_refusal())


func test_losing_main_power_is_optional_for_ej_and_still_needs_pf_recovery() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var chain: ElevatorDrive = center.lane.view.elevator
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"), lane.sim.last_event_error)
	lane.advance_clock(6.5)
	assert_eq(lane.displayed_code(), "EJ", "no EC pulse for 6 s while the distributor runs")
	assert_eq(lane.lane_view(LaneController.PARTNER)["displayed_code"], "", "the partner's elevator turns")
	var refused: InteractionResult = lane.interact(&"elevator.rear_guard", &"remove")
	assert_false(refused.allowed, "the fault itself does not set STOP")
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(lane.interact(&"elevator.rear_guard", &"remove").validated)
	assert_eq(lane.partner_machine_state(),&"running")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	assert_eq(controls.toggle_lockout(), "")
	assert_true(lane.interact(&"elevator.assembly", &"inspect").allowed)
	assert_eq(lane.confirmed_root_cause(), {"code": "EJ", "cause_id": "pin_caught"}, "diagnosed")
	for step: Array in [[&"elevator.assembly", &"clear_obstruction"], [&"elevator.rear_guard", &"reinstall"]]:
		var result: InteractionResult = lane.interact(step[0], step[1])
		assert_true(result.allowed, "%s %s: %s" % [step[0], step[1], result.reason])
	assert_eq(controls.toggle_lockout(), "")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	_restart_controller()
	_both("PF")
	# The switch was already at STOP when power returned.
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_false(chain.is_turning())
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	var pulses: int = chain.pulses_sent
	lane.advance_clock(10.0)
	assert_eq(lane.displayed_code(), "", "the elevator turns again")
	assert_gte(chain.pulses_sent - pulses, 3, "its shovels pulse EC again")
	assert_eq(lane.verification_status(), &"passed")


# --- The clock --------------------------------------------------------------------------------------

## One source of EC pulses per mounted lane. Both chains reach the pair as elevator_pulsed inputs about every 2.5 s of core time, on real
## physics frames and on advance_clock alike, and EJ never fires.
func test_normal_running_sends_ec_pulses_so_no_ej() -> void:
	var chain: ElevatorDrive = center.lane.view.elevator
	assert_eq(lane.ec_chain(LaneController.PLAYABLE), chain, "lane 1's chain is its EC source")
	assert_false(lane.ec_model_enabled[LaneController.PLAYABLE], "so the model stands down for lane 1")
	for number: int in range(2, 5):
		assert_same(lane.ec_chain(number - 1), lane.machine_view(number).elevator)
		assert_false(lane.ec_model_enabled[number - 1], "mounted rows have no synthetic timer")
	var partner_before := lane.ec_chain(1).pulses_sent
	var chain_before: int = chain.pulses_sent
	var start_ms: int = lane.clock_ms()
	await wait_seconds(15.0)
	lane.advance_clock(15.0)
	_both("")
	assert_eq(lane.ec_pulses_sent[LaneController.PLAYABLE], 0, "the model sent lane 1 nothing")
	var times: Array = [_pulse_times(LaneController.PLAYABLE, start_ms), _pulse_times(LaneController.PARTNER, start_ms)]
	assert_eq((times[0] as Array).size(), chain.pulses_sent - chain_before, "every pulse of lane 1's chain reached the pair")
	assert_eq(lane.ec_pulses_sent[LaneController.PARTNER], 0, "no duplicate timer pulses")
	assert_eq((times[1] as Array).size(), lane.ec_chain(1).pulses_sent - partner_before, "each real lane 2 edge reached the pair")
	for i: int in 2:
		var lane_times: Array = times[i]
		assert_true(lane.elevator_turning(i), "lane %d's elevator turns" % (i + 1))
		assert_gte(lane_times.size(), 11, "lane %d: a pulse about every 2.5 s (bb_osm_47_902735_000 p.1-10)" % (i + 1))
		for k: int in range(1, lane_times.size()):
			var gap: int = int(lane_times[k]) - int(lane_times[k - 1])
			assert_between(gap, 2400, 2600, "lane %d: pulse %d came %d ms after the last" % [i + 1, k, gap])


func test_the_clock_replays_from_a_save() -> void:
	lane.advance_clock(3.3)
	assert_true(_operate(OperatorControls.PARTNER_STOP_RUN).allowed)
	lane.advance_clock(1.25)
	assert_true(lane.inject_variant("EJ", "flipped_shovel"), lane.sim.last_event_error)
	lane.advance_clock(7.0)
	assert_eq(lane.displayed_code(), "EJ")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	var clocks: int = 0
	for record: Variant in save["input_log"]:
		if bool((record as Dictionary).get("clock", false)):
			clocks += 1
	assert_gt(clocks, 0, "the clock is in the log")
	var before: Array[String] = []
	for i: int in 2:
		before.append(JSON.stringify(lane.pair.lanes[i].snapshot()))
	var clock_before: int = lane.clock_ms()
	lane.clock_running = false
	lane.start_lane(SEED + 50, Config.MODE_FREE_BOWLING)
	assert_true(lane.load_save(save))
	assert_eq(lane.clock_ms(), clock_before)
	for i: int in 2:
		assert_eq(JSON.stringify(lane.pair.lanes[i].snapshot()), before[i], "lane %d replays" % (i + 1))
	assert_eq(lane.ec_phase_ms(0), int(save["ec_phase_ms"][0]))
	assert_eq(lane.ec_phase_ms(1), int(save["ec_phase_ms"][1]), "lane 2's model phase is restored")


## A v2 save with lane 1's chain pulses (real physics frames): the pulses are inputs in the log, so
## a load rebuilds both lanes exactly; the chain goes back to its saved EC phase and the lane runs
## on with its next pulse on the chain's own schedule, never an EJ.
func test_a_save_with_chain_pulses_replays_and_runs_on() -> void:
	var chain: ElevatorDrive = center.lane.view.elevator
	await wait_seconds(7.3)
	assert_gte(_pulse_times(LaneController.PLAYABLE).size(), 2, "lane 1's chain pulsed into the log")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	var before: Array[String] = []
	for i: int in 2:
		before.append(JSON.stringify(lane.pair.lanes[i].snapshot()))
	var clock_before: int = lane.clock_ms()
	var phase: int = chain.ec_phase_ms()
	assert_eq(int(save["ec_phase_ms"][0]), phase, "the save holds the chain's EC phase")
	var last_pulse: int = int(_pulse_times(LaneController.PLAYABLE).back())
	var partner_last: int = int(_pulse_times(LaneController.PARTNER).back())
	assert_eq(int(save["ec_phase_ms"][1]), lane.ec_phase_ms(1), "the save holds lane 2's model phase")
	lane.start_lane(SEED + 50, Config.MODE_FREE_BOWLING)
	assert_true(lane.load_save(save))
	assert_eq(lane.clock_ms(), clock_before)
	for i: int in 2:
		assert_eq(JSON.stringify(lane.pair.lanes[i].snapshot()), before[i], "lane %d replays" % (i + 1))
	assert_eq(chain.ec_phase_ms(), phase, "the chain is back at its saved EC phase")
	assert_eq(lane.ec_phase_ms(1), int(save["ec_phase_ms"][1]), "lane 2's model is back at its saved EC phase")
	await wait_seconds(10.0)
	_both("")
	var times: Array = _pulse_times(LaneController.PLAYABLE, clock_before)
	assert_gte(times.size(), 3, "the chain pulses EC after the load")
	var gap: int = int(times[0]) - last_pulse
	assert_between(gap, 2400, 2600, "the first pulse after the load came %d ms after the last one before it" % gap)
	var partner_times: Array = _pulse_times(LaneController.PARTNER, clock_before)
	assert_gte(partner_times.size(), 3, "lane 2's model pulses EC after the load")
	var partner_gap: int = int(partner_times[0]) - partner_last
	assert_between(partner_gap, 2400, 2600, "lane 2: the first pulse after the load came %d ms after the last one before it" % partner_gap)


## The chain moves only on game time: with the game clock stopped, real physics frames move no
## chain, send no EC pulse and add nothing to the pair's input log. When the chain leaves the scene
## it hands EC back to the lane's model (detach_ec_chain), and takes it again when it is back.
func test_a_stopped_clock_stops_the_chain_and_a_freed_chain_hands_ec_back() -> void:
	var chain: ElevatorDrive = center.lane.view.elevator
	assert_eq(lane.ec_chain(LaneController.PLAYABLE), chain)
	lane.clock_running = false
	lane.flush_clock()
	var advance: float = chain.advance
	var pulses: int = chain.pulses_sent
	var logged: int = lane.pair.input_log.size()
	var clock_before: int = lane.clock_ms()
	await wait_physics_frames(240)
	assert_eq(lane.clock_ms(), clock_before, "the core's clock stood still")
	assert_almost_eq(chain.advance, advance, 0.000001, "the chain stood still")
	assert_eq(chain.pulses_sent, pulses, "no EC pulse")
	assert_eq(lane.pair.input_log.size(), logged, "nothing reached the pair")
	# The chain leaves: the model pulses lane 1 again, and EJ never fires.
	var parent: Node = chain.get_parent()
	parent.remove_child(chain)
	assert_null(lane.ec_chain(LaneController.PLAYABLE), "detached")
	assert_true(lane.ec_model_enabled[LaneController.PLAYABLE], "the model is lane 1's EC source again")
	var model_pulses: int = lane.ec_pulses_sent[LaneController.PLAYABLE]
	lane.advance_clock(8.0)
	assert_eq(chain.pulses_sent, pulses, "a detached chain sends nothing")
	assert_gte(lane.ec_pulses_sent[LaneController.PLAYABLE] - model_pulses, 3, "the model pulsed lane 1")
	_both("")
	# Back in the scene: it attaches again and the model stands down.
	parent.add_child(chain)
	await wait_physics_frames(2)
	assert_eq(lane.ec_chain(LaneController.PLAYABLE), chain, "attached again")
	assert_false(lane.ec_model_enabled[LaneController.PLAYABLE])


func test_an_old_one_lane_save_is_refused_with_a_reason() -> void:
	var problem: String = LaneController.check_save_shape({"version": 1, "seed": 1, "mode": "free_bowling", "initial_state": "running", "event_log": []})
	assert_string_contains(problem, "older version")
	assert_string_contains(problem, "start a new game")


# --- EL chain, power cycles, reach, the lockout action and the interface -----------------------------

## EL (GS-TS-47-902739-000 p.6-5: pin count switch shorted for 5 seconds; p.6-12 item 1: pin jam at
## the Shark pin guides): generate, diagnose, repair, verify, recover on the game clock.
func test_el_chain_on_the_game_clock() -> void:
	lane.clock_running = false
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"), lane.sim.last_event_error)
	assert_eq(lane.sensor_reading(&"shark.pin_count_switch"), "closed")
	lane.advance_clock(4.5)
	assert_eq(lane.displayed_code(), "", "not before 5 s of closure")
	lane.advance_clock(1.0)
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(lane.lane_view(LaneController.PARTNER)["displayed_code"], "", "EL is the lane's own")
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(lane.interact(&"shark.pin_guide", &"inspect").allowed)
	assert_eq(lane.confirmed_root_cause(), {"code": "EL", "cause_id": "shark_jam"})
	var fixed: InteractionResult = lane.interact(&"shark.pin_guide", &"clear_obstruction")
	assert_true(fixed.allowed and fixed.validated, fixed.reason)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_eq(lane.verification_status(), &"pending")
	assert_false(lane.elevator_turning())
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	lane.advance_clock(10.0)
	assert_eq(lane.displayed_code(), "", "the switch opens again")


## A power cycle through the Safety Power Controller never repairs a mechanical fault (CLAUDE.md):
## after PF is cleared the unrepaired EJ comes back.
func test_a_power_cycle_never_repairs_ej() -> void:
	lane.clock_running = false
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"), lane.sim.last_event_error)
	lane.advance_clock(6.5)
	assert_eq(lane.displayed_code(), "EJ")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	_restart_controller()
	assert_eq(lane.displayed_code(), "PF", "the power failure shows first")
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_true(_operate(OperatorControls.STOP_RUN).allowed)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(), &"running")
	lane.advance_clock(5.999)
	assert_eq(lane.displayed_code(), "", "the elevator has a fresh pulse deadline")
	assert_ne(lane.verification_status(), &"passed")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EJ", "the pin is still in the elevator")
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(lane.displayed_code(2), "PF")
	assert_ne(lane.verification_status(), &"passed")


## Floor spots (anything walkable that is not part of a machine, and the rear walkway) from which a standing eye ray
## lands on `id`, nearest first.
func _spots_seeing(player: PlayerController, id: StringName) -> Array[Vector3]:
	var box: AABB = ComponentRegistry.world_aabb(id)
	var target: Vector3 = box.get_center()
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var eye_height: float = player.eye.global_position.y - player.global_position.y
	var result: Array[Vector3] = []
	for reach: float in [0.5, 0.8, 1.1, 1.4, 1.8]:
		for k: int in 24:
			var angle: float = TAU * float(k) / 24.0
			var probe: Vector3 = target + Vector3(sin(angle), 0.0, cos(angle)) * reach
			var floor_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(probe.x, target.y + 0.2, probe.z), Vector3(probe.x, -1.0, probe.z), PhysicsLayers.WORLD))
			# A floor: the building's, or the mechanic's walkway behind the machine.
			var on: StringName = ComponentRegistry.component_of(floor_hit["collider"] as Node) if not floor_hit.is_empty() else &""
			if floor_hit.is_empty() or not (on.is_empty() or on == &"lane.mechanic_walkway"):
				continue
			var feet: Vector3 = floor_hit["position"] as Vector3
			var eye: Vector3 = feet + Vector3.UP * eye_height
			if eye.y < target.y - 0.6:
				continue
			if interaction.pick(eye, target - eye, reach + 2.0).get("component_id", &"") == id:
				result.append(feet)
	return result


func _stand_and_look(player: PlayerController, feet: Vector3, id: StringName) -> void:
	player.global_position = feet + Vector3.UP * 0.03
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	var to: Vector3 = ComponentRegistry.world_aabb(id).get_center() - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(4)


## Stands at the first of up to twelve candidate spots where the body settles where it was put
## (a spot overlapping the step ladder or a wall pushes it away: not a spot), the view actually
## centres on `id`, and the hit is within `within_m` of the eye. {} when none does.
func _stand_seeing(player: PlayerController, id: StringName, within_m: float = INF) -> Dictionary:
	var spots: Array[Vector3] = _spots_seeing(player, id)
	for feet: Vector3 in spots.slice(0, 12):
		await _stand_and_look(player, feet, id)
		if Vector2(player.global_position.x - feet.x, player.global_position.z - feet.z).length() > 0.05:
			continue
		var hit: Dictionary = interaction.pick_from_camera()
		if hit.get("component_id", &"") == id and player.eye.global_position.distance_to(hit["position"] as Vector3) <= within_m:
			return hit
	return {}


## The pair's world controls are operated by hand: the partner lane's STOP/RUN and RESET and the
## Safety Power Controller have no Nexgen panel control, so they need arm's reach
## (OperatorControls.remote_operable is only the playable lane's STOP/RUN, rear stop switch and
## RESET). From the bowler's spot each is refused for reach (the core is not asked); from a floor
## spot within arm's reach the interact key's path (activate_by_player) selects it and
## operate_control reaches the controller.
func test_a_standing_player_operates_the_pair_and_controller_controls() -> void:
	var player: PlayerController = get_tree().get_first_node_in_group(PlayerController.GROUP) as PlayerController
	assert_eq(player.toggle_role(), "", "the mechanic role")
	var ids: Array[StringName] = [OperatorControls.PARTNER_STOP_RUN, OperatorControls.PARTNER_RESET, OperatorControls.MAIN_POWER, OperatorControls.EMERGENCY_STOP, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]
	for id: StringName in ids:
		assert_false(OperatorControls.is_remote_operable(id), "%s has no panel control" % id)
	# Far away: refused for reach, nothing reaches the core.
	player.global_position = player.bowler_spot()
	player.velocity = Vector3.ZERO
	await wait_physics_frames(5)
	for id: StringName in ids:
		var logged: int = lane.pair.input_log.size()
		assert_true(interaction.select(id))
		var far: InteractionResult = interaction.perform_by_player(OPERATE)
		assert_false(far.allowed, "%s refused from the bowler's spot" % id)
		assert_eq(far.reason_id, InteractionSystem.OUT_OF_REACH, "%s: %s" % [id, far.reason])
		assert_eq(lane.pair.input_log.size(), logged, "%s: no input sent" % id)
		var hit_far: Dictionary = {"component_id": id, "position": ComponentRegistry.world_aabb(id).get_center()}
		assert_eq(InteractionSystem.reach_for(hit_far), InteractionSystem.HAND_REACH_M, "%s: the interact key needs arm's reach" % id)
	interaction.select(&"")
	var operated: int = 0
	for id: StringName in ids:
		var hit: Dictionary = await _stand_seeing(player, id, InteractionSystem.HAND_REACH_M)
		assert_false(hit.is_empty(), "standing on a floor, %s is under the view within arm's reach (%d candidate spots)" % [id, _spots_seeing(player, id).size()])
		if hit.is_empty():
			continue
		interaction.select(&"")
		interaction.activate_by_player(hit)
		assert_eq(interaction.selected_id, id, "%s: %s" % [id, interaction.last_blocked_reason])
		var logged_before: int = lane.pair.input_log.size()
		var result: InteractionResult = interaction.perform_by_player(OPERATE)
		assert_ne(result.reason_id, InteractionSystem.OUT_OF_REACH, "%s within reach: %s" % [id, result.reason])
		# The restart buttons may be refused by the controller (nothing to restart): then the refusal
		# is the controller's own, after the press reached the core (logged in the pair's input).
		var reached: bool = lane.pair.input_log.size() > logged_before
		if result.allowed or (reached and result.reason == lane.safety_controller_refusal()):
			operated += 1
		# Undo a switch so the next control starts from a powered, running pair.
		if id == OperatorControls.MAIN_POWER or id == OperatorControls.EMERGENCY_STOP:
			assert_eq(controls.operate(id), "")
	assert_eq(operated, ids.size(), "every control was operated by the player")


## The lockout is a hands-on action (ActionMenu): its entry is offered on the main power switch,
## refused out of arm's reach, then applied by hand with the switch off.
func test_the_lockout_action_is_hands_on() -> void:
	var player: PlayerController = get_tree().get_first_node_in_group(PlayerController.GROUP) as PlayerController
	assert_eq(player.toggle_role(), "", "the mechanic role")
	var interactions: PackedStringArray = PackedStringArray([String(OPERATE), "inspect"])
	assert_true(ActionMenu.entry_order(interactions, "control", OperatorControls.MAIN_POWER).has(OperatorControls.LOCKOUT_ACTION))
	assert_false(ActionMenu.entry_order(interactions, "control", OperatorControls.STOP_RUN).has(OperatorControls.LOCKOUT_ACTION))
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed, "switch off")
	player.global_position = player.bowler_spot()
	await wait_physics_frames(5)
	assert_string_contains(ActionMenu.apply_lockout(interaction), "reach", "far from the switch")
	assert_false(bool(lane.safety_controller_state()["locked_out"]))
	var hit: Dictionary = await _stand_seeing(player, OperatorControls.MAIN_POWER, InteractionSystem.HAND_REACH_M)
	assert_false(hit.is_empty(), "the switch is in view and in arm's reach from a floor")
	assert_eq(ActionMenu.apply_lockout(interaction), "", "by hand")
	assert_true(bool(lane.safety_controller_state()["locked_out"]))
	assert_eq(ActionMenu.apply_lockout(interaction), "", "and off again")
	assert_false(bool(lane.safety_controller_state()["locked_out"]))


## The panels read the core: dark without power, PF explained as the power failure state, the
## partner lane's BA on the Nexgen panel and the mechanic HUD, the controller's line.
func test_the_interface_shows_power_pf_and_the_partner() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var nexgen: NexgenPanel = ui.panel("nexgen_panel") as NexgenPanel
	var hud: MechanicHud = ui.panel("mechanic_hud") as MechanicHud
	var bowling: BowlingHud = ui.panel("bowling_hud") as BowlingHud
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	nexgen.refresh()
	hud.refresh()
	assert_eq(nexgen.lcd_label.text, "")
	assert_string_contains(nexgen.code_title_label.text, "No power")
	assert_string_contains(hud.code_label.text, "dark")
	assert_string_contains(hud.controller_label.text, "OFF")
	assert_string_contains(bowling.status_text(), "without power")
	assert_true(_operate(OperatorControls.MAIN_POWER).allowed)
	_restart_controller()
	nexgen.refresh()
	hud.refresh()
	assert_eq(nexgen.lcd_label.text, "PF")
	assert_string_contains(nexgen.code_title_label.text, "Power failure")
	assert_string_contains(hud.code_label.text, "PF")
	assert_string_contains(bowling.status_text(), "PF")
	for i: int in 2:
		assert_true(_operate(OperatorControls.STOP_RUN if i == 0 else OperatorControls.PARTNER_STOP_RUN).allowed)
		assert_true(_operate(OperatorControls.STOP_RUN if i == 0 else OperatorControls.PARTNER_STOP_RUN).allowed)
	_start_pair(true)
	# Let both SET cycles finish before introducing the BA fault. Otherwise
	# the swept rack can intercept the partner's ball before it loads the pin.
	assert_true(await wait_until(func() -> bool:
		return center.lane.cycles[0].is_ready() and center.lane.cycles[1].is_ready(), 60.0, "both racks ready"))
	assert_true(lane.inject_variant("BA", "pin_in_accelerator"), lane.sim.last_event_error)
	assert_not_null(lane.accelerator.jammed_pin())
	assert_null(lane.accelerator.waiting_ball(), "a pin must not create a house ball")
	_both("")
	var feed := center.lane.ball_return
	assert_true(feed.feed_spare(2))
	assert_true(await wait_until(func() -> bool: return lane.pair.link.blocked(), 6.0))
	assert_same(lane.accelerator.pin_contact(), feed._spares[1].ball)
	_both("")
	assert_true(await wait_until(func() -> bool: return lane.pair.link.thermal_open(), 4.2))
	nexgen.refresh()
	hud.refresh()
	assert_string_contains(nexgen.partner_label.text, "Lane 2")
	assert_string_contains(nexgen.partner_label.text, "BA")
	assert_string_contains(hud.partner_label.text, "BA")
	assert_string_contains(hud.partner_label.text, "trouble light ON")


func test_lower_levels_audit_access_without_a_power_trip_and_expert_enforces_live() -> void:
	var beam := SafetyBeamSensor.find(get_tree())
	var player := PlayerController.find(get_tree())
	var home := player.global_position
	var crossing := (beam.sender + beam.receiver) * 0.5 - Vector3.UP * 0.9
	for level: StringName in [&"beginner", &"intermediate"]:
		assert_eq(center.session.set_level(level), "")
		player.global_position = crossing
		await wait_physics_frames(4)
		assert_true(beam.beam_blocked())
		assert_true(lane.nexgen_powered(), "walking in during practice does not trip both machines")
		assert_eq(lane.safety_skips(), 1 if level == &"intermediate" else 0, "one audit per crossing")
		if level == &"beginner":
			player.global_position = home
			await wait_physics_frames(3)
	assert_eq(center.session.set_level(&"expert"), "")
	await wait_physics_frames(3)
	assert_false(lane.nexgen_powered(), "recheck an occupied beam when Expert is enabled")
	assert_true(lane.machine(2).safety.nexgen_power_off)


func test_practice_exploded_view_does_not_require_stopping_the_machine() -> void:
	var view_service := ExplodedView.find(get_tree())
	assert_eq(view_service.explode(&"table.assembly"), "")
	assert_true(view_service.is_active())
	assert_eq(lane.machine_state(), &"running")
	view_service.collapse()
	assert_eq(center.session.set_level(&"expert"), "")
	assert_ne(view_service.explode(&"table.assembly"), "")
