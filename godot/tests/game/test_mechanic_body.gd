extends GutTest
## The mechanic's body (Kyle: "feel like a real-size mechanic", "climb onto the machinery", "I can't
## jump"): the life-size field of view, jump, crouch with headroom, climbing onto ledges, and the
## rear ladder from the walkway up onto the pinsetter frame. Everything is driven by the input
## actions (Input.action_press) and physics frames; positions are only set to put the player at a
## test's start.

const ACTIONS: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right", &"jump", &"crouch", &"crawl", &"sprint"]
## Largest move in one physics tick while walking or climbing (no teleport): walking speed plus the
## fastest climb's share of a tick, with slack.
const MAX_TICK_M: float = 0.12

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}
var track: Array[Vector3] = []
var extra_bodies: Array[Node] = []


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	track = []
	extra_bodies = []
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	await wait_physics_frames(10)


func after_each() -> void:
	for action: StringName in ACTIONS:
		Input.action_release(action)
	Config.set_fov_deg(Config.FOV_DEFAULT_DEG)
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _player() -> PlayerController:
	return services["player"]


## Puts the mechanic at `feet` (test start), facing yaw, and lets it settle on the floor.
func _start_at(feet: Vector3, yaw: float) -> void:
	var player: PlayerController = _player()
	if player.role != PlayerController.ROLE_MECHANIC:
		assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.global_position = feet + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	player.set_look(yaw, 0.0)
	for i: int in 30:
		await wait_physics_frames(1)
	track = [player.global_position]


func _frames(count: int) -> void:
	var player: PlayerController = _player()
	for i: int in count:
		await wait_physics_frames(1)
		track.append(player.global_position)


## Walks toward (x, z) by turning to it and holding move_forward. True when it arrived.
func _walk_to(x: float, z: float, max_seconds: float) -> bool:
	var player: PlayerController = _player()
	Input.action_press(&"move_forward")
	for i: int in int(max_seconds * 120.0):
		var offset: Vector2 = Vector2(x - player.global_position.x, z - player.global_position.z)
		if offset.length() < 0.06:
			Input.action_release(&"move_forward")
			await _frames(30)
			return true
		player.set_look(atan2(-offset.x, -offset.y), player.pitch)
		await wait_physics_frames(1)
		track.append(player.global_position)
	Input.action_release(&"move_forward")
	return false


func _tap(action: StringName) -> void:
	Input.action_press(action)
	await _frames(2)
	Input.action_release(action)


func _assert_no_teleport(label: String) -> void:
	var worst: float = 0.0
	for i: int in range(1, track.size()):
		worst = maxf(worst, track[i].distance_to(track[i - 1]))
	assert_lt(worst, MAX_TICK_M, "%s: every tick is a walk or a smooth climb (largest %.3f m)" % [label, worst])


## A test box on WORLD (a ledge, a low ceiling), freed after the test.
func _box(size: Vector3, center: Vector3) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = PhysicsLayers.WORLD
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	add_child_autofree(body)
	body.global_position = center
	return body


## The open approach floor in front of the foul line, away from the bowler's stance.
func _floor_spot() -> Vector3:
	return Vector3(-1.6, 0.0, 6.2)


func test_the_view_is_life_size_and_configurable() -> void:
	var player: PlayerController = _player()
	var rig: CameraRig = services["camera"]
	assert_eq(Config.fov_deg, 49.0, "the default vertical field of view")
	assert_eq(player.eye.fov, Config.fov_deg)
	assert_eq(player.eye.keep_aspect, Camera3D.KEEP_HEIGHT, "fov is vertical")
	await wait_process_frames(2)
	assert_eq(rig.camera.fov, player.eye.fov, "the view camera copies the eye")
	Config.set_fov_deg(55.0)
	await wait_process_frames(2)
	assert_eq(player.eye.fov, 55.0)
	assert_eq(rig.camera.fov, 55.0)
	Config.set_fov_deg(200.0)
	assert_eq(Config.fov_deg, Config.FOV_MAX_DEG, "clamped")


