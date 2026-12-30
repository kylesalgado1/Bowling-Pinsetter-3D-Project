extends GutTest
## Loose service balls use the same powered GS return as a delivery.

var center: BowlingCenter
var lane: LaneController
var feed: BallReturn
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	Config.set_game_mode(Config.MODE_SANDBOX)
	ComponentRegistry.clear()
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = center.lane.controller
	feed = center.lane.ball_return
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 238), "")
	TestPhysicsWorld.load_tables(center.lane)
	lane.clock_running = false


func after_each() -> void:
	center = null
	lane = null
	feed = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed


func _drop(at: Vector3, weight: int = 12) -> BowlingBall:
	var ball := BowlingBall.create(weight)
	center.lane.add_child(ball)
	ball.launch(at, Vector3.ZERO, Vector3.ZERO)
	return ball


func _pit(number: int) -> Vector3:
	return Vector3(MachinePairAssembly.center(number - 1), -0.08, feed.channels[(number - 1) / 2].head_z - 1.23)


func _operate(number: int, control: StringName) -> void:
	assert_eq(center.controls.operate(ComponentRegistry.mounted_id(control, number)), "")


func _assert_rack_contact(ball: BowlingBall, channel: PairReturn) -> void:
	# Reference endpoints of both 12 mm rods in the imported lane GLB.
	for side: float in [-1.0, 1.0]:
		var x := channel.axis_x + side * 0.075
		var foot := Geometry3D.get_closest_point_to_segment(ball.global_position,
			Vector3(x, 0.36, 3.45), Vector3(x, 0.34, 4.75))
		assert_almost_eq(ball.global_position.distance_to(foot), BowlingBall.RADIUS_M + 0.012, 0.0005)


## A waiting ball rests on the band and leans on the closed panel. The cushion stops it
## 41 mm behind the middle of the door. When the band stops under a ball that spins against
## the cushion, the spin rolls it up to 65 mm in front of the middle.
func _assert_at_door(ball: BowlingBall, pair: PairReturn, side: int) -> void:
	var at := ball.global_position
	assert_gt((at.x - pair.axis_x) * (-1.0 if side == 0 else 1.0), 0.0, "on its own side")
	assert_between(pair.door_gap(at), -0.002, 0.003, "leans on the closed panel")
	assert_between(at.z - pair.door_entry(side).z, -0.045, 0.070, "at the panel")
	assert_lt(ball.linear_velocity.length(), 0.05)


func test_primary_ball_rests_on_both_rails_below_the_hood() -> void:
	_assert_rack_contact(feed.ball, feed.channels[0])


func test_offline_pits_roll_loose_balls_toward_their_own_closed_doors() -> void:
	for first: int in [1, 3]:
		_operate(first, OperatorControls.MAIN_POWER)
		assert_false(lane.machine_pair(first).power.contactors_on)
	var free: Array[BowlingBall] = []
	for number in range(1, 5):
		free.append(_drop(_pit(number), 6 if number % 2 else 16))
	await wait_physics_frames(45)
	var starts: Array[Transform3D] = []
	for ball: BowlingBall in free:
		starts.append(ball.global_transform)
	await wait_physics_frames(68)
	for i in free.size():
		var body := free[i]
		var pair := feed.channels[i / 2]
		assert_lt(absf(body.global_position.x - pair.axis_x), absf(starts[i].origin.x - pair.axis_x) - 0.03)
		assert_false(body.global_basis.is_equal_approx(starts[i].basis), "a ball should roll, not slide")
	await wait_physics_frames(330)
	for i in free.size():
		var body := free[i]
		var pair := feed.channels[i / 2]
		var door := pair.door_bend(i % 2)[0]
		assert_lt(body.global_position.distance_to(door), 0.10, "lane %d at %s, entry %s" % [i + 1, body.global_position, door])
		assert_lt(body.linear_velocity.length(), 0.05)
		assert_false(body.freeze)
		assert_false(feed.guides(body))
		assert_false(lane.service_for(i + 1).blocked())
		assert_eq(pair.active_side, -1)
	assert_true(feed.on_rack)
	assert_true(lane.deliveries.is_empty())


