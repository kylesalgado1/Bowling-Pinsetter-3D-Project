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
##   decides (STOP/RUN at STOP and the main power locked out, the step order).
## - Removal (Track 2 pivot record: linear +Y toward the mechanic, 0 to 0.10 m, removable,
##   detach_after_m 0.10): grabbed by its handles (two work handles at the record's handle points),
##   the core allows "remove", the guard slides straight back off its quick-locks over SLIDE_S and,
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

const COMPONENT: StringName = &"elevator.rear_guard"
const ELEVATOR: StringName = &"elevator.assembly"
const SLIDE_S: float = 0.5
const FALLBACK_TRAVEL_M: float = 0.10
## The handles' grab boxes (metres).
const HANDLE_SIZE: Vector3 = Vector3(0.14, 0.08, 0.08)
## Carried: this far in front of the eye and below it (metres).
const CARRY_AHEAD_M: float = 0.55
const CARRY_BELOW_M: float = 0.45
## A carried guard's lowest point stays this far above the floor under it (metres).
const CARRY_FLOOR_CLEARANCE_M: float = 0.03
## The aim ray counts as on the mount within this distance of the guard's place (metres).
const MOUNT_AIM_M: float = 0.35
## The set-aside spot on the mechanic floor behind the walkway (x, z; gameplay_assumption).
const SET_ASIDE_XZ: Vector2 = Vector2(-1.15, -22.3)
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
var _slide_t: float = 0.0
var _bodies: Dictionary = {}
var _local_box: AABB = AABB()


func setup(view: PinsetterView) -> void:
	_view = view
	name = "ElevatorRearGuard"
	guard = ComponentRegistry.node_of(COMPONENT)
	if guard == null:
		push_error("ElevatorRearGuard: elevator.rear_guard not registered")
		return
	_rest = guard.global_transform
	var pivot: Dictionary = ComponentRegistry.pivot_of(COMPONENT)
	var axis: Array = pivot.get("axis_vector", [0.0, 1.0, 0.0])
	# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
	_out = Vector3(float(axis[0]), float(axis[2]), -float(axis[1])).normalized()
	_travel_m = float(pivot.get("detach_after_m", (pivot.get("travel", {}) as Dictionary).get("max", FALLBACK_TRAVEL_M)))
	for body: Node in _guard_bodies():
		_bodies[body] = (body as CollisionObject3D).collision_layer
		body.set_meta(HandGrab.META_CARRY, self)
	_local_box = _mesh_box()
	for point: Variant in pivot.get("handles", []):
		var p: Array = point
		var world: Vector3 = Vector3(float(p[0]), float(p[2]), -float(p[1]))
		var local: Vector3 = guard.global_transform.affine_inverse() * world
		guard.add_child(StuckObject.work_handle(COMPONENT, &"remove", AABB(local - HANDLE_SIZE * 0.5, HANDLE_SIZE)))


## The core's connection_status now (true = on its mount).
func core_mounted() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return true
	return str(lane.physical_field(COMPONENT, ComponentStore.FIELD_CONNECTION)) != "disconnected"


## A load or a new lane: where the core says, at once.
func sync_from_core() -> void:
	if guard == null:
		return
	if core_mounted():
		place = Place.MOUNTED
		guard.global_transform = _rest
		_set_solid(true)
	elif place != Place.HELD:
		_lay_aside()


func reset() -> void:
	sync_from_core()


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if id != COMPONENT or field != ComponentStore.FIELD_CONNECTION or guard == null:
		return
	if str(value) == "disconnected" and place == Place.MOUNTED:
		place = Place.SLIDING_OFF
		_slide_t = 0.0
	elif str(value) != "disconnected" and place != Place.MOUNTED and place != Place.SLIDING_ON:
		place = Place.SLIDING_ON
		_slide_t = 0.0
		_set_solid(false)
		guard.global_transform = _rest.translated(_out * _travel_m)


## The mount's bounds (the guard on its place), world.
func mount_aabb() -> AABB:
	return _rest * _local_box


## The guard's bounds where it is now (world).
func world_box() -> AABB:
	return guard.global_transform * _local_box


## The guard's transform on its mount (world).
func mount_transform() -> Transform3D:
	return _rest


## How far the guard is from its mount along its slide (metres; 0 on the mount).
func slide_m() -> float:
	return (guard.global_position - _rest.origin).dot(_out) if guard != null else 0.0


func _physics_process(delta: float) -> void:
	if guard == null:
		return
	match place:
		Place.SLIDING_OFF:
			_slide_t = minf(_slide_t + delta / SLIDE_S, 1.0)
			guard.global_transform = _rest.translated(_out * _travel_m * _slide_t)
			if _slide_t >= 1.0:
				place = Place.LOOSE
				_view.part_detached.emit(COMPONENT, self)
				# Nobody took it into the hands: it is set aside on the floor.
				if place == Place.LOOSE:
					_lay_aside()
		Place.SLIDING_ON:
			_slide_t = minf(_slide_t + delta / SLIDE_S, 1.0)
			guard.global_transform = _rest.translated(_out * _travel_m * (1.0 - _slide_t))
			if _slide_t >= 1.0:
				place = Place.MOUNTED
				_set_solid(true)


