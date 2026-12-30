extends GutTest
## Exercise a complete grip from the service opening with actual mouse input.
## An occupied belt should resist the pull only as much as its contents do.

const MAIN := "res://scenes/bowling_center/main.tscn"

var center: BowlingCenter
var hand: HandGrab
var service: AcceleratorJam
var _previous_seed: int
var _previous_mode: StringName
var _previous_level: StringName
var _previous_reveal: bool


## Sample the held body on either side of the hand update, within one
## Jolt step. A collision can move it between steps, never during this one.
class GripWatch extends Node:
	var ball: BowlingBall
	var pose: Transform3D
	var invalid_ticks := 0

	func _ready() -> void:
		process_physics_priority = 1000
		_sample()
		get_tree().physics_frame.connect(_sample)

	func _sample() -> void:
		pose = ball.global_transform

	func _physics_process(_delta: float) -> void:
		if ball.freeze or not (ball.collision_mask & PhysicsLayers.BALL) \
				or not (ball.collision_layer & PhysicsLayers.BALL) or ball.global_transform != pose:
			invalid_ticks += 1


func before_each() -> void:
	_previous_seed = Config.rng_seed
	_previous_mode = Config.game_mode
	_previous_level = Config.assistance_level
	_previous_reveal = Config.reveal_root_cause
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hand = center.services["hand"] as HandGrab
	service = center.lane.controller.accelerator


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.rng_seed = _previous_seed
	Config.set_game_mode(_previous_mode)
	Config.set_assistance_level(_previous_level)
	Config.set_reveal_root_cause(_previous_reveal)


