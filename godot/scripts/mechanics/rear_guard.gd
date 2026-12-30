class_name ElevatorRearGuard
extends Node3D
## The guard over the back of the elevator (elevator.rear_guard; GS-X OM bb_om_47_902005_gbr p.38,
## "Clearing an Elevator Jam": step 2 "Remove the guard from the back of the elevator assembly",
## step 5 "Re-install all guards"; OM p.12 item 3). Owned by PinsetterView; a carriable part for
## HandGrab (KIND_CARRY).
##
## - Its place is the core's: connection_status "connected" is on its mount, "disconnected" is off.
##   The scene never changes it: the hands send "remove" and "reinstall" (EJ.json steps
##   remove_rear_elevator_guard / reinstall_rear_elevator_guard) and the core's RepairValidator
##   checks the virtual STOP control and step order.
## - Removal (Track 2 pivot record: linear +Y toward the mechanic, 0 to 0.10 m, removable,
##   detach_after_m 0.10): grabbed by its handles or directly on its panel during EJ,
##   the core allows "remove", the guard slides straight back along its quick-locks and,
##   free at 0.10 m, comes into both hands when the player removed it, by its handles or from the
##   action menu (PinsetterView.part_detached; player_refusal asks for free hands first). Otherwise
##   (a sandbox repair, a load) it lies at the set-aside spot on the mechanic floor. Reinstall from
##   the action menu is refused unless the guard is in the hands within arm's reach of its mount
##   (player_refusal), as the put-down on the mount.
## - Carried: in front of the player at waist height. Put down: flat on a floor (HandGrab's floors),
##   where its box fits (a shape query against the world and the machine), else refused and kept in
##   the hands. Reinstall: aimed at its mount (the ray on the elevator's back or the guard's own
##   place) within arm's reach of the mount itself (never of the carried guard), it is "reinstall"
##   through the core; allowed, it slides back on its quick-locks from 0.10 m.
## - A load or a new lane puts it where the core says: on its mount, or at the set-aside spot.
## Every place, speed and pose here is gameplay_assumption (OM p.38 gives the order, not the moves).

signal slide_changed(fraction: float)

const COMPONENT: StringName = &"elevator.rear_guard"
## Effective panel mass, two-handed pull and resistance along the lock pins.
const PANEL_KG := 12.0
const PULL_N := 36.0
const DRAG_NS_M := 100.0
const FALLBACK_TRAVEL_M: float = 0.10
## The handles' grab boxes (metres).
const HANDLE_SIZE: Vector3 = Vector3(0.14, 0.08, 0.08)
## Carried: this far in front of the eye and below it (metres).
const CARRY_AHEAD_M: float = 0.55
const CARRY_BELOW_M: float = 0.45
## A carried guard's lowest point stays this far above the floor under it (metres).
const CARRY_FLOOR_CLEARANCE_M: float = 0.03
## Small tolerance around the empty opening when aiming for the quick-locks.
const MOUNT_AIM_M := 0.065
## Put down this far in front of the player's feet (metres).
const PUT_DOWN_AHEAD_M: float = 0.95
const PUT_DOWN_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.TABLE

enum Place { MOUNTED, SLIDING_OFF, LOOSE, HELD, SLIDING_ON }

var place: Place = Place.MOUNTED
var guard: Node3D = null

var _view: PinsetterView = null
var _rest: Transform3D = Transform3D.IDENTITY
var _out: Vector3 = Vector3(0.0, 0.0, -1.0)
var _travel_m: float = FALLBACK_TRAVEL_M
var _slide_speed := 0.0
var _panel: RigidBody3D
var _bodies: Dictionary = {}
var _local_box: AABB = AABB()
var _sheet := BoxShape3D.new()


