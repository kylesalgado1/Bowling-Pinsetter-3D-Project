extends GutTest
## Exercise the rear aisle, all three longitudinal passages and the single front
## catwalk as one trip. Only the starting pose is set directly. Climbing uses the
## same input action as the player. The routes stay level between rear ladders.

var center: BowlingCenter
var player: PlayerController
var deck: ServiceAisle.Catwalk
var building: CenterBuilding


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	player = center.services["player"] as PlayerController
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	building = CenterBuilding.find(get_tree())
	deck = building.aisle.catwalk


func after_each() -> void:
	for action: StringName in [&"move_forward", &"move_back", &"jump", &"crouch", &"crawl", &"interact", Config.TOGGLE_SIDEWAYS]:
		Input.action_release(action)
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _gap_x(gap: int) -> float:
	return deck.passages[gap - 1].center_x


## Sample both edges of the usable walkway as well as the middle. A player can
## bridge a small hole while moving, so an input run alone does not prove support.
func test_passages_have_continuous_floor_and_standing_clearance() -> void:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var room: BoxShape3D = BoxShape3D.new()
	var length: float = deck.REAR_Z - deck.GALLERY_REAR_Z
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = room
	query.collision_mask = player.collision_mask
	query.exclude = player._walk_exclude
	query.margin = player.safe_margin
	for gap: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 1):
		var paired: bool = CenterBuilding.shares_accelerator(gap)
		var width: float = 0.278 if paired else 0.458
		var required: float = 0.260 if paired else 0.340
		room.size = Vector3(required - 2.0 * player.safe_margin - 0.001, PlayerController.CAPSULE_HEIGHT, length - 0.02)
		var x: float = _gap_x(gap)
		var z: float = deck.GALLERY_REAR_Z + length * 0.5
		query.transform.origin = Vector3(x, deck.DECK_Y + room.size.y * 0.5 + 0.01, z)
		for hit: Dictionary in space.intersect_shape(query, 1):
			fail_test("standing room in passage %d obstructed by %s" % [gap, hit["collider"].get_path()])
			return
		var passage: ServiceAisle.Catwalk.Passage = deck.passages[gap - 1]
		assert_eq(passage.sections.size(), 1, "one full-width plate per passage")
		var plate: Rect2 = passage.sections.front()
		assert_almost_eq(plate.position.y, deck.GALLERY_REAR_Z, 0.001)
		assert_almost_eq(plate.end.y, deck.REAR_Z, 0.001)
		assert_almost_eq(plate.get_center().x, x, 0.001)
		assert_almost_eq(plate.size.x, width, 0.001)
		assert_gte(plate.size.x, required)
		var body_depth: float = PlayerController.Stance.TUCKED_DEPTH if paired else PlayerController.Stance.DEPTH
		assert_gt(passage.clear_width, body_depth + 2.0 * player.safe_margin)
		assert_lt(passage.clear_width, PlayerController.Stance.SHOULDERS)
		assert_almost_eq(passage.clear_width, required, 0.001)
		var spot: Vector3 = Vector3(x, deck.DECK_Y, z)
		var stance := PlayerController.Stance.Mode.PAIRED if paired else PlayerController.Stance.Mode.PASSAGE
		assert_true(player._clear_profile(stance, spot, PlayerController.CRAWL_HEIGHT), "side-on inspection")
		if paired:
			assert_false(player.fits_at(spot, PlayerController.CRAWL_HEIGHT), "a normal prone body cannot bypass the posts")
		# Probe physical toe boards and the full-width landing and corner at both ends.
		for side: float in [-1.0, 1.0]:
			var origin: Vector3 = Vector3(x, deck.DECK_Y + passage.TOE_HEIGHT * 0.5, z)
			var end: Vector3 = origin + Vector3.RIGHT * side * width * 0.5
			var bound: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, end, PhysicsLayers.WORLD))
			assert_eq(bound.get("collider"), passage, "a solid side to passage %d" % gap)
			if not bound.is_empty():
				assert_almost_eq(absf((bound["position"] as Vector3).x - x), required * 0.5, 0.001)
			for station: float in [deck.GALLERY_REAR_Z + 0.36, deck.REAR_Z - 0.3]:
				spot = Vector3(x + side * (width * 0.5 - 0.005), deck.DECK_Y, station)
				var ground: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
					spot + Vector3.UP * 0.1, spot - Vector3.UP * 0.02, PhysicsLayers.WORLD))
				assert_eq(ground.get("collider"), passage)
				if not ground.is_empty():
					assert_almost_eq((ground["position"] as Vector3).y, deck.DECK_Y, 0.001, "unobstructed landing")
		assert_eq(passage.paired, CenterBuilding.shares_accelerator(gap))
		if passage.paired:
			# The panel spans the channel. Clearance is vertical, including the housing.
			for part: StringName in [&"ball_accelerator.assembly", &"ball_accelerator.motor", &"ball_accelerator.box",
					&"ball_accelerator.flat_belt", &"ball_return.transition_track"]:
				var hardware: AABB = ComponentRegistry.world_aabb(part)
				assert_gt(hardware.size.y, 0.0, "registered %s" % part)
				assert_lt(hardware.end.y, deck.DECK_Y - deck.THICKNESS, "%s below plate %d" % [part, gap])
		# Sample both edges of the clear tread up to its joint with the front span.
		var samples: int = ceili(length / 0.05)
		var edge: float = required * 0.5 - 0.003
		for offset: float in [-edge, 0.0, edge]:
			for i: int in range(samples + 1):
				var depth: float = lerpf(deck.GALLERY_REAR_Z + 0.003, deck.REAR_Z - 0.003, float(i) / samples)
				var point: Vector3 = Vector3(x + offset, deck.DECK_Y, depth)
				var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
					point + Vector3.UP * 0.025, point - Vector3.UP * 0.025, player.collision_mask, player._walk_exclude)
				var hit: Dictionary = space.intersect_ray(ray)
				if hit.get("collider") != passage or absf((hit["position"] as Vector3).y - deck.DECK_Y) > 0.005:
					fail_test("missing floor at %s in passage %d" % [point, gap])
					return


