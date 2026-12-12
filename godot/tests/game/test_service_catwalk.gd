extends GutTest
## Input-driven traversal of the fixed ladder and service catwalk in the assembled scene.

var center: BowlingCenter
var player: PlayerController
var deck: ServiceAisle.Catwalk


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	player = center.services["player"] as PlayerController
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	deck = CenterBuilding.find(get_tree()).aisle.catwalk
	player.global_position = Vector3(deck.ladder_x - 0.91, deck.floor_y + 0.03, deck.ladder_z)
	player.set_look(-PI * 0.5, 0.0)
	await wait_physics_frames(20)


func after_each() -> void:
	for action: StringName in [&"move_forward", &"move_right", &"jump", &"crouch", &"crawl", Config.TOGGLE_SIDEWAYS]:
		Input.action_release(action)
	await wait_physics_frames(1)
	ComponentRegistry.clear()


## A capsule can bridge a small gap or climb a ledge automatically. Check that the surface
## directly underfoot belongs to the same catwalk, even between adjacent machines.
func _on_deck() -> bool:
	var feet: Vector3 = player.global_position
	if not player.is_on_floor() or player.is_climbing() or player.is_crouched() or absf(feet.y - deck.DECK_Y) > 0.025:
		return false
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		feet + Vector3.UP * 0.08, feet - Vector3.UP * 0.08, PhysicsLayers.WORLD)
	var hit: Dictionary = player.get_world_3d().direct_space_state.intersect_ray(ray)
	var body: Node = hit.get("collider")
	return body == deck and player.fits_at(feet, PlayerController.CAPSULE_HEIGHT)


func _walk_to(x: float, z: float, stay_on_deck: bool = false) -> void:
	var goal: Vector2 = Vector2(x, z)
	Input.action_press(&"move_forward")
	var arrived: bool = false
	for i: int in 660:
		var offset: Vector2 = goal - Vector2(player.global_position.x, player.global_position.z)
		if offset.length() < (0.065 if player.is_sideways() else 0.16):
			arrived = true
			break
		player.set_look(atan2(-offset.x, -offset.y), 0.0)
		await wait_physics_frames(1)
		if stay_on_deck and not _on_deck():
			Input.action_release(&"move_forward")
			fail_test("Lost standing clearance or catwalk support at %s toward %s" % [player.global_position, goal])
			return
	Input.action_release(&"move_forward")
	await wait_physics_frames(60)
	assert_true(arrived, "walk to %s from %s" % [goal, player.global_position])
	if stay_on_deck:
		assert_true(_on_deck(), "stopped on the catwalk at %s" % player.global_position)


func _jump() -> void:
	Input.action_press(&"jump")
	await wait_physics_frames(2)
	Input.action_release(&"jump")


func _climb() -> void:
	await _walk_to(deck.ladder_x - 0.55, deck.ladder_z)
	player.set_look(-PI * 0.5, 0.0)
	assert_string_contains(player.catwalk_prompt(), "Climb")
	await _jump()
	assert_true(player.is_climbing())
	var largest_step: float = 0.0
	for i: int in 240:
		var before: Vector3 = player.global_position
		await wait_physics_frames(1)
		largest_step = maxf(largest_step, before.distance_to(player.global_position))
	assert_lt(largest_step, 0.1, "smooth ascent")
	assert_false(player.is_climbing())
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, deck.DECK_Y, 0.025)
	assert_false(player.is_sideways(), "manual entry from the side steps")
	Input.action_press(Config.TOGGLE_SIDEWAYS)
	await wait_physics_frames(2)
	Input.action_release(Config.TOGGLE_SIDEWAYS)
	assert_true(player.is_sideways())


func test_one_continuous_walk_in_front_of_all_four_boxes_and_back() -> void:
	await _climb()
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	var path_z: float = deck.ladder_z
	for lane: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 2):
		await _walk_to(building.lane_center_x(lane), path_z, true)
	await _walk_to(deck.right_x, path_z, true)
	for lane: int in range(CenterBuilding.NEIGHBOUR_LANES + 1, 0, -1):
		await _walk_to(building.lane_center_x(lane), path_z, true)
	await _walk_to(deck.ladder_x + 0.33, deck.ladder_z, true)