func setup(view: PinsetterView) -> void:
	_view = view
	name = "ElevatorRearGuard"
	guard = view._rig_node(COMPONENT)
	if guard == null:
		push_error("ElevatorRearGuard: elevator.rear_guard not registered")
		return
	_rest = guard.global_transform
	var pivot: Dictionary = ComponentRegistry.pivot_of(COMPONENT)
	var axis: Array = pivot.get("axis_vector", [0.0, 1.0, 0.0])
	# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
	_out = Vector3(float(axis[0]), float(axis[2]), -float(axis[1])).normalized()
	_travel_m = float(pivot.get("detach_after_m", (pivot.get("travel", {}) as Dictionary).get("max", FALLBACK_TRAVEL_M)))
	# ComponentStateView sees the registered root, while the aim ray hits its bodies.
	guard.set_meta(HandGrab.META_CARRY, self)
	for body: Node in _guard_bodies():
		if body is RigidBody3D:
			_panel = body
		_bodies[body] = (body as CollisionObject3D).collision_layer
		body.set_meta(HandGrab.META_CARRY, self)
		body.set_meta(StuckObject.META_GRAB_COMPONENT, String(view.part_id(COMPONENT)))
		body.set_meta(StuckObject.META_GRAB_INTERACTION, "remove")
	_local_box = _mesh_box()
	_sheet.size = _local_box.size
	for point: Variant in pivot.get("handles", []):
		var p: Array = point
		var world: Vector3 = Vector3(float(p[0]) + MachinePairAssembly.center(view.number - 1), float(p[2]), -float(p[1]))
		var local: Vector3 = guard.global_transform.affine_inverse() * world
		guard.add_child(StuckObject.work_handle(view.part_id(COMPONENT), &"remove", AABB(local - HANDLE_SIZE * 0.5, HANDLE_SIZE)))


## The core's connection_status now (true = on its mount).
func core_mounted() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return true
	return str(_view.physical(COMPONENT, ComponentStore.FIELD_CONNECTION)) != "disconnected"


## A load or a new lane: where the core says, at once.
func sync_from_core() -> void:
	if guard == null:
		return
	_slide_speed = 0.0
	if core_mounted():
		place = Place.MOUNTED
		guard.global_transform = _rest
		_set_solid(true)
		slide_changed.emit(0.0)
	elif place != Place.HELD:
		_lay_aside()
		slide_changed.emit(1.0)
	if _panel != null:
		_panel.reset_bearing()


func reset() -> void:
	sync_from_core()


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if id != COMPONENT or field != ComponentStore.FIELD_CONNECTION or guard == null:
		return
	if str(value) == "disconnected" and place in [Place.MOUNTED, Place.SLIDING_ON]:
		place = Place.SLIDING_OFF
	elif str(value) != "disconnected" and place != Place.MOUNTED and place != Place.SLIDING_ON:
		# A loose panel must first engage the ends of the lock pins. A
		# panel still on them can reverse without changing pose or speed.
		if place != Place.SLIDING_OFF:
			guard.global_transform = _rest.translated(_out * _travel_m)
		place = Place.SLIDING_ON
		_set_solid(false)


## The mount's bounds (the guard on its place), world.
func mount_aabb() -> AABB:
	return _rest * _local_box


## The guard's bounds where it is now (world).
func world_box() -> AABB:
	return (_panel.global_transform if _panel != null else guard.global_transform) * _local_box


## Release and arrival are different events on an inertial sheet.
func at_rest() -> bool:
	if _panel == null:
		return false
	var pose := guard.global_transform
	return _panel.global_position.distance_to(pose.origin) < 0.001 \
		and _panel.global_basis.get_rotation_quaternion().angle_to(pose.basis.get_rotation_quaternion()) < 0.002 \
		and _panel.linear_velocity.length() < 0.005 and _panel.angular_velocity.length() < 0.01


## The guard's transform on its mount (world).
func mount_transform() -> Transform3D:
	return _rest


## How far the guard is from its mount along its slide (metres; 0 on the mount).
func slide_m() -> float:
	return (guard.global_position - _rest.origin).dot(_out) if guard != null else 0.0


func _physics_process(delta: float) -> void:
	if guard == null or place not in [Place.SLIDING_OFF, Place.SLIDING_ON]:
		return
	# The four parallel lock pins constrain the panel to one degree of
	# freedom. Only the end stops dissipate all remaining momentum.
	var outward := place == Place.SLIDING_OFF
	var force := PULL_N if outward else -PULL_N
	_slide_speed += (force - DRAG_NS_M * _slide_speed) * delta / PANEL_KG
	var travel := clampf(slide_m() + _slide_speed * delta, 0.0, _travel_m)
	guard.global_transform = _rest.translated(_out * travel)
	slide_changed.emit(travel / _travel_m)
	if travel > 0.0 and travel < _travel_m:
		return
	_slide_speed = 0.0
	if outward and travel == _travel_m:
		place = Place.LOOSE
		_view.part_detached.emit(_view.part_id(COMPONENT), self)
		if place == Place.LOOSE:
			_lay_aside()
	elif not outward and travel == 0.0:
		place = Place.MOUNTED
		_set_solid(true)