func test_jump_is_the_mechanics_and_realistic() -> void:
	var player: PlayerController = _player()
	# The bowler's Space is the throw: the bowler role never jumps.
	player.global_position = player.bowler_spot()
	await wait_physics_frames(10)
	var before: float = player.global_position.y
	await _tap(&"jump")
	await wait_physics_frames(20)
	assert_almost_eq(player.global_position.y, before, 0.01, "no jump in the bowler role")
	await _start_at(_floor_spot(), 0.0)
	var floor_y: float = player.global_position.y
	assert_true(player.is_on_floor())
	await _tap(&"jump")
	var apex: float = floor_y
	for i: int in 120:
		await wait_physics_frames(1)
		apex = maxf(apex, player.global_position.y)
	assert_almost_eq(apex - floor_y, PlayerController.JUMP_APEX_M, 0.06, "a standing jump of about 0.45 m")
	assert_true(player.is_on_floor(), "landed")
	assert_almost_eq(player.global_position.y, floor_y, 0.02)


func test_crouch_lowers_the_body_and_needs_headroom_to_stand() -> void:
	var player: PlayerController = _player()
	await _start_at(_floor_spot(), 0.0)
	var feet: Vector3 = player.global_position
	assert_almost_eq(player.body_height(), PlayerController.CAPSULE_HEIGHT, 0.001)
	Input.action_press(&"crouch")
	await _frames(60)
	assert_almost_eq(player.body_height(), PlayerController.CROUCH_HEIGHT, 0.001, "crouched capsule")
	assert_almost_eq(player.eye.position.y, PlayerController.CROUCH_EYE_HEIGHT, 0.02, "the eye followed down")
	# A low beam over the crouched player: releasing crouch does not stand up into it.
	var beam: StaticBody3D = _box(Vector3(1.2, 0.1, 1.2), feet + Vector3.UP * 1.4)
	await _frames(5)
	Input.action_release(&"crouch")
	await _frames(40)
	assert_true(player.is_crouched(), "no room to stand under the beam")
	assert_almost_eq(player.global_position.y, feet.y, 0.03, "not pushed through the floor or the beam")
	beam.queue_free()
	await _frames(40)
	assert_false(player.is_crouched(), "stands up once there is room")
	assert_almost_eq(player.eye.position.y, PlayerController.EYE_HEIGHT, 0.03)
	_assert_no_teleport("crouch")


func test_sprint_stands_from_a_tapped_crouch_only_when_clear() -> void:
	var player: PlayerController = _player()
	await _start_at(_floor_spot(), 0.0)
	await _tap(&"crouch")
	await _frames(10)
	assert_true(player.is_crouched())
	var beam: StaticBody3D = _box(Vector3(1.2, 0.1, 1.2), player.global_position + Vector3.UP * 1.4)
	await _frames(3)
	await _tap(&"sprint")
	await _frames(5)
	assert_true(player.is_crouched() and not player.is_prone())
	beam.queue_free()
	await _frames(5)
	assert_false(player.is_crouched())


func test_repeating_a_hold_with_limited_headroom_does_not_enter_crawl() -> void:
	var player: PlayerController = _player()
	await _start_at(_floor_spot(), 0.0)
	Input.action_press(&"crouch")
	await _frames(40)
	var beam: StaticBody3D = _box(Vector3(1.2, 0.1, 1.2), player.global_position + Vector3.UP * 1.4)
	await _frames(3)
	Input.action_release(&"crouch")
	await _frames(5)
	assert_true(player.is_crouched(), "the beam still prevents standing")
	Input.action_press(&"crouch")
	await _frames(40)
	assert_true(player.is_crouched() and not player.is_prone(), "another hold keeps the crouched profile")
	beam.queue_free()
	await _frames(5)
	assert_true(player.is_crouched() and not player.is_prone(), "still held after clearing the beam")
	Input.action_release(&"crouch")
	await _frames(5)
	assert_false(player.is_crouched(), "stands when released with room")


