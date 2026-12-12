extends GutTest
## Flashlight and sprint. Flashlight: a real SpotLight3D on the player's eye. The 'flashlight' action toggles it for the
## mechanic only; choosing the flashlight tool turns it on; going back to the bowler turns it off.

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	await wait_physics_frames(5)


func after_each() -> void:
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _player() -> PlayerController:
	return services["player"]


func _light() -> Flashlight:
	return Flashlight.find(get_tree())


func _press_flashlight() -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = &"flashlight"
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var release: InputEventAction = InputEventAction.new()
	release.action = &"flashlight"
	release.pressed = false
	Input.parse_input_event(release)
	await wait_process_frames(1)


func test_attached_to_eye_and_off_at_start() -> void:
	var light: Flashlight = _light()
	assert_not_null(light, "the player carries a flashlight")
	assert_eq(light.get_parent(), _player().eye, "it is on the player's eye, so it points where the player looks")
	assert_false(light.is_on())
	assert_gt(light.spot_range, 5.0, "it reaches into the machine from the walkway")


func test_toggle_only_as_mechanic() -> void:
	var light: Flashlight = _light()
	await _press_flashlight()
	assert_false(light.is_on(), "the bowler has no flashlight")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _press_flashlight()
	assert_true(light.is_on(), "L turns it on for the mechanic")
	await _press_flashlight()
	assert_false(light.is_on(), "L again turns it off")


func test_flashlight_tool_turns_it_on_and_bowler_turns_it_off() -> void:
	var light: Flashlight = _light()
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	EventBus.tool_changed.emit(Flashlight.TOOL_ID)
	assert_true(light.is_on(), "picking the flashlight tool lights it")
	# The bowler role is only allowed from the approach, where the mechanic starts.
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	assert_false(light.is_on(), "back to bowling turns it off")


func test_lights_the_machine_from_the_walkway() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var light: Flashlight = _light()
	light.set_on(true)
	var target: Vector3 = ComponentRegistry.world_aabb(&"table.assembly").get_center()
	player.global_position = Vector3(target.x, -0.39, -21.2)
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(2)
	var forward: Vector3 = -light.global_basis.z
	var angle: float = rad_to_deg(forward.angle_to((target - light.global_position).normalized()))
	assert_lt(angle, light.spot_angle, "the table is inside the light cone")
	assert_lt(light.global_position.distance_to(target), light.spot_range, "and within its range")


## Sprint: a jog while standing and moving forward; crouch-walk is slower than walking.
func test_sprint_and_crouch_walk_speeds() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var forward: Vector2 = Vector2(0.0, -1.0)
	assert_eq(player.move_speed(forward, false), PlayerController.WALK_SPEED)
	assert_eq(player.move_speed(forward, true), PlayerController.SPRINT_SPEED, "Shift + forward sprints")
	assert_eq(player.move_speed(Vector2(0.0, 1.0), true), PlayerController.WALK_SPEED, "no sprinting backwards")
	assert_gt(PlayerController.SPRINT_SPEED, PlayerController.WALK_SPEED)
	assert_lt(PlayerController.CROUCH_SPEED, PlayerController.WALK_SPEED)


## Holding sprint and forward really moves the body faster than walking (real input, physics).
func test_sprint_moves_faster_with_input() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.set_look(0.0, 0.0)
	Input.action_press(&"move_forward")
	await wait_physics_frames(60)
	var walk_speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_press(&"sprint")
	await wait_physics_frames(60)
	var run_speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release(&"sprint")
	Input.action_release(&"move_forward")
	assert_almost_eq(walk_speed, PlayerController.WALK_SPEED, 0.3)
	assert_gt(run_speed, PlayerController.WALK_SPEED + 1.0, "sprinting is clearly faster")