# --- Carry protocol (HandGrab.KIND_CARRY) ---------------------------------------------------------

func carry_name() -> String:
	return "rear elevator guard"


## During EJ, the panel and its two small handles send the same removal request.
## Free maintenance also permits removal after a deliberate STOP.
func offers_removal() -> bool:
	if place != Place.MOUNTED:
		return false
	var lane := LaneController.find(get_tree())
	return lane != null and (lane.machine(_view.number).permits_lift_inspection() \
		or (lane.is_case_open(_view.number) and lane.case_code(_view.number) == "EJ"))


func carry_available() -> bool:
	return place == Place.LOOSE


func carry_pick_up(player: PlayerController) -> String:
	if place != Place.LOOSE:
		return "the guard is on its mount: grab its handles to remove it" if place == Place.MOUNTED else "the guard is moving"
	if player != null and player.is_prone():
		return "you cannot lift the guard lying down: get up first"
	place = Place.HELD
	_set_solid(false)
	return ""


func carry_is_held() -> bool:
	return place == Place.HELD


func carry_span() -> float:
	return 0.5


func carry_grip_point() -> Vector3:
	return (_panel.global_transform if _panel != null else guard.global_transform) * _local_box.get_center()


func carry_follow(player: PlayerController) -> void:
	if player == null or player.eye == null:
		return
	var eye: Transform3D = player.eye.global_transform
	var yaw: Basis = Basis(Vector3.UP, eye.basis.get_euler().y)
	var centre := eye.origin + Vector3.DOWN * CARRY_BELOW_M
	# The sheet held upright across the body, facing the player as it faces the mechanic on its mount.
	var basis: Basis = yaw * (Basis(Vector3.UP, PI) if _out.dot(Vector3.BACK) > 0.0 else Basis.IDENTITY) * _rest.basis
	var carried: Transform3D = Transform3D(basis, centre - basis * _local_box.get_center())
	# Held up clear of the floor the mechanic stands on (CARRY_FLOOR_CLEARANCE_M): crouched (eye 0.95 m)
	# the full sheet is held higher than CARRY_BELOW_M under the eye, never into the floor.
	var lowest: float = (carried * _local_box).position.y
	var floor_y: float = player.global_position.y
	if lowest < floor_y + CARRY_FLOOR_CLEARANCE_M:
		carried.origin.y += floor_y + CARRY_FLOOR_CLEARANCE_M - lowest
	# The actual carried body is off the aim ray. Sweep the whole upright
	# sheet so the player pulls it closer when approaching a wall.
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _sheet
	query.collision_mask = PUT_DOWN_MASK
	query.exclude = _own_rids()
	query.transform = Transform3D(basis, carried * _local_box.get_center())
	query.motion = -yaw.z * CARRY_AHEAD_M
	query.margin = 0.005
	var free := get_world_3d().direct_space_state.cast_motion(query)
	if not free.is_empty():
		carried.origin += query.motion * free[0]
	guard.global_transform = carried


func carry_put_down(player: PlayerController, hit: Dictionary) -> String:
	if place != Place.HELD:
		return ""
	if aims_at_mount(player, hit):
		return _reinstall(player)
	return _put_on_floor(player, hit)


func carry_cancel() -> void:
	if place == Place.HELD:
		_lay_aside()


## Why the player's eye is not within arm's reach of the mount ("" when it is).
func mount_reach_refusal(player: PlayerController) -> String:
	if player == null or player.eye == null:
		return "no player"
	var box: AABB = mount_aabb()
	var eye: Vector3 = player.eye.global_position
	var distance: float = eye.distance_to(eye.clamp(box.position, box.end))
	if distance > InteractionSystem.HAND_REACH_M:
		return "the guard's mount is out of reach (%.1f m away; arm's reach %.1f m): step closer" % [distance, InteractionSystem.HAND_REACH_M]
	return ""