func test_climbs_a_ledge_in_front_and_not_a_wall() -> void:
	var player: PlayerController = _player()
	var start: Vector3 = _floor_spot()
	await _start_at(start, 0.0)
	var floor_y: float = player.global_position.y
	# A 0.9 m high block 0.5 m ahead (-z): jump climbs onto it, smoothly.
	_box(Vector3(1.0, 0.9, 1.0), Vector3(start.x, floor_y + 0.45, start.z - 0.3 - 0.5 - 0.5))
	await _frames(3)
	assert_false(player.find_ledge().is_empty(), "the block's top is a ledge in reach")
	await _tap(&"jump")
	assert_true(player.is_climbing(), "climbing")
	await _frames(90)
	assert_false(player.is_climbing())
	assert_true(player.is_on_floor(), "standing on top")
	assert_almost_eq(player.global_position.y, floor_y + 0.9, 0.04, "on the block")
	_assert_no_teleport("climb")


func test_a_wall_too_high_is_not_climbed() -> void:
	var player: PlayerController = _player()
	var start: Vector3 = _floor_spot()
	await _start_at(start, 0.0)
	var floor_y: float = player.global_position.y
	_box(Vector3(1.0, 2.2, 0.3), Vector3(start.x, floor_y + 1.1, start.z - 0.3 - 0.3 - 0.15))
	await _frames(3)
	assert_true(player.find_ledge().is_empty(), "2.2 m is above the reach of a climb")
	await _tap(&"jump")
	assert_false(player.is_climbing())
	await _frames(90)
	assert_almost_eq(player.global_position.y, floor_y, 0.03, "a plain jump, back on the floor")


func test_holding_forward_in_the_air_climbs_onto_a_ledge() -> void:
	var player: PlayerController = _player()
	var start: Vector3 = _floor_spot()
	await _start_at(start, 0.0)
	var floor_y: float = player.global_position.y
	# The block's face starts 1.6 m ahead: out of a standing climb's reach.
	var face_z: float = start.z - 1.6
	_box(Vector3(1.0, 1.0, 1.0), Vector3(start.x, floor_y + 0.5, face_z - 0.5))
	Input.action_press(&"move_forward")
	# Run up, jump when the face is just beyond reach, keep pushing forward in the air.
	var jumped: bool = false
	var on_top: bool = false
	for i: int in 360:
		await wait_physics_frames(1)
		track.append(player.global_position)
		var gap: float = player.global_position.z - PlayerController.CAPSULE_RADIUS - face_z
		if not jumped and gap < PlayerController.MANTLE_REACH_M + 0.25:
			assert_true(player.find_ledge().is_empty(), "the ledge is out of a standing climb's reach here")
			Input.action_press(&"jump")
			jumped = true
		elif jumped:
			Input.action_release(&"jump")
		if jumped and player.is_on_floor() and absf(player.global_position.y - (floor_y + 1.0)) < 0.04:
			on_top = true
			break
	Input.action_release(&"move_forward")
	assert_true(jumped)
	assert_true(on_top, "climbed onto the 1.0 m block from the air (at %s)" % player.global_position)
	_assert_no_teleport("air climb")