func test_original_span_and_matching_collision_are_at_the_boxes_only() -> void:
	var surface: AABB = AABB()
	var treads: int = 0
	var spans: int = 0
	var collider: AABB = AABB()
	for part: Node in deck.get_children():
		if part is MeshInstance3D:
			var mesh: MeshInstance3D = part as MeshInstance3D
			var bounds: AABB = mesh.global_transform * mesh.get_aabb()
			assert_lt(bounds.end.y, 0.605, "no high supports or suspended metalwork")
			if mesh.get_active_material(0) is ShaderMaterial and bounds.size.x > CenterBuilding.LANE_PITCH_M:
				treads += 1
				surface = bounds
		elif part is CollisionShape3D:
			var shape: CollisionShape3D = part as CollisionShape3D
			var size: Vector3 = (shape.shape as BoxShape3D).size
			var bounds: AABB = shape.global_transform * AABB(-size * 0.5, size)
			assert_lt(bounds.end.y, 0.605, "no floating collision at the old height")
			if size.x > CenterBuilding.LANE_PITCH_M:
				spans += 1
				collider = bounds
	assert_almost_eq(deck.WIDTH, 0.38, 0.001)
	assert_eq(treads, 1, "one continuous tread")
	assert_eq(spans, 1, "one load-bearing span")
	assert_eq(surface, collider)
	assert_almost_eq(surface.size, Vector3(8.992, 0.052, deck.WIDTH), Vector3.ONE * 0.001)
	var box: AABB = ComponentRegistry.world_aabb(&"nexgen.assembly")
	assert_between(box.position.y - surface.end.y, 0.0, 0.02, "just below the controls")
	assert_between(box.end.z, surface.position.z, surface.end.z)
	for lane: int in range(CenterBuilding.NEIGHBOUR_LANES + 1):
		var at: Vector3 = Vector3(CenterBuilding.center_for_index(lane), surface.end.y, -17.2)
		var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			at + Vector3.UP * 0.05, at - Vector3.UP * 0.08, PhysicsLayers.WORLD)
		assert_eq(player.get_world_3d().direct_space_state.intersect_ray(ray).get("collider"), deck)


func test_ladder_walk_off_and_climb_back(offset: Variant = use_parameters([-0.16, 0.0, 0.16])) -> void:
	await _climb()
	var z: float = deck.ladder_z + float(offset)
	player.set_look(PI * 0.5, 0.0)
	assert_string_contains(player.catwalk_prompt(), "drop")
	await _walk_to(deck.ladder_x - 0.9, z)
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, deck.floor_y, 0.025)
	await _climb()


func test_ladder_needs_a_clear_landing() -> void:
	# Walk right up to the rungs. A blocked landing must never pull the body through a solid.
	Input.action_press(&"move_forward")
	await wait_physics_frames(110)
	Input.action_release(&"move_forward")
	await wait_physics_frames(20)
	assert_string_contains(player.catwalk_prompt(), "Climb")
	var start_y: float = player.global_position.y
	assert_true(player.is_on_floor())
	var blocker: StaticBody3D = StaticBody3D.new()
	blocker.collision_layer = PhysicsLayers.WORLD
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(0.8, 1.0, 0.5)
	shape.shape = box
	blocker.add_child(shape)
	add_child_autofree(blocker)
	blocker.global_position = Vector3(deck.ladder_x + 0.33, deck.DECK_Y + 0.5, deck.ladder_z)
	await wait_physics_frames(3)
	await _jump()
	assert_false(player.is_climbing())
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, start_y, 0.01, "stayed at the foot of the ladder")
	blocker.queue_free()
	await wait_physics_frames(3)
	await _jump()
	assert_true(player.is_climbing())
	await wait_physics_frames(240)
	assert_almost_eq(player.global_position.y, deck.DECK_Y, 0.025)