func test_offline_pits_let_an_incoming_scored_ball_and_spare_coast_to_the_door() -> void:
	feed.take()
	feed.ball.launch(_pit(1), Vector3.ZERO, Vector3.ZERO)
	for first: int in [1, 3]:
		_operate(first, OperatorControls.MAIN_POWER)
	assert_true(feed.feed_spare(4))
	var spare := feed._spares[3].ball
	var initial := spare.global_basis
	await wait_physics_frames(440)
	assert_false(spare.global_basis.is_equal_approx(initial))
	assert_false(feed.on_rack)
	for i in 2:
		var body := feed.ball if i == 0 else spare
		var pair := feed.channels[i]
		assert_false(body.freeze)
		_assert_at_door(body, pair, i)
		assert_eq(pair.active_side, -1)
		assert_false(feed.transport_moving(pair.first))
		assert_false(lane.machine_pair(pair.first).link.energized())
		assert_same(feed.stopped_for_service(pair.first), feed._transit_for(body))


func test_incoming_ball_touching_detector_from_the_pit_can_finish_cushion_dwell() -> void:
	# The edge of a ball at the inside of the pit can already touch the
	# sensor before the return takes over from the cushion.
	var service := lane.service_for(1)
	var at := feed.channels[0].door_entry(0) + Vector3(0.083, -0.0115, 0)
	feed.take()
	feed.ball.launch(at, Vector3.ZERO, Vector3.ZERO)
	assert_true(feed.is_in_pit(at))
	assert_true(service._in_throat(feed.ball))
	await wait_physics_frames(72)
	assert_false(feed.guides(feed.ball))
	assert_false(service.blocked(), "the delivery is still in the pit")
	await wait_physics_frames(40)
	assert_true(feed.guides(feed.ball), "the same ball feeds through the gate")
	assert_false(service.blocked())


func test_offline_pits_keep_the_closed_door_and_resume_a_queue_after_reset() -> void:
	# Isolate the queue from a second fault. RESET sweeps standing pins
	# into the open door, a physical obstruction covered by test_pin_slip.
	for number: int in [1, 4]:
		lane.machine_view(number).deck.reset_all(0)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(4, OperatorControls.STOP_RUN)
	var first := _drop(_pit(1) + Vector3.RIGHT * 0.18, 6)
	var last := _drop(_pit(1) - Vector3.RIGHT * 0.20, 16)
	assert_true(feed.feed_spare(4))
	var spare := feed._spares[3].ball
	await wait_physics_frames(595)
	assert_eq(feed.channels[0].active_side, -1)
	assert_eq(feed.channels[1].active_side, -1)
	_assert_at_door(spare, feed.channels[1], 1)
	assert_false(spare.freeze)
	assert_false(feed.guides(first) or feed.guides(last))
	assert_almost_eq(first.global_position.distance_to(last.global_position), BowlingBall.DIAMETER_M, 0.015)
	assert_false(lane.service_for(1).blocked())
	for number: int in [1, 4]:
		_operate(number, OperatorControls.STOP_RUN)
		_operate(number, OperatorControls.RESET)
	assert_true(await wait_until(func() -> bool: return first.global_position.z > 3.0 and last.global_position.z > 3.0 \
			and not feed._spares.has(3), 18.0, "both queues empty"))
	assert_true(lane.deliveries.is_empty())


## The lock holds the door for a few seconds after a ball (OSM 1-9). Only a pin that comes in that time
## and meets a lock that does not work opens it. A swept rack comes later, or without any ball.
func test_a_pin_on_the_button_opens_the_door_only_past_a_failed_lock(case: Array = use_parameters([
		# ball detected, lock works, machine runs, door opens
		[true, false, true, true], [true, true, true, false], [false, true, true, false],
		[false, false, true, false], [true, false, false, false]])) -> void:
	var running: bool = case[2]
	var channel := feed.channels[0]
	var deck := lane.machine_view(1).deck
	for number: int in [1, 2]:
		lane.machine_view(number).deck.reset_all(0)
	if not case[1]:
		assert_eq(lane.machine(1).service.apply(LaneSimulation.ServiceCircuit.DOOR, "open_coil"), "")
	if not running:
		_operate(1, OperatorControls.STOP_RUN)
		await wait_physics_frames(120)
	if case[0]:
		channel.detect(0)
		await wait_physics_frames(6)
	# The pin points at the door and drops with its head on the button, as one that falls off the
	# deck can.
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, -PI * 0.5)
	var middle := Vector3(channel.axis_x - PairReturn.PANEL_FACE_M - Pin.HEIGHT_M * 0.5 - 0.004, -0.04, channel.head_z - 1.48)
	pin.spot = 0
	pin.release_at(Transform3D(axis, middle - axis * Vector3.UP * (Pin.HEIGHT_M * 0.5)), Pin.State.PIT)
	var struck := false
	var opened := false
	for tick: int in 60:
		await get_tree().physics_frame
		struck = struck or channel._pin_on_button(0)
		opened = opened or channel.active_side == 0
	assert_true(struck, "the pin hits the button")
	assert_eq(opened, case[3])