## Check the imported pinsetter itself. Toe boards or a narrow floor alone
## cannot satisfy this test, even if the movement controller rejects entry.
func test_paired_machines_block_shoulders_but_clear_a_tucked_body() -> void:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.collision_mask = player.collision_mask
	query.exclude = player._walk_exclude
	query.margin = player.safe_margin
	for passage: ServiceAisle.Catwalk.Passage in deck.passages:
		if not passage.paired:
			continue
		var z: float = passage.rear_z + passage.LANDING_LENGTH + 0.04
		while z < passage.front_z - 0.12:
			query.transform.origin = Vector3(passage.center_x, deck.DECK_Y + PlayerController.CAPSULE_HEIGHT * 0.5 + 0.003, z)
			for mode: int in [PlayerController.Stance.Mode.NORMAL, PlayerController.Stance.Mode.CATWALK, PlayerController.Stance.Mode.PAIRED]:
				query.shape = player._stance.shape_for(mode, PlayerController.CAPSULE_HEIGHT)
				var hits: Array[Dictionary] = space.intersect_shape(query, 1024)
				if mode == PlayerController.Stance.Mode.PAIRED:
					assert_true(hits.is_empty(), "tucked body clears machinery at %s" % query.transform.origin)
				else:
					var frame_contact: bool = hits.any(func(hit: Dictionary) -> bool:
						return hit.collider.get_parent().name == &"pinsetter_assembly")
					assert_true(frame_contact, "machine blocks posture %d at %s" % [mode, query.transform.origin])
			z += 0.05


