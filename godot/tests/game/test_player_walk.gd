extends GutTest
## PlayerController (SPEC sections 10 and 11): the mechanic walks from the approach to the rear
## walkway of the same lane on the modelled service aisle, driven only by move input and
## move_and_slide (no teleport, no pass through walls); the lane itself is not a way through; the
## role switch gives the Bowler the input and comes back only from the bowlers' area.

const ACTIONS: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right", &"orbit"]
## Largest move in one physics tick: walking speed plus slack for floor snapping (metres).
const MAX_STEP_M: float = PlayerController.WALK_SPEED / 120.0 * 1.5 + 0.03

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}
var roles: Array = []
var track: Array[Vector3] = []


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	roles = []
	track = []
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	EventBus.player_role_changed.connect(_on_role_changed)
	await wait_physics_frames(10)


func after_each() -> void:
	for action: StringName in ACTIONS:
		Input.action_release(action)
	EventBus.player_role_changed.disconnect(_on_role_changed)
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_role_changed(role: StringName) -> void:
	roles.append(role)


func _player() -> PlayerController:
	return services["player"]


## Walks toward (x, z) by turning to it and holding move_forward. Returns true when it arrived.
func _walk_to(x: float, z: float, max_seconds: float) -> bool:
	var player: PlayerController = _player()
	var frames: int = int(max_seconds * 120.0)
	Input.action_press(&"move_forward")
	for i: int in frames:
		var offset: Vector2 = Vector2(x - player.global_position.x, z - player.global_position.z)
		if offset.length() < 0.2:
			Input.action_release(&"move_forward")
			for settle: int in 30:
				await wait_physics_frames(1)
				track.append(player.global_position)
			return true
		player.set_look(atan2(-offset.x, -offset.y), 0.0)
		await wait_physics_frames(1)
		track.append(player.global_position)
	Input.action_release(&"move_forward")
	return false


func test_mechanic_walks_from_the_approach_to_the_rear_walkway() -> void:
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	assert_not_null(aisle, "the service aisle is in the scene")
	assert_true(player.in_front_area(), "the player starts as the bowler on the approach")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	track.append(player.global_position)
	var aisle_x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	assert_ne(walkway.size, Vector3.ZERO)
	# Back from the stance onto the customer floor, across to the aisle, down it and the ramp,
	# then along the mechanic floor onto the walkway behind the pinsetter.
	assert_true(await _walk_to(player.global_position.x, 5.45, 3.0), "onto the customer floor")
	assert_true(await _walk_to(aisle_x, 5.45, 4.0), "to the aisle")
	assert_true(await _walk_to(aisle_x, aisle.ramp_start_z + 0.3, 12.0), "down the aisle")
	assert_true(await _walk_to(aisle_x, walkway.get_center().z, 4.0), "down the ramp")
	assert_true(await _walk_to(walkway.get_center().x, walkway.get_center().z, 4.0), "onto the walkway")
	# Arrived standing on the walkway.
	var feet: Vector3 = player.global_position
	assert_true(feet.x > walkway.position.x and feet.x < walkway.end.x and feet.z > walkway.position.z and feet.z < walkway.end.z, "on the walkway: %s in %s" % [feet, walkway])
	assert_almost_eq(feet.y, walkway.end.y, 0.06, "standing on its top")
	assert_true(player.is_on_floor())
	assert_false(player.in_front_area())
	# Every step was a walk: no jump through anything, never on the lane side of the guard,
	# never below the floors.
	var lane_front_z: float = aisle.front_z
	var pinsetter_rear_z: float = -20.45
	for i: int in range(1, track.size()):
		var step: float = track[i].distance_to(track[i - 1])
		assert_lt(step, MAX_STEP_M, "step %d is a walk (%f m)" % [i, step])
		var p: Vector3 = track[i]
		var beside_lane: bool = p.z < lane_front_z - 0.05 and p.z > pinsetter_rear_z
		if beside_lane:
			assert_lt(p.x, aisle.inner_x, "beside the lane only in the aisle (step %d at %s)" % [i, p])
		assert_gt(p.y, aisle.mechanic_top_y - 0.1, "never below the floors (step %d at %s)" % [i, p])


func test_the_lane_is_not_a_way_through() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var masking: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	# Straight down the lane toward the pinsetter: the masking unit stops a standing person.
	var arrived: bool = await _walk_to(0.0, -19.0, 9.0)
	assert_false(arrived, "the pinsetter is not reached over the lane")
	for p: Vector3 in track:
		assert_gt(p.z, masking.position.z, "never past the masking unit (at %s)" % p)
	assert_gt(player.global_position.z, masking.end.z - 0.5, "stopped at the masking unit")


func test_roles_switch_the_bowler_input() -> void:
	var player: PlayerController = _player()
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	assert_true(lane.bowler.input_enabled)
	assert_eq(PlayerController.find(get_tree()), player)
	assert_eq(player.collision_layer, PhysicsLayers.PLAYER)
	assert_eq(player.collision_mask, PhysicsLayers.WORLD | PhysicsLayers.TABLE | PhysicsLayers.WALK_DETAIL)
	assert_eq(player.toggle_role(), "")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC)
	assert_false(lane.bowler.input_enabled, "the bowler gets no input while the player is the mechanic")
	assert_eq(roles, [PlayerController.ROLE_MECHANIC])
	# Walk past the foul line: no switching back to bowling from there.
	assert_true(await _walk_to(0.0, -3.0, 4.0))
	var refusal: String = player.set_role(PlayerController.ROLE_BOWLER)
	assert_ne(refusal, "", "the player must walk back to bowl")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC)
	assert_true(await _walk_to(0.0, 2.0, 4.0))
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(lane.bowler.input_enabled)
	assert_true(player.global_position.distance_to(player.bowler_spot()) < 0.01, "standing behind the stance")
	assert_eq(roles, [PlayerController.ROLE_MECHANIC, PlayerController.ROLE_BOWLER])