## Take the real ladder from the rear aisle to the passage beside the machine.
func test_rear_ladder_from_the_walkway_onto_the_machine_frame() -> void:
	var player: PlayerController = _player()
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	var foot: Vector3 = ladder.foot_approach()
	await _start_at(Vector3(walkway.get_center().x - 0.6, walkway.end.y, walkway.get_center().z), 0.0)
	var switch: Vector3 = ComponentRegistry.world_aabb(OperatorControls.MECHANIC_STOP).get_center()
	assert_true(await _walk_to(switch.x, walkway.get_center().z, 6.0), "to the stop switch")
	assert_true(await _walk_to(foot.x, foot.z, 6.0), "to the ladder")
	player.set_look(PI, 0.0)
	await _frames(3)
	await _tap(&"jump")
	assert_true(player.is_climbing(), "on ladder")
	await _frames(220)
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, ladder.platform_top_y(), 0.025)
	assert_false(player.is_sideways())
	await _tap(Config.TOGGLE_SIDEWAYS)
	assert_true(player.is_sideways())
	assert_true(await _walk_to(ladder.center_x(), frame.position.z + 0.92, 3.0))
	assert_almost_eq(player.global_position.y, ServiceAisle.Catwalk.DECK_Y, 0.025)
	_assert_no_teleport("onto the level passage")
	# Looking down from there, the view reaches into the machine (the table and distributor).
	player.set_look(PI * 0.5, deg_to_rad(-63.0))
	await wait_physics_frames(2)
	var interaction: InteractionSystem = services["interaction"]
	var seen: StringName = interaction.pick(player.eye.global_position, -player.eye.global_basis.z).get("component_id", &"")
	assert_false(seen.is_empty(), "the view from the frame centres on a machine part")
	gut.p("from the frame at %s the view centres on %s" % [player.global_position, seen])


func test_the_envelope_is_the_machine_not_the_walkway_route() -> void:
	var player: PlayerController = _player()
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	await _start_at(Vector3(walkway.get_center().x, walkway.end.y, walkway.position.z + 0.35), 0.0)
	assert_false(player.in_pinsetter_envelope(), "the back of the walkway is outside the machine")
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	await _start_at(ladder.top_center(), PI)
	assert_true(player.in_pinsetter_envelope(), "the ladder's top is at the machine")


func test_the_mechanic_can_hold_aim_after_lying_down() -> void:
	var player := _player()
	await _start_at(_floor_spot(), 0.0)
	await _tap(&"crouch")
	await wait_physics_frames(45)
	await _tap(&"crouch")
	assert_true(player.is_prone())
	assert_gt(player.eye_height(), PlayerController.CRAWL_EYE_HEIGHT, "the view lowers gradually")
	await wait_physics_frames(45)
	var sight := player.eye.global_position
	await wait_physics_frames(15)
	assert_almost_eq(player.eye.global_position, sight, Vector3.ONE * 0.0002, "a stationary mechanic can keep a small switch in sight")


