extends GutTest
## Tests on the installed extension and the mounted return. The game still
## supports an explicit fallback and a source checkout without the library.

const Station := preload("res://scripts/interaction/field_station.gd")
const Circuit := Station.Circuit
const Meter := Station.Meter

var _native: RefCounted
var _center: BowlingCenter
var _mode: StringName
var _level: StringName
var _seed: int


func before_each() -> void:
	_native = GsPhysics.create(&"GsReturn")
	if OS.get_environment("BOWLINGSIM_NATIVE") == "0" or OS.get_environment("BOWLINGSIM_CPP") == "0":
		assert_null(_native)
	else:
		assert_not_null(_native, "normal runs must exercise the compiled return")
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed


func after_each() -> void:
	Input.action_release(&"crouch")
	Input.action_release(&"move_forward")
	Input.action_release(&"move_back")
	if _center != null:
		_center = null
		await wait_physics_frames(1)
		ComponentRegistry.clear()
		Config.set_game_mode(_mode)
		Config.set_assistance_level(_level)
		Config.rng_seed = _seed
	_native = null


func _mount() -> void:
	Config.set_game_mode(Config.MODE_SANDBOX)
	ComponentRegistry.clear()
	_center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(_center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(_center.session.start(Config.MODE_SANDBOX, &"beginner", 658), "")
	_center.lane.controller.clock_running = false
	await wait_physics_frames(4)


func test_guided_contact_and_weight() -> void:
	if _native == null:
		return
	var result: Vector2 = _native.impact(1.4, 0.8, 4.0, 7.0, 1.0, 1.0)
	assert_almost_eq(4.0 * result.x + 7.0 * result.y, 4.0 * 1.4 + 7.0 * 0.8, 0.00001)
	assert_lt(4.0 * result.x ** 2 + 7.0 * result.y ** 2, 4.0 * 1.4 ** 2 + 7.0 * 0.8 ** 2)
	assert_true(_native.approaching(Vector3.ZERO, Vector3.RIGHT, Vector3.RIGHT * 0.3, 0.22))
	assert_false(_native.approaching(Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT * 0.2, 0.22))
	var start: Vector4 = _native.drum_step(1.0 / 120, true, false)
	var run: Vector4 = _native.drum_step(0.6, true, false)
	assert_gt(start.z, run.z)
	var r := BowlingBall.RADIUS_M
	var light: Vector2 = _native.guide_step(0.1, 0.0, 3.0, r, 1.2 * r * r, 0.0, 0.0, BallReturn.Section.ACCELERATOR)
	var heavy: Vector2 = _native.guide_step(0.1, 0.0, 7.0, r, 2.8 * r * r, 0.0, 0.0, BallReturn.Section.ACCELERATOR)
	var clear: Vector2 = _native.guide_step(0.1, 0.0, 3.0, r, 1.2 * r * r, 0.0, 0.005, BallReturn.Section.ACCELERATOR)
	assert_gt(light.y, heavy.y)
	assert_gt(heavy.y, 0.0)
	assert_eq(clear, Vector2.ZERO)
	var loaded: Vector4 = _native.drum_step(0.05, true, false)
	assert_lt(loaded.w, run.w)
	assert_gt(loaded.y, run.y)
	var stall: Vector4 = _native.drum_step(0.1, true, true)
	assert_eq(stall.w, 0.0)
	assert_gt(stall.z, loaded.z)


func test_drums_and_as_share_one_link_per_pair() -> void:
	if _native == null:
		return
	await _mount()
	var lane := _center.lane.controller
	var feed := _center.lane.ball_return
	var drive := lane.machine_pair(2).link
	var neighbor := lane.machine_pair(4).link
	assert_same(drive.drum, feed.channels[0].solver)
	assert_ne(drive.drum, neighbor.drum)
	await wait_physics_frames(50)
	assert_gt(drive.drum_rpm, 500.0)
	assert_eq(neighbor.drum_rpm, drive.drum_rpm)
	var previous := drive.drum_current
	assert_true(feed.feed_spare(2))
	assert_true(await wait_until(func() -> bool: return drive.grip_n > 1.0, 6.0))
	assert_gt(drive.compression_m, 0.0)
	assert_eq(neighbor.grip_n, 0.0)
	lane.block_return(3, "pin", false)
	lane.advance_clock(6.0)
	assert_false(neighbor.blocked())
	assert_false(neighbor.thermal_open())
	assert_true(feed.feed_spare(4))
	assert_true(await wait_until(func() -> bool: return neighbor.blocked(), 6.0))
	await wait_physics_frames(2)
	assert_eq(neighbor.belt_speed, 0.0)
	assert_gt(neighbor.drum_current, previous)
	assert_gt(drive.belt_speed, 0.0)
	lane.advance_clock(3.999)
	assert_false(neighbor.thermal_open())
	lane.advance_clock(0.001)
	assert_true(neighbor.thermal_open())
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	await wait_physics_frames(2)
	assert_eq(neighbor.drum_current, 0.0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	var bad := save.duplicate(true)
	bad.accelerator.rim_speed = -1.0
	assert_ne(LaneController.check_save_shape(bad), "")
	var speed := drive.belt_speed
	assert_true(lane.load_save(save))
	assert_almost_eq(lane.pair.link.belt_speed, speed, 0.001)
	assert_true(lane.second_pair.link.thermal_open())


func test_pin_below_the_track_does_not_trip_a_ball_that_clears_it() -> void:
	await _mount()
	var lane := _center.lane.controller
	var feed := _center.lane.ball_return
	var service := lane.service_for(1)
	var pin := StuckObject.build_debris("pin")
	_center.lane.add_child(pin)
	pin.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5),
			service._drum + Vector3(0.105, -0.15, 1.35))
	pin.gravity_scale = 0.0
	pin.collision_mask = 0
	await wait_physics_frames(65)
	assert_same(service._wedged, pin)
	assert_true(feed.feed_spare(2))
	var ball := (feed._spares[1] as BallReturn).ball
	var last := ball.global_position
	var previous := ball.global_basis
	var largest := 0.0
	var roll := 0.0
	var nearest := INF
	for tick: int in 16 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		largest = maxf(largest, ball.global_position.distance_to(last))
		roll += previous.get_rotation_quaternion().angle_to(ball.global_basis.get_rotation_quaternion())
		nearest = minf(nearest, service.pin_clearance(ball.global_position))
		last = ball.global_position
		previous = ball.global_basis
		if not feed.guides(ball):
			break
	assert_false(feed.guides(ball))
	assert_gt(ball.global_position.z, feed.channels[0].track.lift[-1].z)
	assert_lt(largest, 0.05, "no jumps from pit to rack at 120 Hz")
	assert_gt(roll, 30 * TAU)
	assert_between(nearest, 0.0, 0.05)
	assert_same(service._wedged, pin)
	lane.advance_clock(5.0)
	assert_false(lane.pair.link.blocked())
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))