func test_a_door_let_go_by_a_pin_shuts_unless_the_pin_lies_in_it(inside: Variant = use_parameters([true, false])) -> void:
	var channel := feed.channels[0]
	var deck := lane.machine_view(1).deck
	deck.reset_all(0)
	_operate(1, OperatorControls.STOP_RUN)
	channel.admit(0)
	assert_true(await wait_until(func() -> bool: return channel._open[0] == 1.0, 1.0, "door open"))
	channel._pin_opened = true
	# The band has stopped with this pin on it. It reaches 7 cm into the opening, or it lies along
	# the lane right beside it.
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, -PI * 0.5) if inside else Basis(Vector3.RIGHT, PI * 0.5)
	var middle := Vector3(channel.axis_x - (0.067 + Pin.HEIGHT_M * 0.5 if inside else 0.21), 0.0, channel.head_z - 1.48)
	middle.y = deck._band_support(axis.y, middle)
	pin.spot = 0
	pin.release_at(Transform3D(axis, middle - axis * Vector3.UP * (Pin.HEIGHT_M * 0.5)), Pin.State.PIT)
	await wait_physics_frames(120)
	assert_eq(channel.active_side == 0, bool(inside))
	assert_eq(channel._open[0], 1.0 if inside else 0.0)


func test_ball_from_stopped_even_pit_rolls_back_on_its_own_pair_after_restart() -> void:
	var channel := feed.channels[1]
	var original := feed.ball.global_position
	_operate(4, OperatorControls.STOP_RUN)
	var ball := _drop(_pit(4), 16)
	await wait_physics_frames(145)
	assert_false(feed.guides(ball))
	assert_true(lane.second_pair.link.energized(), "03 powers the shared accelerator, not 04's pit band")
	var coasting := ball.global_position
	assert_lt(coasting.x, _pit(4).x - 0.1, "the stopped band still slopes toward the inside door")
	_operate(4, OperatorControls.STOP_RUN)
	await wait_physics_frames(40)
	assert_false(feed.guides(ball), "the RUN switch alone cannot start the conveyor")
	assert_eq(channel.active_side, -1)
	assert_lt(ball.global_position.x, coasting.x, "gravity keeps the same ball rolling before RESET")
	_operate(4, OperatorControls.RESET)
	var rolling: bool = await wait_until(func() -> bool: return feed.guides(ball), 2.0, "powered 04 band")
	assert_true(rolling, "loose 16 lb body on the band at %s" % ball.global_position)
	if not rolling:
		return
	var basis := ball.global_basis
	await wait_physics_frames(28)
	assert_lt(ball.global_position.z, coasting.z, "the band finishes pressing the ball against the cushion")
	assert_false(ball.global_basis.is_equal_approx(basis))
	assert_true(await wait_until(func() -> bool: return channel.active_side == 1, 3.0, "even door"))
	assert_lt(ball.global_position.x, coasting.x, "the cushion guides the ball toward the even door")
	assert_true(await wait_until(func() -> bool: return not feed.guides(ball), 14.0, "rack"))
	assert_gt(ball.global_position.z, 3.0)
	assert_almost_eq(ball.global_position.x, channel.axis_x, 0.03)
	_assert_rack_contact(ball, channel)
	assert_eq(ball.weight_lb, 16)
	assert_eq(feed.ball.global_position, original)
	assert_true(feed.on_rack)
	assert_true(lane.deliveries.is_empty())
	assert_false(lane.second_pair.link.blocked())


