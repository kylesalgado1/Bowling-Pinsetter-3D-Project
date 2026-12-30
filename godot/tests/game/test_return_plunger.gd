extends GutTest
## The mechanic must be able to reach the actual floor tool and operate it
## at the player side of either pair, using the normal aim ray.
const MAIN := "res://scenes/bowling_center/main.tscn"
const Plunger := preload("res://scripts/interaction/return_plunger.gd")
var hall: BowlingCenter
var hand: HandGrab
var player: PlayerController
var interaction: InteractionSystem
var before: Array


func before_each() -> void:
	TestPhysicsWorld.renew(self)
	before = [Config.game_mode, Config.assistance_level]
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	hall = (load(MAIN) as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hand = hall.services.hand
	player = hall.services.player
	interaction = hall.services.interaction
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])


func _aim(at: Vector3) -> void:
	var delta := at - player.eye.global_position
	player.set_look(atan2(-delta.x, -delta.z), atan2(delta.y, Vector2(delta.x, delta.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


func _interact() -> void:
	var event := InputEventAction.new()
	event.action = &"interact"
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	event.pressed = false
	Input.parse_input_event(event)
	await wait_process_frames(2)


func _prompt() -> String:
	return (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).crosshair_view().prompt


func _grip(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(event)
	await wait_physics_frames(2)


func _stroke(pixels: float) -> void:
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2.DOWN * pixels
	motion.screen_relative = motion.relative
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(motion)
	await wait_physics_frames(2)


func _push() -> void:
	await _grip(true)
	await _stroke(-300.0)


func _pull() -> void:
	await _stroke(1200.0)
	await _grip(false)
	await wait_physics_frames(54)


func test_tool_is_by_the_bowler_and_never_on_the_accelerator() -> void:
	for channel: PairReturn in hall.lane.ball_return.channels:
		assert_false(hall.lane.controller.service_for(channel.first).has_node("ReturnPlunger"))
		var tool := channel.track.find_child("ReturnPlunger", true, false) as Plunger
		assert_not_null(tool, "the plunger belongs beside the rack")
		if tool != null:
			assert_lt(tool.global_position.distance_to(channel.track.seat), 1.1)
			assert_almost_eq(tool.global_position.y, Plunger.LENGTH, 0.01)


func _take_tool(channel: PairReturn) -> Plunger:
	var tool := channel.floor_service.get_node("ReturnPlunger") as Plunger
	var grip := tool.carry_grip_point()
	player.global_position = Vector3(grip.x - 0.49, 0.02, grip.z - 0.62)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(12)
	await _aim(grip)
	assert_eq(HandGrab.item_name(interaction.pick_from_camera()), "ball return plunger")
	await _interact()
	assert_same(hand.held, tool)
	return tool


func _at_hatch(channel: PairReturn) -> void:
	player.global_position = channel.track.hatch_center + Vector3(0.0, 0.02, -0.69)
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(55)
	await _aim(channel.track.hatch_center)
	assert_string_contains(_prompt(), "Open floor hatch")
	await _interact()
	assert_false(channel.track.hatch_open())
	await wait_physics_frames(85)
	assert_true(channel.track.hatch_open())


func test_house_ball_and_pin_at_the_floor_hatch_are_manual(first: Variant = use_parameters([1, 3])) -> void:
	var feed := hall.lane.ball_return
	var channel := feed.channels[(int(first) - 1) / 2]
	var floor_run := channel.floor_service
	var debris := StuckObject.build_debris("pin")
	hall.add_child(debris)
	debris.global_transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0), floor_run.hatch_center + Vector3(0, -0.23, 0.17))
	await wait_physics_frames(24)
	assert_same(floor_run.target(), debris)
	assert_true(feed.feed_spare(int(first) + 1))
	var ball := feed._spares[first].ball
	assert_true(await wait_until(func() -> bool: return floor_run.ball == ball, 18.0))
	if floor_run.ball == null:
		return
	var start := ball.global_position
	var at := debris.global_position
	assert_false(ball.freeze)
	assert_almost_eq(at.z - start.z, Pin.HEIGHT_M * 0.5 + BowlingBall.RADIUS_M, 0.006)
	await wait_physics_frames(80)
	assert_lt(start.distance_to(ball.global_position), 0.045, "impact can compress and settle on the brake")
	start = ball.global_position
	assert_eq(hall.lane.controller.machine_pair(first).displayed_codes(), PackedStringArray(["", ""]))
	assert_false(hall.lane.controller.machine_pair(first).link.blocked())
	var tool := await _take_tool(channel)
	await _at_hatch(channel)
	await _interact()
	await wait_physics_frames(100)
	assert_same(floor_run.target(), debris, "E does not lift the pin")
	assert_lt(ball.global_position.distance_to(start), 0.006)
	await _push()
	await _stroke(60.0)
	await _grip(false)
	assert_false(debris.freeze)
	await wait_physics_frames(38)
	var halfway := debris.global_position
	assert_gt(halfway.y, at.y + 0.1)
	await wait_physics_frames(80)
	assert_lt(debris.global_position.distance_to(halfway), 0.005)
	assert_lt(ball.global_position.distance_to(start), 0.006)
	await _grip(true)
	await _stroke(-26.0)
	await wait_physics_frames(18)
	assert_lt(debris.global_position.y, halfway.y)
	await _pull()
	assert_same(floor_run.target(), ball)
	assert_gt(debris.global_position.y, 0.0)
	assert_false(debris.freeze)
	assert_lt(ball.global_position.distance_to(start), 0.006)
	await _push()
	await _stroke(46.0)
	await wait_physics_frames(54)
	var pause := ball.global_position
	assert_gt(pause.z, start.z + 0.05)
	await wait_physics_frames(65)
	assert_lt(ball.global_position.distance_to(pause), 0.003)
	await _stroke(-20.0)
	await wait_physics_frames(20)
	assert_lt(ball.global_position.z, pause.z)
	await _pull()
	assert_null(floor_run.target())
	assert_true(await wait_until(func() -> bool: return not feed.guides(ball), 4.0))
	assert_almost_eq(ball.global_position.y, channel.track.seat.y, 0.02)
	assert_eq(hall.lane.controller.machine_pair(first).displayed_codes(), PackedStringArray(["", ""]))
	assert_same(hand.held, tool)
	assert_string_contains(_prompt(), "Close floor hatch")
	await _interact()
	await wait_physics_frames(85)
	assert_false(channel.track.hatch_open())


func test_the_plunger_cannot_operate_a_rear_door() -> void:
	var lane := hall.lane.controller
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var service := lane.service_for(1)
	var pin := service.jammed_pin()
	var ball := service.pin_contact()
	assert_same(ball, hall.lane.ball)
	var tool := await _take_tool(hall.lane.ball_return.channels[0])
	player.global_position = Vector3(0.93, 0.02, -21.05)
	await _aim(service.door_aim(0))
	await _push()
	await _pull()
	assert_false(tool.busy())
	assert_same(service.jammed_pin(), pin)
	assert_same(service.pin_contact(), ball)
	assert_false(service.door_open())
	assert_false(hall.lane.ball_return.channels[0].floor_service.opened)


func test_sandbox_offers_the_floor_exercises_separately_from_ba() -> void:
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 902), "")
	var panel := UiRoot.find(get_tree()).panel("sandbox_panel") as SandboxPanel
	var solo := panel.find_child("FloorBall", true, false) as Button
	var behind := panel.find_child("FloorPin", true, false) as Button
	assert_not_null(solo)
	assert_not_null(behind)
	if solo == null or behind == null:
		return
	solo.pressed.emit()
	var channel := hall.lane.ball_return.channels[0]
	var floor_run := channel.floor_service
	await wait_physics_frames(32)
	assert_not_null(floor_run.ball)
	var body := floor_run.ball
	assert_null(floor_run.pin)
	await _take_tool(channel)
	await _at_hatch(channel)
	await _push()
	await _pull()
	assert_null(floor_run.ball)
	assert_true(await wait_until(func() -> bool: return not hall.lane.ball_return.guides(body), 3.0))
	assert_almost_eq(body.global_position.y, channel.track.seat.y, 0.02)
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 903), "")
	await wait_physics_frames(4)
	behind.pressed.emit()
	assert_true(await wait_until(func() -> bool: return floor_run.ball != null, 18.0))
	assert_not_null(floor_run.pin)
	assert_eq(hall.lane.controller.displayed_code(1), "")