func test_deep_pin_catches_partner_ball_at_its_actual_depth_and_restores_contact() -> void:
	await _mount()
	var lane := _center.lane.controller
	var feed := _center.lane.ball_return
	var service := lane.service_for(3)
	var pin := StuckObject.build_debris("pin")
	_center.lane.add_child(pin)
	var at := service._drum + Vector3.BACK * 1.35
	pin.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), at)
	pin.gravity_scale = 0.0
	pin.collision_mask = 0
	await wait_physics_frames(65)
	assert_same(service._wedged, pin)
	lane.advance_clock(5.0)
	assert_false(lane.second_pair.link.blocked())
	assert_true(feed.feed_spare(4))
	var trip := feed._spares[3] as BallReturn
	assert_true(await wait_until(func() -> bool: return lane.second_pair.link.blocked(), 7.0))
	var impact := trip.ball.global_position
	assert_gt(impact.z, service._drum.z + 1.0)
	assert_lt(absf(service.pin_clearance(impact)), 0.002)
	var velocity := trip.ball.linear_velocity
	var spin := trip.ball.angular_velocity
	lane.advance_clock(2.0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	assert_true(lane.load_save(save))
	var stopped := feed.stopped_transit(3)
	assert_not_null(stopped)
	if stopped == null:
		return
	assert_almost_eq(stopped.ball.global_position, impact, Vector3.ONE * 0.0002)
	assert_almost_eq(stopped.ball.linear_velocity, velocity, Vector3.ONE * 0.0001)
	assert_almost_eq(stopped.ball.angular_velocity, spin, Vector3.ONE * 0.0001)
	# Check the restored contact again after Jolt has resolved the load.
	await wait_physics_frames(2)
	assert_false(stopped.ball.freeze)
	assert_lt(absf(service.pin_clearance(stopped.ball.global_position)), 0.002)
	assert_lt(stopped.ball.global_position.z, service.stuck_pin().global_position.z)
	assert_same(service.door_target(), stopped.ball, "the deep contact ball blocks access to the pin")
	lane.advance_clock(1.999)
	assert_false(lane.second_pair.link.thermal_open())
	lane.advance_clock(0.001)
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))