func test_paired_pits_queue_real_bodies_without_a_false_thermal_trip() -> void:
	var odd := _drop(_pit(1), 6)
	var even := _drop(_pit(2), 16)
	assert_true(await wait_until(func() -> bool: return feed.guides(odd) and feed.guides(even), 2.0))
	var closest := INF
	var opened := [false, false]
	for i: int in 1800:
		await wait_physics_frames(1)
		var side := feed.channels[0].active_side
		if side >= 0:
			opened[side] = true
		closest = minf(closest, odd.global_position.distance_to(even.global_position))
		if not feed.guides(odd) and not feed.guides(even):
			break
	assert_eq(opened, [true, true])
	assert_gte(closest, BowlingBall.DIAMETER_M - 0.001)
	assert_gt(odd.global_position.z, 3.0)
	assert_gt(even.global_position.z, 3.0)
	assert_true(lane.deliveries.is_empty())
	assert_false(lane.pair.link.blocked())
	assert_false(feed.guides(odd) or feed.guides(even))
	_assert_rack_contact(odd, feed.channels[0])
	_assert_rack_contact(even, feed.channels[0])
	# Feed the inside ball again. Its old spot is free while the outer
	# ball stays at the return, even though one body is still on the rack.
	var inside := odd if odd.global_position.z < even.global_position.z else even
	var outside := even if inside == odd else odd
	var previous := inside.global_position
	var parked := outside.global_position
	inside.launch(_pit(2), Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return feed.guides(inside), 2.0))
	assert_true(await wait_until(func() -> bool: return not feed.guides(inside), 14.0))
	assert_lt(previous.distance_to(inside.global_position), 0.010, "returns to the same open slot")
	assert_lt(outside.global_position.distance_to(parked), 0.002)


func test_ball_resting_on_return_rods_runs_with_either_partner() -> void:
	var channel := feed.channels[0]
	var service := lane.service_for(1)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(2, OperatorControls.STOP_RUN)
	var at := Vector3(channel.axis_x, -0.19, channel.head_z - 0.89)
	var ball := _drop(at)
	await wait_physics_frames(72)
	assert_false(feed.guides(ball))
	assert_lte(ball.global_position.z, at.z + 0.01, "an unpowered belt cannot drive it forward")
	_operate(2, OperatorControls.STOP_RUN)
	_operate(2, OperatorControls.RESET)
	assert_true(await wait_until(func() -> bool: return ball.global_position.z > at.z + 0.4, 2.0), str(ball.global_position))
	assert_true(feed.guides(ball))
	assert_false(service.blocked())
	assert_eq(lane.machine_state(1), &"stopped_by_operator")
	assert_true(lane.deliveries.is_empty())


