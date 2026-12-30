extends GutTest
## Exercise the imported neighboring rigs and their actual contact / drive feedback.
## A probability of one chooses a repeatable physical condition for this test.

var hall: BowlingCenter
var controller: LaneController
var profile: Dictionary
var _previous_seed: int
var _previous_level: StringName
var _previous_mode: StringName
var _previous_reveal: bool


## Sample before and after the machine update, on the same side of the
## Jolt step. No guide, gate, roller or rack switch may write a ball pose.
class ReturnWatcher extends Node:
	var bodies: Array[BowlingBall] = []
	var before: Dictionary[BowlingBall, Transform3D] = {}
	var ticks := 0
	var writes := 0
	var freezes := 0

	func _ready() -> void:
		process_physics_priority = 1000
		get_tree().physics_frame.connect(_sample)

	func _sample() -> void:
		for body: BowlingBall in bodies:
			before[body] = body.global_transform

	func _physics_process(_delta: float) -> void:
		for body: BowlingBall in before:
			if body.freeze:
				freezes += 1
			if body.global_transform != before[body]:
				writes += 1
		ticks += 1


func before_each() -> void:
	_previous_seed = Config.rng_seed
	_previous_level = Config.assistance_level
	_previous_mode = Config.game_mode
	_previous_reveal = Config.reveal_root_cause
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 739), "")
	controller = hall.lane.controller
	controller.clock_running = false
	profile = FaultProfiles.factory(FaultProfiles.CUSTOM)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	# session.start sets process-wide defaults. A sandbox seed carried into
	# center operations could trigger a real fault in the next bowling test.
	Config.rng_seed = _previous_seed
	Config.set_game_mode(_previous_mode)
	Config.set_assistance_level(_previous_level)
	Config.set_reveal_root_cause(_previous_reveal)


func _sample(number: int, code: String) -> void:
	profile.rows["%02d" % number][code] = {"enabled": true, "percent": 100.0}
	controller.configure_probabilities(profile, 739)
	controller.opportunity(number, StringName(MachineProbabilities.opportunity_for(code)))
	if code == "J1":
		assert_true(controller.machine(number).probabilities.history.is_empty())
		controller.machine_input(number, &"motion_completed", {
			"component_id": NexgenCycle.TABLE, "action": &"lower_to_set", "manual": true,
		})
	assert_eq(controller.machine(number).probabilities.history.size(), 1, controller.machine(number).last_event_error)


func _assert_local(number: int, id: StringName) -> void:
	var pin := controller.machine_view(number).stuck_object(id)
	assert_not_null(pin, "%s lane %d" % [id, number])
	if pin == null:
		return
	assert_eq(StringName(pin.get_meta(ComponentRegistry.META_COMPONENT)), ComponentRegistry.instance_id(id, number))
	assert_lt(absf(pin.global_position.x - MachinePairAssembly.center(number - 1)), 0.81)
	assert_null(controller.machine_view(1).stuck_object(id))


func test_shark_and_elevator_jams_are_lane_local_and_watchdog_driven() -> void:
	var elevator := controller.machine_view(4).elevator
	var neighbor := controller.machine_view(3).elevator
	var phase := elevator.advance
	var moving_phase := neighbor.advance
	_sample(4, "EJ")
	_sample(2, "EL")
	_assert_local(4, &"elevator.assembly")
	_assert_local(2, &"shark.pin_guide")
	assert_true(controller.machine_view(2).shark.linkage_held())
	assert_false(elevator.is_turning())
	assert_true(neighbor.is_turning())
	controller.advance_clock(5.1)
	assert_eq(controller.machine(2).displayed_code(), "EL")
	assert_eq(controller.machine(4).displayed_code(), "")
	assert_eq(elevator.advance, phase)
	assert_ne(neighbor.advance, moving_phase)
	controller.advance_clock(1.0)
	assert_eq(controller.machine(4).displayed_code(), "EJ")
	assert_eq(controller.machine(1).displayed_code(), "")
	assert_eq(controller.machine(3).displayed_code(), "")


func test_separate_table_and_swing_shaft_jams_use_local_pivots() -> void:
	_sample(2, "J1")
	_sample(3, "J2")
	var short := controller.machine_view(3)
	await wait_physics_frames(200)
	_assert_local(2, &"table.swing_shaft")
	_assert_local(3, &"table.assembly")
	assert_true(controller.machine_view(2).jammed)
	assert_true(short.table_held)
	assert_eq(short.jam_phase, PinsetterView.JAM_HELD)
	assert_true(short.ts2_swung)
	assert_gt(short.table_depth(), 0.0)
	assert_eq(controller.machine(2).displayed_code(), "J1")
	assert_eq(controller.machine(3).displayed_code(), "J2")
	assert_false(controller.machine_view(4).table_blocked())
	assert_false(controller.machine_view(1).jammed)