## Start in the rear aisle. Ascend each ladder and return down the next one,
## including travelling across the two intervening lanes on the return leg.
func test_all_three_passages_connect_front_catwalk_to_rear_aisle_by_input() -> void:
	var aisle_y: float = building.aisle.mechanic_top_y
	player.global_position = Vector3(_gap_x(1), aisle_y + 0.06, deck.GALLERY_REAR_Z - 1.45)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(25)
	for gap: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 1):
		var next: int = gap % CenterBuilding.NEIGHBOUR_LANES + 1
		var rear: float = deck.GALLERY_REAR_Z
		assert_not_null(RearLadder.for_gap(get_tree(), gap))
		if not await _walk_to(Vector2(_gap_x(gap), rear - 0.53), aisle_y):
			return
		if not await _climb_ladder(PI, deck.DECK_Y):
			return
		await _enter_sideways()
		assert_lt(player.move_speed(Vector2.UP, true), PlayerController.WALK_SPEED)
		var body: CollisionShape3D = player.get_node("Body") as CollisionShape3D
		var body_depth: float = PlayerController.Stance.TUCKED_DEPTH if deck.passages[gap - 1].paired else PlayerController.Stance.DEPTH
		var turning_at: Vector3 = player.global_position
		for angle: float in [0.0, 0.7, PI / 2.0, PI]:
			player.set_look(angle, 0.0)
			await get_tree().physics_frame
			var bounds: AABB = body.global_transform * body.shape.get_debug_mesh().get_aabb()
			assert_almost_eq(bounds.size, Vector3(body_depth, PlayerController.CAPSULE_HEIGHT, PlayerController.Stance.SHOULDERS), Vector3.ONE * 0.004)
			assert_lt(player.global_position.distance_to(turning_at), 0.01)
		if not await _walk_to(Vector2(_gap_x(gap), deck.ladder_z), deck.DECK_Y):
			return
		assert_true(player.is_sideways(), "stay sideways around the corner")
		var crossing: Vector3 = player.global_position
		for view: Vector2 in [Vector2(0, -1.1), Vector2(PI / 2, 0.4), Vector2(PI, 1.0)]:
			player.set_look(view.x, view.y)
			await get_tree().physics_frame
			var box: AABB = body.global_transform * body.shape.get_debug_mesh().get_aabb()
			assert_almost_eq(box.size, Vector3(PlayerController.Stance.SHOULDERS, PlayerController.CAPSULE_HEIGHT, PlayerController.Stance.DEPTH), Vector3.ONE * 0.004)
			assert_lt(player.global_position.distance_to(crossing), 0.01)
			assert_almost_eq(player.eye.rotation.x, view.y, 0.001)
		if not await _walk_to(Vector2(_gap_x(next), deck.ladder_z), deck.DECK_Y):
			return
		# Back up along the full length of the next passage.
		if not await _walk_to(Vector2(_gap_x(next), rear + 0.48), deck.DECK_Y, true):
			return
		if not await _climb_ladder(0.0, aisle_y):
			return
		assert_almost_eq(player.global_position.x, _gap_x(next), 0.10, "down the next ladder")
		assert_lt(player.global_position.z, rear, "back in the rear aisle")
		assert_false(player.is_sideways())
		assert_true(body.shape is CapsuleShape3D)
		assert_almost_eq((body.shape as CapsuleShape3D).radius, PlayerController.CAPSULE_RADIUS, 0.00001)


func _toggle_stance() -> void:
	Input.action_press(Config.TOGGLE_SIDEWAYS)
	await wait_physics_frames(3)
	Input.action_release(Config.TOGGLE_SIDEWAYS)
	await wait_physics_frames(3)


func _enter_sideways() -> void:
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_false(player.is_sideways())
	assert_true(hud.sideways_label.visible)
	assert_string_contains(hud.sideways_label.text, "Toggle Sideways Movement to Enter")
	assert_string_contains(hud.sideways_label.text, MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS))
	var facing: Vector2 = Vector2(player.yaw, player.pitch)
	await _toggle_stance()
	assert_eq(facing, Vector2(player.yaw, player.pitch))
	assert_true(player.is_sideways())
	assert_eq(hud.sideways_label.text, "Sideways Movement")


func test_normal_body_stops_before_each_throat_and_recovers_at_exit() -> void:
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	for plate: ServiceAisle.Catwalk.Passage in deck.passages:
		player.global_position = Vector3(plate.center_x, building.aisle.mechanic_top_y + 0.05, plate.rear_z - 0.62)
		player.velocity = Vector3.ZERO
		await wait_physics_frames(25)
		await _toggle_stance()
		assert_false(player.is_sideways(), "no shrinking in the open aisle")
		assert_false(hud.sideways_label.visible)
		if not await _climb_ladder(PI, deck.DECK_Y):
			return
		await _enter_sideways()
		await _toggle_stance()
		assert_false(player.is_sideways(), "enough room to turn at the landing")
		Input.action_press(&"move_forward")
		await wait_physics_frames(135)
		Input.action_release(&"move_forward")
		await wait_physics_frames(18)
		assert_lt(player.global_position.z, plate.rear_z + plate.LANDING_LENGTH, "capsule blocked by actual frame")
		assert_true(_standing_at(deck.DECK_Y))
		await _enter_sideways()
		if not await _walk_to(Vector2(plate.center_x, plate.rear_z + 1.3), deck.DECK_Y):
			return
		await _toggle_stance()
		assert_true(player.is_sideways(), "no expansion between the frames")
		assert_string_contains(hud.sideways_label.text, "No room")
		player.set_look(0.0, 0.0)
		Input.action_press(&"move_forward")
		for i: int in 250:
			await get_tree().physics_frame
			if not player.is_sideways():
				break
		Input.action_release(&"move_forward")
		await wait_physics_frames(24)
		assert_false(player.is_sideways(), "automatic return on reaching the open landing")
		assert_true(_standing_at(deck.DECK_Y))
		assert_lt(player.global_position.z, plate.rear_z + plate.LANDING_LENGTH)
		if not await _climb_ladder(0.0, building.aisle.mechanic_top_y):
			return
		assert_false(hud.sideways_label.visible)