func _send_pin_down_return(channel: PairReturn) -> Pin:
	var pin := hall.lane.deck.free_distributor_pin()
	hall.lane.deck.take_carried_pin(pin)
	var center := Vector3(channel.axis_x, -0.225, channel.head_z - 0.95)
	var pose := Transform3D(Basis(Vector3.RIGHT, PI * 0.5), center - Vector3.BACK * Pin.HEIGHT_M * 0.5)
	pin.release_at(pose, Pin.State.OUT_OF_PLAY)
	pin.linear_velocity = Vector3.BACK * 2.45
	return pin


func test_return_pin_can_leave_the_rails_and_reverse_on_impact() -> void:
	var channel := hall.lane.ball_return.channels[0]
	var pin := _send_pin_down_return(channel)
	await wait_physics_frames(160)
	assert_same(channel.floor_service.pin, pin)
	assert_false(pin.freeze)
	var before_hit := pin.global_position
	pin.apply_central_impulse((Vector3(0.0, 1.0, -0.7) - pin.linear_velocity) * pin.mass)
	await wait_physics_frames(8)
	assert_gt(pin.global_position.y, before_hit.y + 0.02)
	assert_lt(pin.global_position.z, before_hit.z - 0.02)
	assert_lt(pin.linear_velocity.y, 0.8, "gravity acts while the pin is clear of the rails")
	assert_lt(pin.linear_velocity.z, -0.4, "a hit can send it back down the track")
	assert_null(channel.floor_service.target())