func test_off_spot_and_sweep_obstructions_are_on_the_correct_deck() -> void:
	_sample(4, "P0")
	_sample(2, "75")
	_assert_local(4, NexgenCycle.SURFACE)
	_assert_local(2, NexgenCycle.SWEEP)
	assert_null(controller.machine_view(3).stuck_object(NexgenCycle.SURFACE))
	assert_null(controller.machine_view(3).stuck_object(NexgenCycle.SWEEP))


## A parked ball can sleep. Probe the actual rail surfaces even after Jolt
## stops reporting active contact pairs, without moving either body.
func _assert_on_rails(body: BowlingBall, channel: PairReturn) -> void:
	assert_true(body.is_visible_in_tree())
	assert_false(body.freeze, "The rubber guides brake a free sphere")
	assert_lt(body.linear_velocity.length(), BallReturn.AT_REST_SPEED_M_S)
	var sphere := SphereShape3D.new()
	sphere.radius = BowlingBall.RADIUS_M + 0.002
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = body.global_transform
	query.collision_mask = PhysicsLayers.WORLD
	var rails := channel.track.get_node("RackRails")
	var hits := body.get_world_3d().direct_space_state.intersect_shape(query)
	assert_true(hits.any(func(hit: Dictionary) -> bool: return rails.is_ancestor_of(hit.collider)),
		"The rack rails must actually support the ball at %s" % body.global_position)


func test_paired_returns_carry_independent_house_balls_without_scoring() -> void:
	var belt := hall.lane.ball_return
	var scored := belt.ball
	var rack := scored.global_position
	assert_false(belt.feed_spare(1))
	assert_true(belt.feed_spare(2))
	assert_true(belt.feed_spare(4))
	assert_false(belt.feed_spare(3), "shared gate already in use")
	var first := belt._spares[1].ball
	var second := belt._spares[3].ball
	assert_ne(first, second)
	assert_ne(first, scored)
	var watcher := ReturnWatcher.new()
	watcher.bodies.assign([first, second])
	hall.add_child(watcher)
	# Include the 3.4 s door lock, coast along 20 m of rods and braking.
	assert_true(await wait_until(func() -> bool: return belt._spares.is_empty(), 18.0))
	await wait_physics_frames(60)
	assert_gt(watcher.ticks, 0)
	assert_eq(watcher.writes, 0)
	assert_eq(watcher.freezes, 0)
	for i: int in 2:
		var body: BowlingBall = [first, second][i]
		var channel := belt.channels[i]
		var service := controller.service_for(channel.first)
		_assert_on_rails(body, channel)
		assert_true(service.manages(body))
		assert_eq(service.pickup_refusal(body), "")
		assert_almost_eq(body.global_position.x, channel.axis_x, 0.0001)
		assert_gt(body.global_position.z, channel.track.lift[-1].z)
		assert_gt(body.global_position.distance_to(rack), BowlingBall.DIAMETER_M)
	assert_false(belt.feed_spare(2), "keep one reachable slot for the scoring ball")
	assert_eq(scored.global_position, rack)
	assert_true(belt.on_rack)
	assert_eq(controller.deliveries.size(), 0)


func test_even_cushion_keeps_its_handed_mount_through_the_impact_stroke() -> void:
	var odd := controller.machine_view(3)
	var even := controller.machine_view(4)
	var part := &"ball_return.ball_cushion"
	var motion := &"absorb_impact"
	var left := odd._rig_node(part)
	var right := even._rig_node(part)
	assert_true(odd.driver.clips_of_motion(part, motion).is_empty())
	assert_true(even.driver.clips_of_motion(part, motion).is_empty())
	var pair := hall.lane.ball_return.channels[1]
	var rest := left.global_basis
	pair.cushion_hit(0, 25.0, left.global_position + Vector3.DOWN * 0.65)
	pair.cushion_hit(1, 25.0, right.global_position + Vector3.DOWN * 0.65)
	var peak := 0.0
	for tick: int in 65:
		await get_tree().physics_frame
		peak = maxf(peak, pair._shock[0].x)
		assert_true((Basis.FLIP_X * left.global_basis).is_equal_approx(right.global_basis))
		assert_almost_eq((left.global_position.x + right.global_position.x) * 0.5, 4.45, 0.0001)
	assert_gt(peak, 0.01)
	assert_true(left.global_basis.is_equal_approx(rest))


