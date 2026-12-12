class_name CameraRig
extends Node3D
## The view camera (SPEC section 14, Track 3 deliverable 6). Group "camera_rig".
##
## - Normally it follows the active player's eye camera exactly.
## - focus_on(component_id) moves it smoothly to frame the component's world bounds
##   (ComponentRegistry.world_aabb) from the side it is already looking from. The camera is
##   collision-aware: a ray from the target toward the wanted camera spot (WORLD | TABLE, the
##   target's own bodies excluded) pulls the camera in front of anything in between, so it never
##   sits inside a wall or a machine part. A blocker nearer to the target than MIN_DISTANCE_M still
##   wins: the camera stays on the target's side of it.
## - The moves are swept too: each frame's step toward the focus spot (and back to the eye) is
##   ray-checked on the same layers, and a step that would cross a surface cuts straight to its
##   destination instead of flying through the wall or the masking unit.
## - While focused, holding orbit and moving the mouse (captured) or the right stick rotates the
##   camera around the component (the "rotate" and close-up view of SPEC section 12); the mouse
##   wheel zooms.
## - The player can always interrupt: any move input, cancel, or looking around without orbit
##   releases the focus and the camera returns to the player's eye. Polled move and stick input
##   is ignored while the interface holds the keyboard (UiRoot.is_capturing: a modal panel, a
##   text field), as for the Bowler and the PlayerController: typing a "w" or moving through a
##   menu with the arrow keys is not a request to leave the view.
## The camera never moves the player or a machine part (SPEC section 14).

signal focus_changed(component_id: StringName)

const GROUP: StringName = &"camera_rig"
## Smoothing rate of the move toward the focus spot and back (1/s, gameplay_assumption).
const SMOOTHING: float = 6.0
## How much bigger than the component's bounding sphere the framed view is.
const FRAME_MARGIN: float = 1.35
const MIN_DISTANCE_M: float = 0.25
const MAX_DISTANCE_M: float = 12.0
## Space kept between the camera and a blocking surface (metres).
const COLLISION_MARGIN_M: float = 0.08
const PITCH_LIMIT: float = deg_to_rad(80.0)
## Default viewing angle when the camera is at the target already.
const DEFAULT_PITCH: float = deg_to_rad(25.0)
const ORBIT_STICK_SPEED: float = 2.2
const STICK_DEADZONE: float = 0.2
const ZOOM_STEP: float = 0.1
const COLLISION_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.TABLE

var camera: Camera3D = null
var focused_id: StringName = &""
## The node whose global transform the camera follows when not focusing (the player's eye).
var follow_target: Node3D = null
## Yaw/pitch of the camera around the focus (radians), and the zoom factor of the framing.
var orbit_yaw: float = 0.0
var orbit_pitch: float = DEFAULT_PITCH
var zoom: float = 1.0

var _focusing: bool = false
var _returning: bool = false
var _center: Vector3 = Vector3.ZERO
var _distance: float = 1.0
var _excluded: Array[RID] = []


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.near = 0.03
	camera.far = 200.0
	# The eye's field of view (Config.fov_deg); _process keeps copying the eye's.
	camera.fov = Config.fov_deg
	add_child(camera)
	camera.current = true
	EventBus.lane_reset.connect(_on_lane_reset)


static func find(tree: SceneTree) -> CameraRig:
	return tree.get_first_node_in_group(GROUP) as CameraRig


func is_focusing() -> bool:
	return _focusing


## Frames a component. Returns false (and changes nothing) when it has no geometry in the scene.
func focus_on(component_id: StringName) -> bool:
	if not ComponentRegistry.has_component(component_id):
		return false
	var box: AABB = ComponentRegistry.world_aabb(component_id)
	var nodes: Array[Node3D] = ComponentRegistry.resolve(component_id)
	if nodes.is_empty():
		return false
	_center = box.get_center()
	_distance = frame_distance(box)
	_excluded = _bodies_of(component_id)
	var offset: Vector3 = camera.global_position - _center
	if offset.length() < 0.01:
		orbit_yaw = 0.0
		orbit_pitch = DEFAULT_PITCH
	else:
		orbit_yaw = atan2(offset.x, offset.z)
		orbit_pitch = clampf(asin(clampf(offset.normalized().y, -1.0, 1.0)), -PITCH_LIMIT, PITCH_LIMIT)
	zoom = 1.0
	_focusing = true
	_returning = false
	var changed: bool = focused_id != component_id
	focused_id = component_id
	if changed:
		focus_changed.emit(component_id)
		EventBus.camera_target_changed.emit(component_id)
	return true


## Back to the player's view (smoothly). Safe to call when not focusing.
func release_focus() -> void:
	if not _focusing:
		return
	_focusing = false
	_returning = true
	focused_id = &""
	_excluded = []
	focus_changed.emit(&"")
	EventBus.camera_target_changed.emit(&"")


## Rotates the view around the focus (radians).
func orbit(delta_yaw: float, delta_pitch: float) -> void:
	orbit_yaw = wrapf(orbit_yaw + delta_yaw, -PI, PI)
	orbit_pitch = clampf(orbit_pitch + delta_pitch, -PITCH_LIMIT, PITCH_LIMIT)


## Camera distance that fits the box's bounding sphere in the view.
func frame_distance(box: AABB) -> float:
	var radius: float = maxf(box.size.length() * 0.5, 0.05)
	var half_fov: float = deg_to_rad(camera.fov * 0.5) if camera != null else deg_to_rad(35.0)
	return clampf(radius * FRAME_MARGIN / sin(half_fov), MIN_DISTANCE_M, MAX_DISTANCE_M)