func test_incoming_ball_shares_momentum_with_a_sliding_pin() -> void:
	var feed := hall.lane.ball_return
	var channel := feed.channels[0]
	var debris := StuckObject.build_debris("pin")
	hall.lane.add_child(debris)
	debris.global_transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0),
			channel.track.hatch_center + Vector3(0.0, -0.23, -2.0))
	debris.linear_velocity = Vector3.BACK * 0.5
	var sphere := BowlingBall.create(12)
	hall.lane.add_child(sphere)
	sphere.global_position = channel.track.hatch_center + Vector3(0.0, channel.track.RUN_Y, -2.8)
	feed.restore_loose(channel.first, sphere, {"side": 0, "reached": PairReturn.TRACK_POINT,
			"speed": 2.5, "outlet": channel.track.seat.z})
	var trip := feed._transit_for(sphere)
	await wait_physics_frames(20)
	assert_same(channel.floor_service.pin, debris)
	assert_lt(debris.linear_velocity.z, 0.75)
	var speed := trip._speed
	assert_true(await wait_until(func() -> bool: return debris.linear_velocity.z > 1.0, 0.5))
	assert_false(debris.freeze)
	assert_lt(trip._speed, speed - 0.1)
	assert_null(channel.floor_service.target())


func test_balls_queued_behind_a_pin_at_the_lift_are_a_ball_jam_without_a_code() -> void:
	var feed := hall.lane.ball_return
	var channel := feed.channels[0]
	var floor_run := channel.floor_service
	var hud := UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud
	var pair := hall.lane.controller.pair
	var pin := _send_pin_down_return(channel)
	assert_true(await wait_until(func() -> bool: return floor_run.target() == pin, 12.0))
	assert_string_contains(hud.status_text(), "Pin under the approach")
	assert_true(feed.feed_spare(2))
	var first := feed._spares[1].ball
	assert_true(await wait_until(func() -> bool: return floor_run.ball == first, 18.0))
	var follower := BowlingBall.create(12)
	hall.lane.add_child(follower)
	follower.launch(Vector3(MachinePairAssembly.center(0), -0.08, channel.head_z - 1.23), Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return follower.global_position.distance_to(first.global_position) < 0.25, 18.0))
	var at := first.global_position
	var start := hall.lane.controller.clock_ms()
	await wait_physics_frames(5 * Engine.physics_ticks_per_second)
	assert_gt(hall.lane.controller.clock_ms() - start, AcceleratorLink.STALL_TRIP_MS)
	assert_same(floor_run.pin, pin)
	assert_same(floor_run.ball, first)
	assert_lt(first.global_position.distance_to(at), 0.045, "a second impact compresses the queue")
	assert_lt(first.linear_velocity.length(), 0.05)
	assert_false(first.freeze)
	assert_false(follower.freeze)
	assert_between(first.global_position.z - follower.global_position.z, BowlingBall.DIAMETER_M - 0.002, 0.25)
	assert_string_contains(hud.status_text(), "Ball jam")
	assert_true(pair.link.energized())
	assert_false(pair.link.blocked())
	assert_eq(pair.link.heat_fraction(), 0.0)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	for side: LaneSimulation in pair.lanes:
		assert_false(side.diagnostics.is_case_open())
		assert_false(side.trouble_light)


func test_end_on_deck_pin_can_travel_under_the_lane_and_be_lifted_out() -> void:
	var lane := hall.lane
	var channel := lane.ball_return.channels[0]
	var floor_run := channel.floor_service
	var pin := _send_pin_down_return(channel)
	var center := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	var furthest := 0.0
	var crossed_track := false
	for i: int in Engine.physics_ticks_per_second * 12:
		await get_tree().physics_frame
		var now := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if not crossed_track and now.z > channel.track.entry.z:
			crossed_track = true
			assert_false(pin.freeze, "the original rigid body slides along the rods")
			assert_gt(pin.linear_velocity.z, 0.5)
			assert_gt(absf(pin.global_basis.y.y), 0.01, "the crown and belly bear at different heights")
		furthest = maxf(furthest, now.distance_to(center))
		center = now
		if floor_run.target() == pin:
			break
	assert_same(floor_run.target(), pin)
	if floor_run.pin != pin:
		return
	assert_true(crossed_track)
	assert_lt(furthest, 0.05)
	assert_gt(center.z, 2.0)
	assert_null(lane.controller.accelerator.jammed_pin())
	assert_false(lane.controller.pair.link.blocked())
	await _take_tool(channel)
	await _at_hatch(channel)
	await _push()
	await _stroke(62.0)
	await _grip(false)
	await wait_physics_frames(40)
	assert_gt(pin.global_position.y, -0.13)
	await _interact()
	await wait_physics_frames(4)
	assert_false(pin.freeze, "removing the cup lets go of the pin")
	assert_lt(pin.linear_velocity.y, -0.1)
	assert_true(await wait_until(func() -> bool: return floor_run.target() == pin and pin.is_still(), 2.0))
	assert_almost_eq(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5), center, Vector3.ONE * 0.003,
			"putting the cup down leaves the pin seated, never floating in midair")
	await _push()
	await _pull()
	assert_null(floor_run.pin)
	assert_same(pin.get_parent(), lane.deck)
	assert_false(pin.freeze)
	assert_gt(pin.global_position.y, 0.0)
	assert_eq(lane.deck.pins.size(), PinDeck.PIN_COUNT)