func test_lane_02_house_ball_can_block_the_shared_belt_while_01_stays_on_rack() -> void:
	profile.rows["01/02"]["JAM"] = {"enabled": true, "percent": 100.0}
	controller.configure_probabilities(profile, 983)
	var belt := hall.lane.ball_return
	var scored := belt.ball.global_position
	assert_true(belt.feed_spare(2))
	var incoming := belt._spares[1].ball
	var detector := controller.service_for(1)
	assert_true(await wait_until(detector.blocked, 8.0))
	assert_true(detector.lodged(incoming))
	assert_eq(detector._pending.size(), 1)
	assert_false(belt.feed_spare(2))
	assert_true(belt.on_rack)
	assert_eq(belt.ball.global_position, scored)
	assert_eq(controller.machine(1).probabilities.history.size(), 1)
	assert_eq(controller.machine(2).probabilities.history.size(), 0)
	assert_true(controller.pair.link.blocked())
	assert_false(controller.pair.link.thermal_open())
	assert_false(controller.second_pair.link.blocked())
	assert_eq(controller.machine(1).displayed_code(), "")
	controller.advance_clock(AcceleratorLink.STALL_TRIP_MS / 1000.0 + 0.05)
	assert_true(controller.pair.link.thermal_open())
	assert_eq(controller.machine(1).displayed_code(), "")
	assert_eq(controller.machine(1).state(), &"running")
	assert_false(controller.machine(1).trouble_light)
	assert_eq(controller.machine(2).displayed_code(), "BA")
	assert_eq(controller.machine(2).state(), &"stopped_fault")
	assert_true(controller.machine(2).trouble_light)
	assert_eq(detector.owner_number(), 2)
	assert_true(belt.accelerator_failed(), "the one physical accelerator still waits for repair")
	await wait_physics_frames(2)
	var lights := CenterBuilding.find(get_tree()).pin_lights
	assert_true(lights[0].visible)
	assert_false(lights[1].visible)
	assert_eq(controller.machine(3).displayed_code(), "")


func test_scored_delivery_waits_for_other_side_to_clear_the_track() -> void:
	var belt := hall.lane.ball_return
	var pair := belt.channels[0]
	assert_true(belt.feed_spare(2))
	var other := belt._spares[1]
	# A scored ball reaches the pit while the opposite gate is admitting
	# its delivery. The door can close before the track itself is clear.
	assert_true(await wait_until(func() -> bool: return pair.active_side == 1, 5.0))
	belt.take()
	belt.ball.global_position = Vector3(0.0, -0.2, pair.head_z - 1.48)
	belt._catch()
	var watcher := ReturnWatcher.new()
	watcher.bodies.assign([belt.ball, other.ball])
	hall.add_child(watcher)
	assert_false(belt.feed_spare(2))
	assert_true(await wait_until(func() -> bool: return other._at_drum and pair.active_side == -1, 3.0))
	assert_lt(other._travel, other._track_distance)
	# The ball rolls on and leans on the closed panel. The interlock
	# must keep the entire sphere outside it.
	var panel := pair.doors[0].global_position
	assert_false(pair.admit(0))
	# The hinge closing and the ball settling against the panel are
	# independent. Check the lock throughout that approach.
	var entry := pair.door_entry(0)
	var closest := INF
	for tick: int in Engine.physics_ticks_per_second * 2:
		if other._travel >= other._track_distance:
			break
		assert_eq(pair._open[0], 0.0)
		assert_false(belt.ball.freeze)
		closest = minf(closest, panel.x - belt.ball.global_position.x - BowlingBall.RADIUS_M)
		if pair.door_gap(belt.ball.global_position) < 0.003:
			break
		await get_tree().physics_frame
	assert_gte(closest, 0.0)
	assert_lt(other._travel, other._track_distance)
	var gap := panel.x - belt.ball.global_position.x - BowlingBall.RADIUS_M
	assert_between(gap, 0.0, BowlingBall.RADIUS_M)
	assert_lt(pair.door_gap(belt.ball.global_position), 0.003)
	assert_between(belt.ball.global_position.z - entry.z, -0.045, 0.070, "at the panel")
	assert_false(belt.ball.freeze)
	assert_eq(pair._open[0], 0.0)
	assert_false(pair.admit(0))
	assert_true(await wait_until(func() -> bool: return pair.active_side == 0, 2.0))
	assert_gt(other._travel, other._track_distance)
	assert_true(await wait_until(func() -> bool: return belt.on_rack, 15.0))
	assert_false(belt.pair_moving(1))
	await wait_physics_frames(60)
	assert_eq(watcher.writes, 0)
	assert_eq(watcher.freezes, 0)
	_assert_on_rails(belt.ball, pair)


## Loading restores the instant of the trip. After that the wheel and
## rods must slow the body normally while the AS lead is disconnected.
func _check_reload(body: BowlingBall, pose: Transform3D, velocity: Vector3, spin: Vector3) -> void:
	assert_true(body.global_transform.is_equal_approx(pose))
	assert_almost_eq(body.linear_velocity, velocity, Vector3.ONE * 0.0001)
	assert_almost_eq(body.angular_velocity, spin, Vector3.ONE * 0.0001)
	await wait_physics_frames(8)
	assert_false(body.freeze)
	assert_gt(body.global_position.z, pose.origin.z, "A rolling ball retains momentum through the trip")
	assert_lt(body.global_position.distance_to(pose.origin), velocity.length() * 9.0 / Engine.physics_ticks_per_second)
	assert_lt(body.linear_velocity.length(), velocity.length())


