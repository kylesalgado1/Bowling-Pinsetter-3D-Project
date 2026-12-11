extends GutTest
## CameraRig (SPEC section 14): focus_on frames the component smoothly, the player interrupts it
## at any time (move input, cancel, looking without orbit), orbit rotates around the focus, and a
## wall between the target and the camera pulls the camera in.

const ACTIONS: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right", &"orbit", &"look_left", &"look_right", &"look_up", &"look_down", &"cancel"]
const TARGET: StringName = &"lane.ball_rack"
const FAR_TARGET: StringName = &"table.swing_shaft"

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}
var targets: Array = []


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	targets = []
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	EventBus.camera_target_changed.connect(_on_camera_target_changed)
	await wait_process_frames(2)


func after_each() -> void:
	for action: StringName in ACTIONS:
		Input.action_release(action)
	EventBus.camera_target_changed.disconnect(_on_camera_target_changed)
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_camera_target_changed(component_id: StringName) -> void:
	targets.append(component_id)


func _rig() -> CameraRig:
	return services["camera"]


func test_follows_the_player_eye_when_not_focusing() -> void:
	var rig: CameraRig = _rig()
	var player: PlayerController = services["player"]
	assert_eq(CameraRig.find(get_tree()), rig)
	assert_false(rig.is_focusing())
	assert_almost_eq(rig.camera.global_position.distance_to(player.eye.global_position), 0.0, 0.01, "%s vs %s" % [rig.camera.global_position, player.eye.global_position])
	assert_true(rig.camera.current, "the rig's camera is the view")


func test_focus_frames_the_component() -> void:
	var rig: CameraRig = _rig()
	var box: AABB = ComponentRegistry.world_aabb(TARGET)
	assert_true(rig.focus_on(TARGET))
	assert_true(rig.is_focusing())
	assert_eq(rig.focused_id, TARGET)
	assert_eq(targets, [TARGET])
	var start: Vector3 = rig.camera.global_position
	await wait_process_frames(1)
	assert_true(rig.camera.global_position.distance_to(start) < start.distance_to(rig.resolved_position()), "moves smoothly, not in one jump")
	await wait_seconds(2.0)
	var center: Vector3 = box.get_center()
	assert_true(rig.focus_center().is_equal_approx(center))
	assert_almost_eq(rig.camera.global_position.distance_to(rig.resolved_position()), 0.0, 0.02, "arrived")
	assert_true(rig.resolved_position().is_equal_approx(rig.desired_position()), "nothing in the way here")
	assert_almost_eq(rig.camera.global_position.distance_to(center), rig.frame_distance(box), 0.03)
	var forward: Vector3 = -rig.camera.global_basis.z
	assert_gt(forward.dot((center - rig.camera.global_position).normalized()), 0.999, "looks at the component")
	for i: int in 8:
		assert_true(rig.camera.is_position_in_frustum(box.get_endpoint(i)), "corner %d in view" % i)
	assert_false(ComponentRegistry.has_component(&"lane.no_such_part"))
	assert_false(rig.focus_on(&"lane.no_such_part"))


func test_player_input_interrupts_the_focus() -> void:
	var rig: CameraRig = _rig()
	var player: PlayerController = services["player"]
	assert_true(rig.focus_on(TARGET))
	await wait_seconds(0.5)
	Input.action_press(&"move_forward")
	await wait_process_frames(2)
	assert_false(rig.is_focusing(), "a move input releases the camera")
	assert_eq(rig.focused_id, &"")
	assert_eq(targets, [TARGET, &""])
	Input.action_release(&"move_forward")
	await wait_seconds(2.0)
	assert_almost_eq(rig.camera.global_position.distance_to(player.eye.global_position), 0.0, 0.02, "back at the player's eye")
	# Cancel releases too.
	assert_true(rig.focus_on(TARGET))
	var cancel: InputEventAction = InputEventAction.new()
	cancel.action = &"cancel"
	cancel.pressed = true
	Input.parse_input_event(cancel)
	Input.flush_buffered_events()
	await wait_process_frames(2)
	assert_false(rig.is_focusing(), "cancel releases the camera")
	# Looking around with the stick releases it; with orbit held the stick orbits instead.
	assert_true(rig.focus_on(TARGET))
	var yaw: float = rig.orbit_yaw
	Input.action_press(&"orbit")
	Input.action_press(&"look_right", 1.0)
	await wait_process_frames(10)
	assert_true(rig.is_focusing(), "orbit keeps the focus")
	assert_ne(rig.orbit_yaw, yaw, "the stick orbits around the component")
	Input.action_release(&"orbit")
	await wait_process_frames(2)
	assert_false(rig.is_focusing(), "looking without orbit releases it")
	Input.action_release(&"look_right")