func _standing_at(y: float) -> bool:
	# The rear grating rises 4 cm above the surrounding aisle.
	var tolerance: float = 0.055 if y == building.aisle.mechanic_top_y else 0.025
	return player.is_on_floor() and not player.is_crouched() and not player.is_climbing() \
		and absf(player.global_position.y - y) < tolerance


func _walk_to(goal: Vector2, y: float, backward: bool = false) -> bool:
	var action: StringName = &"move_back" if backward else &"move_forward"
	Input.action_press(action)
	for i: int in 600:
		var feet: Vector3 = player.global_position
		var delta: Vector2 = goal - Vector2(feet.x, feet.z)
		# Allow for the player's normal braking distance.
		if delta.length() < (0.065 if player.is_sideways() else 0.16):
			break
		player.set_look(atan2(-delta.x, -delta.y) + (PI if backward else 0.0), 0.0)
		await wait_physics_frames(1)
		if not _standing_at(y):
			fail_test("lost footing at %s walking to %s" % [player.global_position, goal])
			Input.action_release(action)
			return false
	Input.action_release(action)
	await wait_physics_frames(35)
	var here: Vector2 = Vector2(player.global_position.x, player.global_position.z)
	if goal.distance_to(here) > 0.11 or not _standing_at(y):
		fail_test("walk to %s stopped at %s" % [goal, player.global_position])
		return false
	return true


func _climb_ladder(yaw: float, destination_y: float) -> bool:
	player.set_look(yaw, 0.0)
	assert_string_contains(player.catwalk_prompt(), "Climb Ladder")
	Input.action_press(&"jump")
	await wait_physics_frames(1)
	Input.action_release(&"jump")
	if not player.is_climbing():
		fail_test("expected a checked climb at %s toward y=%.2f" % [player.global_position, destination_y])
		return false
	for i: int in 480:
		var previous: Vector3 = player.global_position
		await wait_physics_frames(1)
		if previous.distance_to(player.global_position) > 0.09 or not player.fits_at(player.global_position, PlayerController.CAPSULE_HEIGHT):
			fail_test("blocked or discontinuous climb at %s" % player.global_position)
			return false
		if not player.is_climbing():
			break
	await wait_physics_frames(20)
	if not _standing_at(destination_y):
		fail_test("climb to y=%.2f ended at %s" % [destination_y, player.global_position])
		return false
	return true


## One continuous trip. Only the initial pose in the rear aisle is set by the
## fixture. Use the real camera ray, HUD and interact key for the return climb.
func test_ladder_to_lane_and_back(lane: Variant = use_parameters([1, 2, 3, 4])) -> void:
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	assert_eq(center.controls.set_main_power(false), "")
	var gap: int = mini(int(lane), CenterBuilding.NEIGHBOUR_LANES)
	var rear: float = deck.GALLERY_REAR_Z
	var aisle_y: float = building.aisle.mechanic_top_y
	player.global_position = Vector3(_gap_x(gap), aisle_y + 0.03, rear - 0.63)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(25)
	if not await _climb_ladder(PI, deck.DECK_Y):
		return
	await _enter_sideways()
	if not await _walk_to(Vector2(_gap_x(gap), deck.ladder_z), deck.DECK_Y):
		return
	if not await _walk_to(Vector2(building.lane_center_x(int(lane)), deck.ladder_z), deck.DECK_Y):
		return
	assert_true(player.is_sideways())
	player.set_look(PI, -0.5)
	Input.action_press(&"move_forward")
	await wait_physics_frames(120)
	Input.action_release(&"move_forward")
	await wait_physics_frames(25)
	assert_true(_standing_at(deck.floor_y), "landed at lane level")
	Input.action_press(&"crouch")
	await wait_physics_frames(30)
	Input.action_press(&"crawl")
	await wait_physics_frames(2)
	Input.action_release(&"crawl")
	assert_true(player.is_prone())
	player.set_look(0.0, 0.0)
	Input.action_press(&"move_forward")
	await wait_physics_frames(260)
	Input.action_release(&"move_forward")
	await wait_physics_frames(25)
	assert_lt(player.global_position.z, deck.REAR_Z - 0.2, "crawled under the pinsetter")
	Input.action_press(&"move_back")
	var slot: float = (deck.FRONT_Z + deck.mask_z) * 0.5
	for i: int in 420:
		await get_tree().physics_frame
		if player.global_position.z >= slot - 0.03:
			break
	Input.action_release(&"move_back")
	Input.action_release(&"crouch")
	await wait_physics_frames(24)
	assert_almost_eq(player.global_position.z, slot, 0.015)
	await _look_at_edge()
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view()["prompt"], "Climb Up")
	await _interact()
	assert_true(player.is_climbing() and not player.is_prone())
	var worst: float = 0.0
	var duration: int = 0
	for i: int in 160:
		var before: Vector3 = player.global_position
		if i == 30:
			player.set_look(0.45, 0.25)
			# Ignore a second press during the pull.
			_send_interact(true)
			_send_interact(false)
		await get_tree().physics_frame
		worst = maxf(worst, before.distance_to(player.global_position))
		duration += 1
		if not player.is_climbing():
			break
	assert_between(duration, 115, 132, "one complete lift")
	assert_lt(worst, 0.025, "no snap during climb")
	assert_almost_eq(player.yaw, 0.45, 0.001)
	assert_almost_eq(player.pitch, 0.25, 0.001)
	await wait_physics_frames(32)
	assert_true(_standing_at(deck.DECK_Y) and player.is_sideways(), "stable sideways landing")
	if not await _walk_to(Vector2(_gap_x(gap), deck.ladder_z), deck.DECK_Y):
		return
	if not await _walk_to(Vector2(_gap_x(gap), rear + 0.44), deck.DECK_Y):
		return
	if not await _climb_ladder(0.0, aisle_y):
		return
	assert_false(player.is_sideways(), "normal walking in rear aisle")