# --- Carry protocol (HandGrab.KIND_CARRY) ---------------------------------------------------------

func carry_name() -> String:
	return "rear elevator guard"


## Only off its mount, lying loose, is it picked up (on its mount E selects it; its handles remove it).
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
	return guard.global_transform * _local_box.get_center()


func carry_follow(player: PlayerController) -> void:
	if player == null or player.eye == null:
		return
	var eye: Transform3D = player.eye.global_transform
	var yaw: Basis = Basis(Vector3.UP, eye.basis.get_euler().y)
	var centre: Vector3 = eye.origin + yaw * Vector3(0.0, -CARRY_BELOW_M, -CARRY_AHEAD_M)
	# The sheet held upright across the body, facing the player as it faces the mechanic on its mount.
	var basis: Basis = yaw * (Basis(Vector3.UP, PI) if _out.dot(Vector3.BACK) > 0.0 else Basis.IDENTITY) * _rest.basis
	var carried: Transform3D = Transform3D(basis, centre - basis * _local_box.get_center())
	# Held up clear of the floor the mechanic stands on (CARRY_FLOOR_CLEARANCE_M): crouched (eye 0.95 m)
	# the 1.8 m sheet is held higher than CARRY_BELOW_M under the eye, never into the floor.
	var lowest: float = (carried * _local_box).position.y
	var floor_y: float = player.global_position.y
	if lowest < floor_y + CARRY_FLOOR_CLEARANCE_M:
		carried.origin.y += floor_y + CARRY_FLOOR_CLEARANCE_M - lowest
	guard.global_transform = carried


func carry_put_down(player: PlayerController, hit: Dictionary) -> String:
	if place != Place.HELD:
		return ""
	if _aims_at_mount(player, hit):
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

func _aims_at_mount(player: PlayerController, hit: Dictionary) -> bool:
	if player == null or player.eye == null:
		return false
	var component: StringName = hit.get("component_id", &"")
	var box: AABB = mount_aabb()
	if hit.has("position"):
		var at: Vector3 = hit["position"]
		if at.distance_to(at.clamp(box.position, box.end)) <= MOUNT_AIM_M and (component == ELEVATOR or component == COMPONENT or String(component).begins_with("elevator.")):
			return true
	# Nothing hit near: the dot over the empty mount (the ray passes through where the guard goes).
	var from: Vector3 = player.eye.global_position
	var forward: Vector3 = -player.eye.global_basis.z
	var to_centre: Vector3 = box.get_center() - from
	var along: float = to_centre.dot(forward)
	return along > 0.0 and (from + forward * along).distance_to(box.get_center()) <= MOUNT_AIM_M + box.size.y * 0.5 and not hit.has("position")


## Reinstall: the reach is to the mount (not to the carried guard), then the core decides.
func _reinstall(player: PlayerController) -> String:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	if interaction == null:
		return "no interaction system"
	var refusal: String = mount_reach_refusal(player)
	if not refusal.is_empty():
		interaction.last_blocked_reason = refusal
		interaction.interaction_blocked.emit(COMPONENT, &"reinstall", refusal)
		return refusal
	interaction.select(COMPONENT)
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
	var target: Transform3D = _lying_at(floor_hit["position"] as Vector3, yaw)
	if _blocked(target, space, exclude):
		return "no room for the guard there"
	guard.global_transform = target
	place = Place.LOOSE
	_set_solid(true)
	return ""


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
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = (_local_box.size - Vector3.ONE * 0.01).max(Vector3.ONE * 0.005)
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = PUT_DOWN_MASK | PhysicsLayers.PLAYER
	query.exclude = exclude
	query.transform = Transform3D(target.basis, target * _local_box.get_center() + Vector3.UP * 0.01)
	return not space.intersect_shape(query, 1).is_empty()


func _lay_aside() -> void:
	var floor_y: float = ServiceAisle.prop_aabb(&"mechanic_floor").end.y if ServiceAisle.prop_aabb(&"mechanic_floor").size != Vector3.ZERO else -0.4318
	guard.global_transform = _lying_at(Vector3(SET_ASIDE_XZ.x, floor_y, SET_ASIDE_XZ.y), 0.0)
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
	for child: Node in guard.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = child as MeshInstance3D
		if mesh.mesh == null:
			continue
		var part: AABB = (inverse * mesh.global_transform) * mesh.get_aabb()
		box = part if not have else box.merge(part)
		have = true
	return box