func test_comb_pressure_releases_a_bridge_without_swinging_for_a_single_impact() -> void:
	var pair := PairReturn.new()
	var dt := 1.0 / Engine.physics_ticks_per_second
	# An impact lasting 50 ms at the axle force limit must not open the board.
	for tick: int in 6:
		assert_eq(pair._relief_impulse(0, 105.0, dt), 0.0)
	# A pin braced against the comb can load the guide at 84 N through
	# the lower bend. Let the board yield while the pin is still there.
	var hinge := Vector2.ZERO
	for tick: int in 96:
		var impulse := pair._relief_impulse(1, 84.0, dt)
		hinge = PairReturn.cushion_step(hinge, -impulse, dt, _native)
		assert_eq(pair._relief_impulse(0, 0.0, dt), 0.0)
	assert_lt(hinge.x, -0.005, "The loaded cushion must yield within the lower bend")
	assert_gte(hinge.x, -deg_to_rad(4.001))
	for tick: int in 144:
		hinge = PairReturn.cushion_step(hinge, -pair._relief_impulse(1, 0.0, dt), dt, _native)
	assert_true(hinge.is_zero_approx(), "The spring returns the unloaded board to its seat")


func test_cushion_reacts_to_actual_impact_and_relaxes() -> void:
	if _native == null:
		return
	await _mount()
	var pair := _center.lane.ball_return.channels[0]
	var ball := _center.lane.ball
	_center.lane.ball_return.take()
	# Measured in the mounted scene. A rearward throw into the board
	# must move its collision body before the normal 0.8 s pit handoff.
	var box := ComponentRegistry.world_aabb(&"ball_return.ball_cushion")
	ball.launch(Vector3(box.get_center().x, 0.065, box.end.z + 0.35), Vector3.FORWARD * 5.0, Vector3.ZERO)
	var peak := 0.0
	var rest := pair._cushions[0].basis
	for i in 45:
		await wait_physics_frames(1)
		peak = maxf(peak, pair._shock[0].x)
		assert_eq(pair._shock[1], Vector2.ZERO)
	assert_gt(peak, 0.001, "the Jolt contact drives the native pivot")
	assert_lte(peak, deg_to_rad(4.001))
	await wait_physics_frames(80)
	assert_true(pair._cushions[0].basis.is_equal_approx(rest))