func test_blocked_view_pulls_the_camera_in() -> void:
	var rig: CameraRig = _rig()
	assert_true(rig.focus_on(TARGET))
	await wait_seconds(1.5)
	var center: Vector3 = rig.focus_center()
	var desired: Vector3 = rig.desired_position()
	var free_distance: float = center.distance_to(desired)
	# A wall halfway between the component and the camera spot.
	var wall_distance: float = free_distance * 0.5
	var direction: Vector3 = (desired - center).normalized()
	var wall: StaticBody3D = StaticBody3D.new()
	wall.collision_layer = PhysicsLayers.WORLD
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 0.05)
	shape.shape = box
	wall.add_child(shape)
	add_child_autofree(wall)
	wall.global_transform = Transform3D(Basis.looking_at(direction, Vector3.UP if absf(direction.y) < 0.98 else Vector3.FORWARD), center + direction * wall_distance)
	await wait_physics_frames(2)
	await wait_seconds(1.5)
	var resolved: Vector3 = rig.resolved_position()
	assert_lt(center.distance_to(resolved), wall_distance, "the camera stops in front of the wall")
	assert_lt(center.distance_to(rig.camera.global_position), wall_distance, "and is there")
	assert_gt(center.distance_to(rig.camera.global_position), 0.1, "not inside the component")
	# T3-MECH-05: a blocker nearer to the part than the minimum framing distance still keeps the
	# camera on the part's side of it (the minimum never puts the camera past a surface).
	var near: float = CameraRig.MIN_DISTANCE_M * 0.6
	wall.global_position = center + direction * near
	await wait_physics_frames(2)
	var reach: float = (rig.resolved_position() - center).dot(direction)
	assert_lt(reach, near - 0.025, "in front of a blocker %.3f m from the part (at %.3f m)" % [near, reach])
	assert_gt(reach, 0.0, "and not behind the part's centre")
	wall.queue_free()
	await wait_physics_frames(2)
	await wait_seconds(1.5)
	assert_almost_eq(center.distance_to(rig.camera.global_position), free_distance, 0.03, "back out when the way is free")



## T3-MECH-05: the camera never flies through a surface on its way to the focus or back to the
## eye. From the approach, the straight line to the swing shaft crosses the masking unit (the
## collider that stops a walking player): every step is swept, and a step that meets a surface
## cuts straight to its destination instead of passing through it.
func test_the_move_to_and_from_the_focus_never_goes_through_a_surface() -> void:
	var rig: CameraRig = _rig()
	var player: PlayerController = services["player"]
	rig.set_process(false)
	var step: float = 1.0 / 60.0
	for i: int in 4:
		rig._process(step)
	var start: Vector3 = rig.camera.global_position
	assert_true(rig.focus_on(FAR_TARGET))
	var goal: Vector3 = rig.resolved_position()
	assert_gt(start.distance_to(goal), 5.0, "the camera has a way to go")
	assert_true(_crosses(start, goal), "the straight way from the approach crosses the machine's front")
	var cuts: int = 0
	var previous: Vector3 = start
	for i: int in 240:
		rig._process(step)
		var now: Vector3 = rig.camera.global_position
		if _crosses(previous, now):
			cuts += 1
			assert_almost_eq(now.distance_to(rig.resolved_position()), 0.0, 0.01, "frame %d: the step %s -> %s goes through a surface" % [i, previous, now])
		previous = now
	assert_gt(cuts, 0, "the blocked way was cut over")
	assert_almost_eq(rig.camera.global_position.distance_to(goal), 0.0, 0.02, "it got to the focus spot")
	rig.release_focus()
	cuts = 0
	for i: int in 240:
		rig._process(step)
		var now: Vector3 = rig.camera.global_position
		if _crosses(previous, now):
			cuts += 1
			assert_almost_eq(now.distance_to(player.eye.global_position), 0.0, 0.01, "return frame %d: the step %s -> %s goes through a surface" % [i, previous, now])
		previous = now
	assert_gt(cuts, 0, "the way back was cut over too")
	assert_almost_eq(rig.camera.global_position.distance_to(player.eye.global_position), 0.0, 0.02, "back at the eye")
	rig.set_process(true)


## True when the segment crosses a surface the camera keeps out of (either direction).
func _crosses(from: Vector3, to: Vector3) -> bool:
	if from.distance_to(to) < 0.0001:
		return false
	var space: PhysicsDirectSpaceState3D = _rig().get_world_3d().direct_space_state
	var there: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to, CameraRig.COLLISION_MASK)
	var back: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(to, from, CameraRig.COLLISION_MASK)
	return not space.intersect_ray(there).is_empty() or not space.intersect_ray(back).is_empty()