func test_the_return_carries_the_actual_freed_ba_ball_after_the_pair_restarts() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 43, "BA", true, 3), "")
	lane.clock_running = false
	var service := lane.service_for(1)
	var ball: BowlingBall = service._pending.front()
	lane.advance_clock(4.0)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	ball.launch(_pit(2), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(110)
	assert_false(service.blocked())
	assert_false(feed.guides(ball), "the pair is still tripped")
	_operate(1, OperatorControls.RESET)
	await wait_physics_frames(36)
	assert_false(feed.guides(ball), "the pit belongs to the stopped partner")
	_operate(2, OperatorControls.SET_PINS)
	assert_true(await wait_until(func() -> bool: return feed.guides(ball), 1.0))
	assert_true(await wait_until(func() -> bool: return ball.global_position.z > 3.0, 14.0))
	assert_eq(service._house, [ball])
	assert_false(lane.pair.link.blocked())
	assert_true(feed.on_rack)
	assert_true(lane.deliveries.is_empty())


func test_same_pit_balls_contact_at_the_locked_gate_and_separate_when_it_opens() -> void:
	# RESET otherwise sweeps a fresh rack into the opening and can
	# wedge a pin against the second ball. This case exercises two balls.
	lane.machine_view(1).deck.reset_all(0)
	var channel := feed.channels[0]
	channel.detect(0)
	var front := _drop(_pit(1) + Vector3.RIGHT * 0.32, 6)
	var rear := _drop(_pit(1) - Vector3.RIGHT * 0.20, 16)
	await wait_physics_frames(300)
	assert_eq(channel.active_side, -1)
	assert_true(feed.guides(front))
	assert_true(feed.guides(rear))
	assert_almost_eq(front.global_position.distance_to(rear.global_position), BowlingBall.DIAMETER_M, 0.012)
	_operate(1, OperatorControls.STOP_RUN)
	var paused := rear.global_transform
	await wait_physics_frames(160)
	assert_false(rear.freeze)
	# The ball spins on the running bands against the door. When they stop, it rolls 7 to 9 cm on.
	assert_lt(paused.origin.distance_to(rear.global_position), BowlingBall.DIAMETER_M * 0.5)
	assert_lt(rear.linear_velocity.length(), 0.05)
	assert_eq(channel.active_side, -1)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(1, OperatorControls.RESET)
	assert_true(await wait_until(func() -> bool: return front.global_position.z > -18.0, 4.0))
	assert_lt(rear.global_position.z, front.global_position.z)
	assert_true(await wait_until(func() -> bool: return rear.global_position.z > -18.0, 4.0))
	assert_null(lane.service_for(1).stuck_pin())
	assert_false(lane.pair.link.blocked())


func test_spare_cannot_trigger_the_scored_balls_beam_or_gutter() -> void:
	var sensors := center.lane.sensors
	var other := _drop(Vector3(2.0, 0.3, -6.0))
	sensors._on_ball_released(feed.ball.ball_id(), feed.ball.weight_lb)
	watch_signals(EventBus)
	sensors._on_beam_body(other)
	sensors._on_gutter_body(other, &"left")
	assert_signal_not_emitted(EventBus, "ball_detected")
	assert_signal_not_emitted(EventBus, "gutter_entered")
	sensors._on_beam_body(feed.ball)
	sensors._on_gutter_body(feed.ball, &"left")
	assert_signal_emit_count(EventBus, "ball_detected", 1)
	assert_signal_emit_count(EventBus, "gutter_entered", 1)


func test_two_arrivals_wait_out_a_shared_stall_without_adding_phantom_jams() -> void:
	var service := lane.service_for(3)
	var jam := _drop(service.next_position())
	assert_true(await wait_until(service.blocked, 2.0))
	assert_true(service.lodged(jam))
	var left := _drop(_pit(3), 6)
	var right := _drop(_pit(4), 16)
	await wait_physics_frames(405)
	assert_true(feed.guides(left))
	assert_true(feed.guides(right))
	assert_eq(service._pending, [jam], "arrivals still on the bands cannot occupy a blocked drum")
	assert_eq(feed.channels[1].active_side, -1)
	lane.advance_clock(4.0)
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	# The bands stop, and the two balls spin down where they are, each at its own closed door.
	await wait_physics_frames(77)
	for i: int in 2:
		var body := left if i == 0 else right
		assert_false(body.freeze)
		_assert_at_door(body, feed.channels[1], i)
	jam.launch(Vector3(4.0, 0.2, -10.0), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(6)
	assert_false(service.blocked())
	_operate(3, OperatorControls.RESET)
	_operate(4, OperatorControls.RESET)
	assert_true(await wait_until(func() -> bool: return left.global_position.z > 3.0 and right.global_position.z > 3.0, 18.0,
		"two interlocked deliveries on the common rail"))
	assert_false(lane.second_pair.link.blocked())
	assert_true(lane.deliveries.is_empty())


func test_save_preserves_a_loose_body_inside_the_return_without_duplicating_it() -> void:
	var ball := _drop(_pit(2), 8)
	assert_true(await wait_until(func() -> bool: return ball.global_position.z > -12.0, 8.0))
	var point := ball.global_position
	var state: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(state), "")
	var malformed := state.duplicate(true)
	malformed.accelerator.floor[0].guide.reached = 500
	assert_ne(LaneController.check_save_shape(malformed), "")
	assert_true(lane.load_save(state))
	var service := lane.service_for(2)
	assert_eq(service._house.size(), 1)
	var restored := service._house.front() as BowlingBall
	assert_eq(restored.weight_lb, 8)
	assert_lt(restored.global_position.distance_to(point), 0.002)
	assert_true(feed.guides(restored))
	assert_true(await wait_until(func() -> bool: return restored.global_position.z > 3.0, 8.0))
	assert_eq(service._house, [restored])
	assert_true(feed.on_rack)


func test_a_hand_placed_delivery_does_not_bypass_its_unpowered_lane() -> void:
	var ball := feed.ball
	_operate(1, OperatorControls.MECHANIC_STOP)
	feed.take()
	ball.launch(_pit(1), Vector3.ZERO, Vector3.ZERO)
	feed.put_down_by_hand()
	await wait_physics_frames(380)
	assert_false(feed.on_rack)
	assert_false(feed.guides(ball))
	assert_true(feed.is_in_pit(ball.global_position))
	_operate(1, OperatorControls.MECHANIC_STOP)
	_operate(1, OperatorControls.RESET)
	assert_true(await wait_until(feed.is_travelling, 1.0))
	assert_true(await wait_until(func() -> bool: return feed.on_rack, 14.0))
	assert_same(feed.ball, ball)
	assert_lt(ball.global_position.distance_to(feed.rack_point), 0.02)
	_assert_rack_contact(ball, feed.channels[0])
	assert_true(lane.deliveries.is_empty())


func test_save_keeps_the_hand_placed_primary_in_the_stopped_pit_and_on_its_guide() -> void:
	var primary := feed.ball
	_operate(4, OperatorControls.STOP_RUN)
	primary.set_weight(10)
	feed.take()
	primary.launch(_pit(4), Vector3.ZERO, Vector3.ZERO)
	feed.put_down_by_hand()
	await wait_physics_frames(130)
	var in_pit := primary.global_position
	var state: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(state), "")
	assert_true(lane.load_save(state))
	assert_false(feed.on_rack)
	assert_true(feed.placed_by_hand)
	assert_same(feed.ball, primary)
	assert_lt(primary.global_position.distance_to(in_pit), 0.002)
	assert_true(lane.service_for(4)._house.is_empty())
	assert_false(feed.guides(primary))
	_operate(4, OperatorControls.STOP_RUN)
	_operate(4, OperatorControls.RESET)
	var moving: bool = await wait_until(func() -> bool: return feed.guides(primary) and primary.global_position.z > -12.0, 8.0)
	assert_true(moving)
	if not moving:
		return
	var on_guide := primary.global_position
	state = JSON.parse_string(JSON.stringify(lane.to_save()))
	var duplicate := state.duplicate(true)
	duplicate.accelerator.pending.append({"delivery": true, "weight": 10})
	assert_ne(LaneController.check_save_shape(duplicate), "", "only one primary across both pairs")
	assert_eq(LaneController.check_save_shape(state), "")
	assert_true(lane.load_save(state))
	assert_same(feed.ball, primary)
	assert_eq(primary.weight_lb, 10)
	assert_lt(primary.global_position.distance_to(on_guide), 0.002)
	assert_true(feed.placed_by_hand)
	assert_true(feed.guides(primary))
	assert_true(lane.service_for(4)._house.is_empty())
	assert_true(await wait_until(func() -> bool: return feed.on_rack, 10.0, "includes the pickup and brake"))
	assert_almost_eq(primary.global_position.x, feed.channels[1].axis_x, 0.002)
	assert_true(lane.deliveries.is_empty())


func test_mid_lift_reload_continues_forward_at_the_saved_roll_speed() -> void:
	var ball := _drop(_pit(1))
	var rising: bool = await wait_until(func() -> bool:
		return feed.guides(ball) and ball.global_position.z > 3.0 and ball.global_position.y > 0.1,
		14.0, "ball midway up lift")
	assert_true(rising)
	if not rising:
		return
	var at := ball.global_position
	var rising_speed := ball.linear_velocity.y
	var state: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(state), "")
	assert_true(lane.load_save(state))
	var restored: BowlingBall = lane.accelerator._house.front()
	assert_lt(restored.global_position.distance_to(at), 0.002)
	await wait_physics_frames(3)
	assert_gt(restored.global_position.z, at.z)
	assert_gt(restored.global_position.y, at.y + 1.5 * rising_speed / Engine.physics_ticks_per_second,
		"the body retains its upward momentum")
	assert_true(await wait_until(func() -> bool: return not feed.guides(restored), 2.0))
	_assert_rack_contact(restored, feed.channels[0])