## Where the camera would sit with nothing in the way.
func desired_position() -> Vector3:
	var direction: Vector3 = Vector3(sin(orbit_yaw) * cos(orbit_pitch), sin(orbit_pitch), cos(orbit_yaw) * cos(orbit_pitch))
	return _center + direction * _distance * zoom


## Where the camera goes: the desired spot, pulled in toward the target when something blocks
## the line from the target to it.
func resolved_position() -> Vector3:
	var desired: Vector3 = desired_position()
	var world: World3D = get_world_3d()
	if world == null:
		return desired
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(_center, desired, COLLISION_MASK, _excluded)
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return desired
	var hit_position: Vector3 = hit["position"]
	var toward: Vector3 = (desired - _center).normalized()
	var hit_distance: float = _center.distance_to(hit_position)
	# In front of the blocker by the margin; a blocker closer than the margin keeps the camera
	# halfway to it. MIN_DISTANCE_M is a framing floor only, never a reason to pass a surface.
	var reach: float = maxf(hit_distance - COLLISION_MARGIN_M, hit_distance * 0.5)
	return _center + toward * reach


## The focus centre (world).
func focus_center() -> Vector3:
	return _center


func _process(delta: float) -> void:
	if _focusing:
		_read_interrupts(delta)
	var weight: float = 1.0 - exp(-SMOOTHING * delta)
	if _focusing:
		var target: Vector3 = resolved_position()
		var step: Vector3 = camera.global_position.lerp(target, weight)
		camera.global_position = target if _step_blocked(camera.global_position, step) else step
		if camera.global_position.distance_to(_center) > 0.001:
			camera.look_at(_center, _up_for(_center - camera.global_position))
		return
	if follow_target == null or not is_instance_valid(follow_target) or not follow_target.is_inside_tree():
		follow_target = _player_eye()
	if follow_target == null:
		return
	var goal: Transform3D = follow_target.global_transform
	if _returning:
		var current: Transform3D = camera.global_transform
		var blended: Transform3D = current.interpolate_with(goal, weight)
		if _step_blocked(current.origin, blended.origin):
			blended = goal
		camera.global_transform = blended
		if blended.origin.distance_to(goal.origin) < 0.01:
			_returning = false
	else:
		camera.global_transform = goal
	var eye_camera: Camera3D = follow_target as Camera3D
	if eye_camera != null:
		camera.fov = eye_camera.fov


## True when the straight step from `from` to `to` (plus the collision margin) crosses a surface on
## COLLISION_MASK. Every body counts, the focused part's own too: a step through it is a clip.
func _step_blocked(from: Vector3, to: Vector3) -> bool:
	var world: World3D = get_world_3d()
	var offset: Vector3 = to - from
	if world == null or offset.length() < 0.0001:
		return false
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to + offset.normalized() * COLLISION_MARGIN_M, COLLISION_MASK)
	return not world.direct_space_state.intersect_ray(query).is_empty()


func _read_interrupts(delta: float) -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null and ui.is_capturing():
		return
	for action: StringName in [&"move_forward", &"move_back", &"move_left", &"move_right"]:
		if Input.is_action_pressed(action):
			release_focus()
			return
	var stick: Vector2 = Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down", STICK_DEADZONE)
	if stick == Vector2.ZERO:
		return
	if Input.is_action_pressed(&"orbit"):
		orbit(-stick.x * ORBIT_STICK_SPEED * delta, stick.y * ORBIT_STICK_SPEED * delta)
	else:
		release_focus()


func _unhandled_input(event: InputEvent) -> void:
	if not _focusing:
		return
	if event.is_action_pressed(&"cancel"):
		release_focus()
		get_viewport().set_input_as_handled()
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if Input.is_action_pressed(&"orbit"):
			orbit(-motion.relative.x * Config.mouse_sensitivity, motion.relative.y * Config.mouse_sensitivity)
			get_viewport().set_input_as_handled()
		else:
			release_focus()
		return
	var wheel: InputEventMouseButton = event as InputEventMouseButton
	if wheel != null and wheel.pressed and Input.is_action_pressed(&"orbit"):
		if wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = clampf(zoom - ZOOM_STEP, 0.3, 2.5)
			get_viewport().set_input_as_handled()
		elif wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = clampf(zoom + ZOOM_STEP, 0.3, 2.5)
			get_viewport().set_input_as_handled()


func _player_eye() -> Camera3D:
	var player: PlayerController = PlayerController.find(get_tree())
	return player.eye if player != null else null


## Collision bodies that belong to the component (its own __col bodies, members' for a group):
## the ray starts inside them, so they must not count as blockers.
func _bodies_of(component_id: StringName) -> Array[RID]:
	var result: Array[RID] = []
	for node: Node3D in ComponentRegistry.resolve(component_id):
		var own: StringName = ComponentRegistry.component_of(node)
		var bodies: Array[Node] = node.find_children("*", "CollisionObject3D", true, false)
		if node is CollisionObject3D:
			bodies.append(node)
		for body: Node in bodies:
			var owner_id: StringName = ComponentRegistry.component_of(body)
			if owner_id == own or ComponentRegistry.members_of(component_id).has(String(owner_id)):
				result.append((body as CollisionObject3D).get_rid())
	return result


static func _up_for(forward: Vector3) -> Vector3:
	return Vector3.FORWARD if absf(forward.normalized().dot(Vector3.UP)) > 0.98 else Vector3.UP


func _on_lane_reset() -> void:
	release_focus()