func _open_return(number: int) -> void:
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	var player := center.services["player"] as PlayerController
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), 1)
	assert_eq(ladder.place_at(Vector3(-0.7, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(ladder.center_x(), ladder.base_y + 0.02, -21.05)
	player.velocity = Vector3.ZERO
	player.set_look(PI, 0.0)
	Input.action_press(&"crouch")
	await wait_physics_frames(52)
	var id := ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)
	var door := ComponentRegistry.world_aabb(id).get_center()
	var aim := door - player.eye.global_position
	player.set_look(atan2(-aim.x, -aim.z), atan2(aim.y, Vector2(aim.x, aim.z).length()))
	await wait_physics_frames(4)
	assert_eq(service.toggle_door({"component_id": id, "position": door}), "")
	await wait_physics_frames(36)
	assert_true(service.door_open(number - 1))


func _left_button(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(event)
	await wait_physics_frames(2)


func _drag(pixels: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = pixels
	event.screen_relative = pixels
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(event)


func _draw_to_door(ball: BowlingBall) -> GripWatch:
	var watch := GripWatch.new()
	watch.ball = ball
	add_child(watch)
	await _left_button(true)
	assert_same(hand.held, ball, hand.last_refusal)
	assert_false(ball.freeze)
	assert_ne(ball.collision_layer & PhysicsLayers.BALL, 0)
	assert_ne(ball.collision_mask & PhysicsLayers.BALL, 0)
	var start := ball.global_position
	_drag(Vector2.DOWN * 500)
	await wait_physics_frames(2)
	assert_lt(ball.global_position.distance_to(start), 0.08, "a large mouse event cannot teleport the ball")
	await wait_physics_frames(88)
	assert_same(hand.held, ball)
	assert_false(ball.freeze)
	assert_lt(absf(ball.global_position.z - service.door_aim(0).z), 0.065)
	return watch


func _release(watch: GripWatch) -> void:
	assert_same(hand.held, watch.ball)
	await _left_button(false)
	assert_false(hand.is_holding())
	assert_false(watch.ball.freeze)
	assert_eq(watch.invalid_ticks, 0, "only the physics engine should move the collidable sphere")
	watch.queue_free()


func _touching(a: BowlingBall, b: BowlingBall) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(a.get_rid())
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == b:
			return true
	return false


func test_second_ball_pushes_the_first_along_the_stopped_belt(number: Variant = use_parameters([1, 2])) -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_TWO_BALL_JAM), "")
	var lane := center.lane.controller
	lane.clock_running = false
	lane.advance_clock(4.0)
	var first := center.lane.ball
	var second: BowlingBall = service._pending.front()
	var side := 1.0 if number == 1 else -1.0
	await _open_return(number)
	var first_grip := await _draw_to_door(first)
	# Cover a short release and a ball left at full hand reach.
	_drag(Vector2.RIGHT * side * (240 if number == 1 else 380))
	await wait_physics_frames(120)
	await _release(first_grip)
	assert_false(service.lodged(first))
	assert_same(service.door_target(), second)
	var second_grip := await _draw_to_door(second)
	var parked := first.global_position
	var contacted := false
	var live := true
	var speed := 0.0
	_drag(Vector2.RIGHT * side * 380)
	for frame: int in 150:
		await get_tree().physics_frame
		live = live and hand.held == second and not second.freeze and not first.freeze
		if _touching(second, first):
			contacted = true
		if contacted:
			speed = maxf(speed, -side * first.linear_velocity.x)
	assert_true(live, "both spheres remain dynamic throughout the stroke")
	assert_true(contacted, "Jolt saw the two balls touch")
	assert_gt(speed, 0.1, "the released ball acquired momentum from contact")
	assert_gt((parked.x - first.global_position.x) * side, 0.12)
	await _release(second_grip)
	assert_false(service.blocked())


func test_immovable_obstruction_stops_the_grip_at_contact() -> void:
	assert_true(center.lane.controller.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	await _open_return(1)
	var blocker := BowlingBall.create(16)
	center.lane.add_child(blocker)
	blocker.freeze = true
	var stop := service.door_aim(0)
	stop.x = service._channel.axis_x - 0.46
	blocker.global_position = stop
	await wait_physics_frames(2)
	var start := ball.global_position
	var grip := await _draw_to_door(ball)
	_drag(Vector2.RIGHT * 380)
	await wait_physics_frames(120)
	assert_same(hand.held, ball)
	assert_false(ball.freeze)
	assert_true(_touching(ball, blocker))
	assert_almost_eq(ball.global_position.x - stop.x, BowlingBall.DIAMETER_M, 0.015)
	assert_gt(ball.global_position.distance_to(start), 0.15)
	await _release(grip)
	assert_gt(ball.global_position.distance_to(start), 0.15, "release keeps the actual position")


func test_releasing_a_moving_grip_preserves_momentum() -> void:
	assert_true(center.lane.controller.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	await _open_return(1)
	var grip := await _draw_to_door(ball)
	_drag(Vector2.RIGHT * 380)
	# Release between the lip and the belt centre, while still rolling.
	for frame: int in 120:
		await get_tree().physics_frame
		if ball.global_position.x < service._channel.axis_x - 0.40 and ball.linear_velocity.x < -0.35:
			break
	var release_x := ball.global_position.x
	assert_lt(ball.linear_velocity.x, -0.35)
	await _release(grip)
	assert_false(service.lodged(ball))
	assert_lt(ball.linear_velocity.x, -0.10, "letting go must not zero the ball velocity")
	assert_lt(ball.global_position.x, release_x - 0.002)


func test_reversing_a_pull_brakes_the_ball_before_it_rolls_back() -> void:
	assert_true(center.lane.controller.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	await _open_return(1)
	var grip := await _draw_to_door(ball)
	var door := ball.global_position
	_drag(Vector2.RIGHT * 300)
	for frame: int in 120:
		await get_tree().physics_frame
		if ball.global_position.x < door.x - 0.30:
			break
	assert_lt(ball.linear_velocity.x, -0.35)
	var turn := ball.global_position
	var saved: Dictionary = service.to_save().pending.front()
	assert_true(AcceleratorJam.valid_save(service.to_save()))
	assert_almost_eq(float(saved.at[0]), turn.x, 0.001, "save the actual position during a pull")
	assert_almost_eq(float(saved.motion[4]), ball.linear_velocity.x, 0.001)
	_drag(Vector2.LEFT * 300)
	await wait_physics_frames(2)
	assert_lt(ball.global_position.x, turn.x, "the hand must overcome the outward momentum")
	await wait_physics_frames(95)
	assert_lt(ball.global_position.distance_to(door), 0.025)
	await _release(grip)
	assert_same(service.door_target(), ball)