func _look_at_edge() -> void:
	var target: Vector3 = Vector3(player.global_position.x, deck.DECK_Y - deck.THICKNESS * 0.5, deck.FRONT_Z)
	var to: Vector3 = target - player.eye.global_position
	player.set_look(0.0, atan2(to.y, -to.z))
	await wait_physics_frames(6)


func _send_interact(pressed: bool) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = &"interact"
	event.pressed = pressed
	Input.parse_input_event(event)


func _interact() -> void:
	_send_interact(true)
	await wait_process_frames(2)
	_send_interact(false)
	await wait_process_frames(2)


func test_climb_requires_safe_machine_clear_lift_and_clear_landing() -> void:
	# Begin in the opening as a crawler. Crossing the live photosensor
	# on the way down would trip it before we can test the safety gate.
	Input.action_press(&"crouch")
	await wait_physics_frames(24)
	Input.action_press(&"crawl")
	await wait_physics_frames(3)
	Input.action_release(&"crawl")
	assert_true(player.is_prone())
	player.global_position = Vector3(0.0, deck.floor_y + 0.006, (deck.FRONT_Z + deck.mask_z) * 0.5)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(48)
	await _toggle_stance()
	Input.action_press(&"crawl")
	await wait_physics_frames(3)
	Input.action_release(&"crawl")
	await wait_physics_frames(48)
	assert_true(player.is_sideways() and player.is_crouched())
	await _look_at_edge()
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view()["prompt"], "Stop lane")
	await _interact()
	assert_false(player.is_climbing())
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	assert_eq(center.controls.set_main_power(false), "")
	var blocker: StaticBody3D = StaticBody3D.new()
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(0.4, 0.1, 0.09)
	shape.shape = box
	blocker.add_child(shape)
	add_child_autofree(blocker)
	for at: Vector3 in [Vector3(0.0, 1.35, deck.FRONT_Z + 0.205), Vector3(0.0, 0.68, deck.ladder_z)]:
		blocker.global_position = at
		await wait_physics_frames(6)
		assert_false("Climb Up" in hud.crosshair_view()["prompt"])
		await _interact()
		assert_false(player.is_climbing())
		assert_almost_eq(player.global_position.y, deck.floor_y, 0.015)
	blocker.global_position = Vector3(0, 3.0, 0)
	await wait_physics_frames(6)
	assert_string_contains(hud.crosshair_view()["prompt"], "Climb Up")
	player.set_look(PI, 0.0)
	await wait_physics_frames(6)
	assert_false("Climb Up" in hud.crosshair_view()["prompt"])
	await _look_at_edge()
	await _interact()
	assert_true(player.is_climbing())
	# Change the world after the initial sweep. The next kinematic contacts
	# must stop the player underneath the obstacle.
	blocker.global_position = Vector3(0.0, 1.35, deck.FRONT_Z + 0.205)
	await wait_physics_frames(160)
	assert_false(player.is_climbing())
	assert_almost_eq(player.global_position.y, deck.floor_y, 0.015)