## The player's remove / reinstall on the guard, whichever way it was chosen (its handles, the
## action menu; InteractionSystem.perform_by_player): the guard comes off into both hands, so the
## hands must be free; it goes back on only from the hands, within arm's reach of its mount. ""
## lets the core decide.
func player_refusal(interaction: StringName, player: PlayerController) -> String:
	match interaction:
		&"remove":
			var hand: HandGrab = HandGrab.find(get_tree())
			if place == Place.MOUNTED and hand != null and hand.is_holding():
				return "your hands are full: put down what you hold first (the guard comes off into both hands)"
			if place == Place.MOUNTED and player != null and player.is_prone():
				return "you cannot take the guard off lying down: get up first"
		&"reinstall":
			if place == Place.MOUNTED or place == Place.SLIDING_ON:
				return ""
			if place != Place.HELD:
				return "pick the guard up and carry it to its mount first"
			return mount_reach_refusal(player)
	return ""


# --- Internals ------------------------------------------------------------------------------------

func aims_at_mount(player: PlayerController, hit: Dictionary) -> bool:
	if player == null or player.eye == null:
		return false
	# The ray through an empty mount may hit a shovel, the far wall or
	# nothing. Test this guard's actual opening up to the first obstacle.
	var from := player.eye.global_position
	var to: Vector3 = hit.get("position", from - player.eye.global_basis.z * InteractionSystem.POINT_RANGE_M)
	return mount_aabb().grow(MOUNT_AIM_M).intersects_segment(from, to) != null


## Reinstall: the reach is to the mount (not to the carried guard), then the core decides.
func _reinstall(player: PlayerController) -> String:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	if interaction == null:
		return "no interaction system"
	var refusal: String = mount_reach_refusal(player)
	if not refusal.is_empty():
		interaction.last_blocked_reason = refusal
		interaction.interaction_blocked.emit(_view.part_id(COMPONENT), &"reinstall", refusal)
		return refusal
	interaction.select(_view.part_id(COMPONENT))
	var result: InteractionResult = interaction.perform(&"reinstall")
	if not result.allowed:
		return result.reason
	# The core put it back on (component_state_changed -> SLIDING_ON).
	return ""


## Down flat on the floor PUT_DOWN_AHEAD_M in front of the player, across the view.
func _put_on_floor(player: PlayerController, _hit: Dictionary) -> String:
	var world: World3D = get_world_3d()
	if world == null or player == null or player.eye == null:
		return "nothing to set it on"
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var exclude: Array[RID] = _own_rids()
	exclude.append(player.get_rid())
	var yaw: float = player.eye.global_basis.get_euler().y
	var spot: Vector3 = player.global_position + Basis(Vector3.UP, yaw) * Vector3(0.0, 0.0, -PUT_DOWN_AHEAD_M)
	# Nothing between the hands and the spot (it is not passed through the machine).
	var sight: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(player.global_position + Vector3.UP * 0.9, spot + Vector3.UP * 0.25, PUT_DOWN_MASK)
	sight.exclude = exclude
	if not space.intersect_ray(sight).is_empty():
		return "something is in the way: no room for the guard there"
	var floor_hit: Dictionary = _floor_below(spot + Vector3.UP * 0.5, space, exclude)
	if floor_hit.is_empty() or absf((floor_hit["position"] as Vector3).y - player.global_position.y) > 0.6:
		return "no floor there to set the guard on"
	var refusal: String = HandGrab.put_down_refusal(floor_hit)
	if not refusal.is_empty():
		return refusal
	if (floor_hit["normal"] as Vector3).y < HandGrab.PLACE_MIN_NORMAL_Y:
		return "not level there: put it on a floor"
	# On the floor the mechanic stands on, or a building floor (not into the machine or its pit).
	var standing: Dictionary = _floor_below(player.global_position + Vector3.UP * 0.2, space, exclude)
	var floor_body: Object = floor_hit.get("collider")
	if not (not standing.is_empty() and standing.get("collider") == floor_body) and not ComponentRegistry.component_of(floor_body as Node).is_empty():
		return "not into the machine: set the guard down on the floor you stand on"
	# Adjacent panels can overlap by a few centimetres. Allow a small
	# sideways adjustment on the same floor before releasing the sheet.
	var across := Basis(Vector3.UP, yaw).x
	for offset: float in [0.0, 0.10, -0.10, 0.20, -0.20]:
		var target := _lying_at((floor_hit.position as Vector3) + across * offset, yaw)
		if not _blocked(target, space, exclude):
			_lay_down(target)
			return ""
	# The taller covers span more than one lane when laid across the
	# aisle. Turn lengthwise around the near edge if the same floor
	# supports the far end and the entire sheet still fits.
	var size := mount_aabb().size
	var ahead := -Basis(Vector3.UP, yaw).z
	var centre := (floor_hit.position as Vector3) + ahead * (0.5 * (size.y - size.x))
	var end := _floor_below(centre + ahead * (size.y * 0.5) + Vector3.UP * 0.5, space, exclude)
	if end.get("collider") == floor_body and absf(end.position.y - centre.y) < 0.005:
		var target := _lying_at(centre, yaw + PI * 0.5)
		if not _blocked(target, space, exclude):
			_lay_down(target)
			return ""
	return "no room for the guard there"