## A real delivery exercises the moving sweep under the tread. Detect any machine
## geometry entering the solid deck through the full drop, sweep and return.
func test_the_sweep_clears_the_relocated_deck_during_a_delivery() -> void:
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(1.5, deck.THICKNESS - 0.002, deck.WIDTH - 0.002)
	query.shape = shape
	query.transform.origin = Vector3(0.0, deck.DECK_Y - 0.5 * deck.THICKNESS, deck.REAR_Z + 0.5 * deck.WIDTH)
	query.exclude = [deck.get_rid()]
	query.collision_mask = PhysicsLayers.WORLD | PhysicsLayers.TABLE
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var board: Node3D = ComponentRegistry.node_of(&"sweep.board")
	var home: Transform3D = board.global_transform
	var travelled: bool = false
	# Check full floor thickness and standing room at every passage, including
	# moving parts, pins carried on the distributor and the ball return.
	var passages: Array[PhysicsShapeQueryParameters3D] = []
	for plate: ServiceAisle.Catwalk.Passage in deck.passages:
		var room: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
		var volume: BoxShape3D = BoxShape3D.new()
		volume.size = Vector3(plate.clear_width - 0.002, PlayerController.CAPSULE_HEIGHT, plate.front_z - plate.rear_z - 0.002)
		room.shape = volume
		room.transform.origin = Vector3(plate.center_x, deck.DECK_Y + 0.004 + volume.size.y * 0.5, (plate.rear_z + plate.front_z) * 0.5)
		# SweepWalkDetail follows the actual board and its gutter shoes.
		# The pin-only convex hull fills the empty space above the shoes.
		room.exclude = [center.lane.view.sweep_contact.get_rid()]
		room.collision_mask = player.collision_mask | PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN | PhysicsLayers.BALL
		passages.append(room)
		for part: Node in plate.get_children():
			if part is CollisionShape3D:
				var physical: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
				var inside: BoxShape3D = BoxShape3D.new()
				inside.size = ((part as CollisionShape3D).shape as BoxShape3D).size - Vector3.ONE * 0.002
				physical.shape = inside
				physical.transform = (part as CollisionShape3D).global_transform
				physical.exclude = [plate.get_rid(), center.lane.view.sweep_contact.get_rid()]
				physical.collision_mask = room.collision_mask
				passages.append(physical)
	player.global_position = player.bowler_spot()
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(center.lane.bowler.throw_ball(0.7))
	for i: int in 4200:
		await wait_physics_frames(1)
		var hits: Array[Dictionary] = space.intersect_shape(query)
		if not hits.is_empty():
			fail_test("machine intrudes into the catwalk at step %d: %s" % [i, hits[0]["collider"]])
			return
		for room: PhysicsShapeQueryParameters3D in passages:
			hits = space.intersect_shape(room, 1)
			if not hits.is_empty():
				fail_test("passage at %s obstructed at step %d by %s" % [room.transform.origin, i, hits[0]["collider"]])
				return
		if home.origin.distance_to(board.global_position) > 0.7:
			travelled = true
		if travelled and center.lane.cycle.is_ready():
			break
	assert_true(travelled, "the board moved through the pin deck")
	assert_true(center.lane.cycle.is_ready(), "the pinsetter completed its cycle")

## Exercise both forward movement and real strafing off the fixed edge.
## The old offset trigger missed a player walking directly down a lane centre.
func test_descend_and_crawl_in_each_lane(lane_number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	await _descend(int(lane_number), 0.0, false)


func test_strafe_at_chevrons(lane_number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	await _descend(int(lane_number), deck.DROP_OFFSET, true)


func _descend(number: int, offset: float, strafe: bool) -> void:
	var mask: AABB = CenterBuilding.find(get_tree()).masking
	var clearance: float = mask.position.z - deck.FRONT_Z
	assert_gt(clearance, PlayerController.Stance.DEPTH + player.safe_margin * 2.0)
	assert_lt(clearance, PlayerController.CAPSULE_RADIUS * 2.0)
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	assert_eq(center.controls.set_main_power(false), "")
	await _climb()
	await _walk_to(CenterBuilding.center_for_index(number - 1) + offset, deck.ladder_z, true)
	player.set_look(PI, -0.85)
	assert_string_contains(player.catwalk_prompt(), "descend")
	if strafe:
		player.set_look(-PI * 0.5, -0.5)
	var action: StringName = &"move_right" if strafe else &"move_forward"
	Input.action_press(action)
	var fell: bool = false
	var worst_step: float = 0.0
	for i: int in 165:
		var y: float = player.global_position.y
		await get_tree().physics_frame
		if player.velocity.y < -1.0 and not player.is_on_floor():
			fell = true
		worst_step = maxf(worst_step, y - player.global_position.y)
	Input.action_release(action)
	await wait_physics_frames(15)
	assert_true(fell, "downward velocity under gravity")
	assert_lt(worst_step, 0.03, "continuous descent at 120 Hz")
	assert_true(player.is_sideways())
	assert_false(player.is_crouched())
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, 0.0, 0.025, "descended at %s" % player.global_position)
	player.set_look(0.0, -0.1)
	Input.action_press(&"crouch")
	await wait_physics_frames(35)
	Input.action_press(&"crawl")
	await wait_physics_frames(3)
	Input.action_release(&"crawl")
	assert_true(player.is_prone(), player.crawl_refusal)
	Input.action_press(&"move_forward")
	await wait_physics_frames(285)
	Input.action_release(&"move_forward")
	assert_lt(player.global_position.z, -17.4, "crawl underneath at %s" % player.global_position)