func test_even_deliveries_with_odd_controllers_at_stop_can_be_serviced_after_reload() -> void:
	profile.rows["01/02"]["JAM"] = {"enabled": true, "percent": 100.0}
	profile.rows["03/04"]["BA"] = {"enabled": true, "percent": 100.0}
	controller.configure_probabilities(profile, 535)
	var belt := hall.lane.ball_return
	var jam := controller.service_for(1)
	for first: int in [1, 3]:
		controller.machine_input(first, &"stop_run_changed", {"run": false})
		assert_eq(controller.machine(first).state(), &"stopped_by_operator")
		assert_true(controller.machine_pair(first).link.energized())
		assert_true(belt.feed_spare(first + 1))
	var jammed_body := belt._spares[1].ball
	var held_body := belt._spares[3].ball
	assert_true(await wait_until(func() -> bool: return jam.blocked() and controller.machine(4).displayed_code() == "BA", 8.0))
	assert_true(jam.lodged(jammed_body))
	assert_false(controller.pair.link.thermal_open())
	assert_false(controller.service_for(3).blocked())
	assert_not_null(controller.machine_view(3).code_visuals.unplugged_plug())
	assert_true(belt.guides(held_body))
	var held_pose := held_body.global_transform
	var velocity := held_body.linear_velocity
	var spin := held_body.angular_velocity
	assert_eq(controller.machine(3).probabilities.history.size(), 1)
	if controller.machine(3).probabilities.history.is_empty():
		return
	assert_eq(controller.machine(3).probabilities.history.front().detected_code, "BA")
	assert_eq(controller.machine(4).probabilities.history.size(), 0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(controller.to_save()))
	assert_true(controller.load_save(save))
	assert_true(belt._spares.has(3))
	if not belt._spares.has(3):
		return
	await _check_reload(belt._spares[3].ball, held_pose, velocity, spin)
	assert_true(jam.blocked())
	assert_true(belt.pair_moving(3))
	if not belt.pair_moving(3):
		return
	assert_eq(controller.machine(3).probabilities.history.size(), 1, "a reload must not sample the AS connector twice")
	# A disconnected AS lead holds an otherwise free delivery on the track.
	var result := controller.interact(&"ball_accelerator.as_cable@3", &"connect")
	assert_true(result.validated, result.reason)
	assert_null(controller.machine_view(3).code_visuals.unplugged_plug())
	controller.machine_input(4, &"stop_run_changed", {"run": false})
	controller.advance_clock(5.1)
	controller.machine_input(4, &"stop_run_changed", {"run": true})
	assert_false(controller.machine_view(4).elevator.is_turning())
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, 4)), "")
	assert_eq(controller.machine(4).state(), &"running")
	assert_true(await wait_until(func() -> bool: return not belt.pair_moving(3), 15.0))
	controller.machine_input(3, &"stop_run_changed", {"run": true})
	assert_false(controller.machine(3).probabilities.history.front().resolved)
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, 3)), "")
	assert_true(controller.machine(3).probabilities.history.front().resolved)
	assert_eq(controller.machine(2).displayed_code(), "BA")
	assert_eq(controller.machine(1).probabilities.history.front().detected_code, "BA")
	assert_true(jam.blocked())
	assert_true(belt.on_rack)
	assert_eq(controller.deliveries.size(), 0)


func test_as_disconnect_keeps_the_scored_ball_at_its_drum_across_reload() -> void:
	profile.rows["01/02"]["BA"] = {"enabled": true, "percent": 100.0}
	controller.configure_probabilities(profile, 103)
	var belt := hall.lane.ball_return
	var scored := belt.ball
	belt.take()
	scored.global_position = Vector3(0.0, -0.2, belt.channels[0].head_z - 1.48)
	belt._catch()
	assert_true(await wait_until(func() -> bool: return controller.machine(1).displayed_code() == "BA", 6.0))
	var waiting_pose := scored.global_transform
	var velocity := scored.linear_velocity
	var spin := scored.angular_velocity
	var save: Dictionary = JSON.parse_string(JSON.stringify(controller.to_save()))
	assert_true(controller.load_save(save))
	await _check_reload(scored, waiting_pose, velocity, spin)
	assert_same(belt.ball, scored)
	assert_false(belt.on_rack)
	assert_true(belt.guides(scored))
	assert_false(controller.service_for(1).blocked())
	assert_false(belt.feed_spare(2))
	assert_eq(controller.machine(1).probabilities.history.size(), 1)
	assert_eq(controller.deliveries.size(), 0)