func _floor_below(from: Vector3, space: PhysicsDirectSpaceState3D, exclude: Array[RID]) -> Dictionary:
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0, PUT_DOWN_MASK)
	query.exclude = exclude
	return space.intersect_ray(query)


## The guard lying flat (its sheet horizontal) on a floor point, its long side across the yaw.
func _lying_at(point: Vector3, yaw: float) -> Transform3D:
	# Tip the mounted guard back by a quarter turn so its sheet lies down, then turn it to the yaw.
	var flat: Basis = Basis(Vector3.UP, yaw + PI / 2.0) * Basis(Vector3.RIGHT, -PI / 2.0) * _rest.basis
	var box: AABB = Transform3D(flat, Vector3.ZERO) * _local_box
	var lift: float = -box.position.y + 0.005
	var centre_offset: Vector3 = Vector3(box.get_center().x, 0.0, box.get_center().z)
	return Transform3D(flat, point - centre_offset + Vector3.UP * lift)


func _blocked(target: Transform3D, space: PhysicsDirectSpaceState3D, exclude: Array[RID]) -> bool:
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = _sheet
	query.collision_mask = PUT_DOWN_MASK | PhysicsLayers.PLAYER
	query.exclude = exclude
	query.transform = Transform3D(target.basis, target * _local_box.get_center())
	return not space.intersect_shape(query, 1).is_empty()


func _lay_aside() -> void:
	# The sheets are wider than the gap between lanes 2 and 3.
	# Park lengthwise behind their own machines, with room to crouch beside each.
	var floor_box := ServiceAisle.prop_aabb(&"mechanic_floor")
	var walkway := ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var point := Vector3(mount_aabb().get_center().x, floor_box.end.y, walkway.position.z - 1.25)
	var space := get_world_3d().direct_space_state
	var exclude := _own_rids()
	for back: float in [0.0, 1.9]:
		for side: float in [0.0, -0.45, 0.45]:
			var target := _lying_at(point + Vector3(side, 0.0, -back), PI * 0.5)
			if not _blocked(target, space, exclude):
				_lay_down(target)
				return
	# A crowded room must still leave the detached guard on the floor.
	_lay_down(_lying_at(point, PI * 0.5))


func _lay_down(target: Transform3D) -> void:
	guard.global_transform = target
	place = Place.LOOSE
	_set_solid(true)


func _set_solid(on: bool) -> void:
	for body: Variant in _bodies:
		if is_instance_valid(body):
			(body as CollisionObject3D).collision_layer = int(_bodies[body]) if on else 0
	# The handles are only for removal: off the ray once it is off its mount.
	for handle: Node in guard.get_children():
		if handle is StaticBody3D and handle.has_meta(StuckObject.META_WORK):
			(handle as StaticBody3D).collision_layer = PhysicsLayers.PICKABLE if place == Place.MOUNTED else 0


func _own_rids() -> Array[RID]:
	var result: Array[RID] = []
	for body: Variant in _bodies:
		if is_instance_valid(body):
			result.append((body as CollisionObject3D).get_rid())
	return result


## The guard's collision bodies (its <id>__col bodies under its node; not the work handles).
func _guard_bodies() -> Array[Node]:
	var found: Array[Node] = []
	for body: Node in guard.find_children("*", "CollisionObject3D", true, false):
		if not body.has_meta(StuckObject.META_WORK):
			found.append(body)
	return found


func _mesh_box() -> AABB:
	var have: bool = false
	var box: AABB = AABB()
	var inverse: Transform3D = guard.global_transform.affine_inverse()
	# The frame is the root mesh. Its children only cover the inner panel.
	for mesh: MeshInstance3D in ComponentRegistry.meshes_of(_view.part_id(COMPONENT)):
		if mesh.mesh == null:
			continue
		var part: AABB = (inverse * mesh.global_transform) * mesh.get_aabb()
		box = part if not have else box.merge(part)
		have = true
	return box