func test_pin_trapped_at_drum_preserves_deck_and_hand_inventory() -> void:
	await _mount()
	var lane := _center.lane.controller
	var detector := lane.accelerator
	var pin := _center.lane.deck.free_distributor_pin()
	_center.lane.deck.take_carried_pin(pin)
	var axis := Basis(Vector3.UP, 0.23) * Basis(Vector3.RIGHT, PI * 0.5)
	var seat := detector._drum + Vector3.DOWN * 0.015
	pin.release_at(Transform3D(axis, seat - axis.y * Pin.HEIGHT_M * 0.5))
	var caught: bool = await wait_until(func() -> bool: return detector.stuck_pin() != null, 3.0)
	assert_true(caught, "the actual body should lodge at the common belt (%s)" % pin.global_position)
	if not caught:
		return
	assert_same(detector._wedged, pin)
	assert_false(lane.pair.link.blocked())
	assert_false(lane.pair.link.thermal_open())
	# A small knock just as the machine is saved must survive the load.
	pin.apply_central_impulse(Vector3.BACK * 0.015)
	pin.apply_torque_impulse(Vector3.UP * 0.0002)
	var before := pin.global_transform
	var speed := pin.linear_velocity
	var spin := pin.angular_velocity
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	assert_true(lane.load_save(save))
	var restored := detector._wedged as Pin
	assert_not_null(restored)
	if restored == null:
		return
	assert_true(restored.global_transform.is_equal_approx(before))
	assert_same(restored.get_parent(), _center.lane.deck)
	assert_false(restored.freeze)
	assert_almost_eq(restored.linear_velocity, speed, Vector3.ONE * 0.0001)
	assert_almost_eq(restored.angular_velocity, spin, Vector3.ONE * 0.0001)
	lane.advance_clock(10.0)
	assert_false(lane.pair.link.blocked())
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	var feed := _center.lane.ball_return
	assert_true(feed.feed_spare(2))
	var ball := (feed._spares[1] as BallReturn).ball
	assert_true(await wait_until(func() -> bool: return lane.pair.link.blocked(), 6.0))
	var impact := ball.global_position
	assert_lt(absf(detector.pin_clearance(impact)), 0.002)
	await wait_physics_frames(45)
	assert_false(ball.freeze)
	assert_lt(ball.global_position.distance_to(impact), 0.015, "the ball settles against the pin")
	assert_true(lane.pair.link.blocked())
	lane.advance_clock(3.999)
	assert_false(lane.pair.link.thermal_open())
	lane.advance_clock(0.001)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	_center.controls.set_stop_run(false)
	_center.controls.set_partner_stop_run(false)
	var player := PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), 1)
	assert_eq(ladder.place_at(Vector3(-0.7, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(ladder.center_x(), ladder.base_y + 0.02, -21.05)
	player.velocity = Vector3.ZERO
	player.set_look(PI, -0.6)
	Input.action_press(&"crouch")
	await wait_physics_frames(55)
	# The incoming ball is still in lane 02's opening. Take over that
	# panel without swinging the opposite one through it.
	assert_false(detector.toggle_door({"position": detector.door_aim(0)}).is_empty())
	assert_eq(detector.toggle_door({"position": detector.door_aim(1)}), "")
	await wait_physics_frames(40)
	assert_true(player.can_inspect_return(detector))
	player.inspect_return(detector)
	await wait_physics_frames(58)
	Input.action_press(&"move_forward")
	await wait_physics_frames(35)
	Input.action_release(&"move_forward")
	var interaction := InteractionSystem.find(get_tree())
	assert_lt(ball.global_position.z, detector.stuck_pin().global_position.z)
	assert_same(detector.door_target(), ball)
	assert_string_contains(detector.action_refusal(AcceleratorJam.Action.PULL_PIN).to_lower(), "ball")
	interaction.activate_by_player(interaction.pick_from_camera())
	var hand := HandGrab.find(get_tree())
	assert_same(hand.held, ball)
	assert_same(detector._wedged, restored)
	if hand.held != ball:
		return
	var grip := hand.drag_for(ball)
	assert_not_null(grip)
	for motion: Vector2 in [Vector2.DOWN * 500, Vector2.LEFT * 800]:
		var move := InputEventMouseMotion.new()
		move.relative = motion
		move.screen_relative = motion
		move.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(move)
		assert_false(ball.freeze)
		if motion.y > 0.0:
			assert_true(await wait_until(grip.at_door, 2.0, "the ball reaches the open door"))
		else:
			assert_true(await wait_until(func() -> bool:
				return grip.clear_of_channel() and ball.linear_velocity.length() < 0.2, 2.0, "the ball clears the lip onto the belt"))
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	get_viewport().push_input(release)
	await wait_physics_frames(10)
	assert_false(hand.is_holding())
	assert_false(feed.guides(ball))
	assert_same(detector.door_target(), detector.stuck_pin())
	interaction.activate_by_player(interaction.pick_from_camera())
	await wait_physics_frames(22)
	assert_same(HandGrab.find(get_tree()).held, restored)
	assert_null(detector.stuck_pin())
	assert_false(lane.pair.link.blocked())
	# A crosswise pin can catch on either rear upright during the withdrawal.
	Input.action_press(&"move_back")
	await wait_physics_frames(100)
	Input.action_release(&"move_back")
	await wait_physics_frames(40)
	assert_same(HandGrab.find(get_tree()).held, restored)
	assert_lt(restored.global_position.z, detector.inspection_rim().z - Pin.HEIGHT_M)


func test_dropped_tool_lodges_then_leaves_the_far_pair() -> void:
	await _mount()
	var lane := _center.lane.controller
	var detector := lane.service_for(3)
	var tool := StuckObject.build_debris("tool")
	_center.lane.add_child(tool)
	tool.global_transform = Transform3D(Basis(Vector3.UP, 0.90), detector._drum + Vector3.BACK * 0.32)
	var caught: bool = await wait_until(func() -> bool: return detector.stuck_pin() != null, 3.0)
	assert_true(caught, "an actual loose tool between the rollers should jam (%s)" % tool.global_position)
	if not caught:
		return
	assert_same(detector._wedged, tool)
	assert_eq(detector.object_name(), "tool")
	assert_true(lane.second_pair.link.blocked())
	assert_false(lane.pair.link.blocked())
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(3)
	var restored := detector._wedged
	assert_true(is_instance_valid(restored))
	assert_eq(PlayerController.find(get_tree()).set_role(PlayerController.ROLE_MECHANIC), "")
	for number: int in [3, 4]:
		assert_eq(_center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)), "")
	var interaction := InteractionSystem.find(get_tree())
	assert_true(interaction.select(ComponentRegistry.mounted_id(AcceleratorJam.ASSEMBLY, 3)))
	var result := interaction.perform(AcceleratorJam.CLEAR)
	assert_true(result.allowed, result.reason)
	assert_same(HandGrab.find(get_tree()).held, restored)
	assert_null(detector.stuck_pin())
	assert_false(lane.second_pair.link.blocked())


func test_local_door_plug_controls_actual_lock_and_meter_but_cannot_override_other_leaf() -> void:
	await _mount()
	var lane := _center.lane.controller
	var feed := _center.lane.ball_return
	var channel := feed.channels[1]
	var mounted := ComponentRegistry.mounted_id(Circuit.DOOR, 4)
	var plug := lane.machine_view(4).code_visuals.connector(Circuit.DOOR).plug
	var seated := plug.global_position
	var player := PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var hands := InteractionSystem.find(get_tree())
	var ladder := RearLadder.for_gap(get_tree(), 3)
	assert_eq(ladder.place_at(Vector3(-0.7, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(ladder.center_x(), ladder.base_y + 0.02, -20.82)
	player.velocity = Vector3.ZERO
	player.set_look(PI, -0.1)
	Input.action_press(&"crouch")
	await wait_physics_frames(55)
	var eye := player.eye.global_position
	assert_almost_eq(seated.x - channel.axis_x, 0.061, 0.001)
	assert_eq(hands.pick(eye, seated - eye).get("component_id"), mounted)
	assert_true(hands.select(mounted))
	var station := Station.new(hands, mounted)
	assert_eq(station.number, 4)
	assert_eq(station.id, Circuit.DOOR)
	assert_eq(station.access(), "")
	assert_eq(station.circuit.wire_id(Circuit.DOOR), Circuit.DOOR_CABLE)
	assert_eq(Station.target(ComponentRegistry.mounted_id(Circuit.DOOR_CABLE, 4)), Circuit.DOOR)
	var meter := station.meter
	var rest := channel.bolts[1].position.y
	channel.detect(1)
	channel.advance(0.2, true)
	assert_almost_eq(channel.bolts[1].position.y, rest - PairReturn.LOCK_TRAVEL, 0.00001)
	assert_eq(plug.global_position, seated, "the bolt moves, the socket stays on its frame")
	assert_false(channel.admit(1))
	assert_eq(channel.active_side, -1)
	meter.sample(lane, 4, Circuit.DOOR)
	assert_eq(meter.fuse, "CPU F5")
	assert_gt(meter.potential(Meter.DEVICE), 25.0)
	assert_ne(station.apply("unplug"), "")
	var key := ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 4)
	assert_eq(_center.controls.operate(key), "")
	assert_eq(station.apply("unplug"), "")
	assert_true(plug.is_visible_in_tree())
	assert_ne(plug.global_position, seated)
	assert_eq(hands.pick(eye, plug.global_position - eye).get("component_id"), mounted)
	assert_false(lane.machine_view(3).code_visuals.connector(Circuit.DOOR).detached)
	meter.sample(lane, 4, Circuit.DOOR)
	assert_eq(meter.reading(Meter.CONTINUITY, Meter.LEAD, Meter.DEVICE), "OL")
	assert_eq(meter.reading(Meter.OHMS, Meter.DEVICE, Meter.COMMON), "12.00 Ω")
	assert_eq(_center.controls.operate(key), "")
	assert_true(lane.request_restart(4))
	assert_true(feed.feed_spare(4))
	meter.sample(lane, 4, Circuit.DOOR)
	assert_eq(meter.potential(Meter.LEAD), 26.0)
	assert_eq(meter.potential(Meter.DEVICE), 0.0)
	channel.advance(0.02, true)
	assert_false(channel.admit(1), "the retracting bolt is still in the way")
	assert_eq(channel.active_side, -1)
	# A sphere rolling downhill on the moving band needs time to reach
	# the door. Check that it passes while the lock is still commanded.
	assert_true(await wait_until(func() -> bool:
		return feed._spares[3]._travel > feed._spares[3]._door_distance, PairReturn.LOCK_SECONDS - 0.1))
	assert_gt(channel._timers[1], 0.0, "entry preceded the normal lock timeout")
	assert_almost_eq(channel.bolts[1].position.y, rest, 0.00001)
	assert_lt(feed._spares[3].ball.global_position.distance_to(channel.door_entry(1)), 1.3)
	assert_gt(feed._spares[3]._travel, feed._spares[3]._door_distance, "lost lock permits early entry")
	assert_false(channel.admit(0), "the opposite leaf remains interlocked")
	assert_false(feed.pair_stopped(3))


func test_door_short_trips_only_on_demand_and_replays_the_common_fuse() -> void:
	await _mount()
	var lane := _center.lane.controller
	var channel := _center.lane.ball_return.channels[1]
	var meter := Meter.new()
	var circuit := lane.machine(3).service
	lane.machine_input(3, Circuit.EVENT, {"id": String(Circuit.DOOR), "action": "short_coil"})
	assert_eq(lane.machine(3).last_event_error, "")
	meter.sample(lane, 3, Circuit.DOOR)
	assert_eq(meter.fuse, "CPU F6")
	assert_eq(meter.volts, 0.0)
	assert_false(circuit.fuse_open(Circuit.DOOR))
	channel.detect(0)
	await wait_physics_frames(3)
	assert_true(circuit.fuse_open(Circuit.DOOR))
	assert_true(circuit.fuse_open(Circuit.SHARK))
	assert_true(circuit.fuse_open(Circuit.HOLDER_COILS[9]))
	assert_false(circuit.fuse_open(Circuit.HOLDER_COILS[8]))
	assert_false(lane.machine(4).service.fuse_open(Circuit.DOOR))
	assert_false(lane.machine(1).service.fuse_open(Circuit.DOOR))
	meter.sample(lane, 3, Circuit.DOOR)
	assert_eq(meter.potential(Meter.SUPPLY), 26.0)
	assert_eq(meter.potential(Meter.PROTECTED), 0.0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	circuit = lane.machine(3).service
	assert_true(circuit.fuse_open(Circuit.SHARK))
	assert_true(circuit.has_defect(Circuit.DOOR, "short_coil"))
	assert_eq(_center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 3)), "")
	lane.machine_input(3, Circuit.EVENT, {"id": String(Circuit.HOLDER_COILS[9]), "action": "new_fuse"})
	assert_false(circuit.fuse_open(Circuit.DOOR))
	assert_true(circuit.has_defect(Circuit.DOOR, "short_coil"))