## The crawl (PlayerController crawl, gameplay_assumption): only the mechanic, only from a crouch.
## Lying down drops the body and the eye; under a bar as low as the masking unit's bottom (0.5588 m,
## Brunswick 10-095400-041 p.27) a crouched body stops and a crawling one passes, slowly; under the
## bar getting up is refused; past it the body gets up to a crouch and stands. Every tick is a walk.
func test_crawl_from_a_crouch_under_a_low_bar() -> void:
	var player: PlayerController = _player()
	player.global_position = player.bowler_spot()
	await wait_physics_frames(10)
	await _tap(&"crawl")
	await wait_physics_frames(5)
	assert_false(player.is_prone(), "the bowler never crawls")
	var start: Vector3 = _floor_spot()
	await _start_at(start, 0.0)
	await _tap(&"crawl")
	await _frames(5)
	assert_false(player.is_prone(), "standing: no lying down")
	assert_string_contains(player.crawl_refusal, "crouch first")
	await _tap(&"crouch")
	await _frames(40)
	await _tap(&"crouch")
	await _frames(60)
	assert_true(player.is_prone(), "lies down from a crouch (%s)" % player.crawl_refusal)
	assert_almost_eq(player.body_height(), PlayerController.CRAWL_HEIGHT, 0.001)
	assert_almost_eq(player.eye_height(), PlayerController.CRAWL_EYE_HEIGHT, 0.02, "the eye followed down")
	assert_eq(player.move_speed(Vector2(0.0, -1.0), true), PlayerController.CRAWL_SPEED, "slow, and no sprint")
	await _tap(&"jump")
	await _frames(30)
	assert_almost_eq(player.global_position.y, start.y, 0.03, "no jump while lying down")
	# Stand and crouch again, then the bar: 0.5588 m from the floor to its bottom, 0.4 m deep.
	await _tap(&"crouch")
	await _frames(30)
	assert_false(player.is_crouched(), "stands in the open")
	await _tap(&"crouch")
	await _frames(30)
	assert_true(player.is_crouched() and not player.is_prone())
	var floor_y: float = player.global_position.y
	var bar_z: float = start.z - 1.2
	_box(Vector3(1.6, 0.3, 0.4), Vector3(start.x, floor_y + 0.5588 + 0.15, bar_z))
	await _walk_to(start.x, bar_z - 0.6, 3.0)
	assert_gt(player.global_position.z, bar_z + 0.2, "a crouched body stops at the bar (%s)" % player.global_position)
	await _tap(&"crouch")
	await _frames(30)
	assert_true(player.is_prone(), "lies down in front of the bar (%s)" % player.crawl_refusal)
	# Under the bar: the body is under it, getting up is refused.
	await _walk_to(start.x, bar_z, 4.0)
	assert_almost_eq(player.global_position.z, bar_z, 0.08, "crawled under the bar (%s)" % player.global_position)
	await _tap(&"crouch")
	await _frames(10)
	assert_true(player.is_prone(), "no getting up under the bar")
	assert_string_contains(player.crawl_refusal, "no room to get up")
	await _walk_to(start.x, bar_z - 0.6, 4.0)
	assert_lt(player.global_position.z, bar_z - 0.5, "crawled past the bar (%s)" % player.global_position)
	await _tap(&"crouch")
	await _frames(40)
	assert_false(player.is_crouched(), "standing again")
	assert_almost_eq(player.global_position.y, floor_y, 0.03, "never pushed into the floor or the bar")
	_assert_no_teleport("crawl under a bar")


## A crawling body stops at an edge (the body behind the head lies on the floor it came from): it
## never drops off a ledge higher than CRAWL_STEP_M, and gets up where it stopped.
func test_a_crawler_stops_at_an_edge() -> void:
	var player: PlayerController = _player()
	var spot: Vector3 = _floor_spot()
	var top_y: float = spot.y + 0.5
	_box(Vector3(1.6, 0.5, 1.6), Vector3(spot.x, spot.y + 0.25, spot.z - 2.0))
	await _start_at(Vector3(spot.x, top_y, spot.z - 2.0), 0.0)
	assert_almost_eq(player.global_position.y, top_y, 0.03, "on the platform")
	Input.action_press(&"crouch")
	await _frames(40)
	await _tap(&"crawl")
	await _frames(30)
	assert_true(player.is_prone(), "lies down on the platform (%s)" % player.crawl_refusal)
	Input.action_press(&"move_forward")
	await _frames(int(3.0 * 120.0))
	Input.action_release(&"move_forward")
	await _frames(20)
	assert_almost_eq(player.global_position.y, top_y, 0.03, "still on the platform: no drop off its edge (%s)" % player.global_position)
	assert_gt(player.global_position.z, spot.z - 2.8 - PlayerController.CRAWL_RADIUS - 0.05, "not past the edge (%s)" % player.global_position)
	# It got there: from 0.8 m back, the chest stops at the edge (not short of it, not stuck).
	assert_lt(player.global_position.z, spot.z - 2.8 + PlayerController.CRAWL_RADIUS, "crawled all the way to the edge (%s)" % player.global_position)
	await _tap(&"crawl")
	await _frames(30)
	assert_false(player.is_prone(), "gets up at the edge")
	_assert_no_teleport("crawl to an edge")
