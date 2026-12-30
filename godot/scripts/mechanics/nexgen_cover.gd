class_name NexgenCover
extends Node3D
## The Nexgen controller box's front cover (Track 2: nexgen.assembly__mesh_01, "removable by the
## game to reach the PCBs", tools/blender/pinsetter/nexgen.py). The CPU PCB sits on the box's back
## wall behind it (OSM bb_osm_47_902735_000 p.3-13 Figure 3-7), so with the cover on, nothing inside
## the box is under the dot: the cover has a WORLD collider over the box's open front and stops the
## view ray, the player and the camera. Owned by PinsetterView; a carriable part for HandGrab
## (KIND_CARRY).
##
## - E on the cover (within arm's reach, HandGrab) takes it off the box into both hands. It has no
##   registry id of its own (it is part of nexgen.assembly) and no procedure step names it, so taking
##   it off is a scene act only: the core's state does not change and nothing is decided by it. It
##   only opens the box to sight and to the hands.
## - Carried upright in front of the player. Put down (E): aimed at the box's open front within
##   arm's reach of it, it goes back on; else it is laid flat on the floor in front of the feet where
##   its sheet fits (a shape query): a floor HandGrab allows, or the lane or pin deck in front of the
##   machine, where a mechanic working there stands (LANE_FLOORS). Refused, it stays in the hands.
## - While it is off the box, the mechanic does not go back to bowling (PlayerController.set_role):
##   a cover on the lane is in the ball's way.
## - A lane reset or a load, or a role change while it is carried (HandGrab carry_cancel), puts it
##   back on the box: a cover off is not saved.
## Every place, size and pose here is gameplay_assumption (the manuals give no cover procedure; how
## it is fastened is not modelled: it comes off by hand).

const GROUP: StringName = &"nexgen_cover"
const ASSEMBLY: StringName = &"nexgen.assembly"
const COVER_MESH_SUFFIX: String = "__mesh_01"
## Carried: this far in front of the eye and below it (metres).
const CARRY_AHEAD_M: float = 0.5
const CARRY_BELOW_M: float = 0.4
## Laid down this far in front of the player's feet (metres).
const PUT_DOWN_AHEAD_M: float = 0.75
## The aim counts as on the box's front within this distance of the cover's place (metres).
const MOUNT_AIM_M: float = 0.25
const PUT_DOWN_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.TABLE
## Where a mechanic working in front of the machine lays it (see the header).
const LANE_FLOORS: Array[StringName] = [&"lane.playing_surface", &"lane.pin_deck"]

enum Place { MOUNTED, HELD, LOOSE }

var place: Place = Place.MOUNTED
var pair_first: int = 1
## The cover's mesh (moved with the cover) and its collider (a child of it).
var cover: MeshInstance3D = null
const Link := preload("res://scripts/mechanics/shaft_link.gd")
var body: Link

var _rest: Transform3D = Transform3D.IDENTITY
var _local_box: AABB = AABB()


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree, number: int = 1) -> NexgenCover:
	for item: NexgenCover in tree.get_nodes_in_group(GROUP):
		if item.pair_first == number - ((number - 1) % 2):
			return item
	return null


func setup(number: int = 1) -> void:
	pair_first = number
	name = "NexgenCover"
	for mesh: MeshInstance3D in ComponentRegistry.meshes_of(ComponentRegistry.mounted_id(ASSEMBLY, pair_first)):
		if String(mesh.name).ends_with(COVER_MESH_SUFFIX) and mesh.mesh != null:
			cover = mesh
	if cover == null:
		push_warning("NexgenCover: no %s%s mesh; the box stays open" % [ASSEMBLY, COVER_MESH_SUFFIX])
		return
	_rest = cover.global_transform
	_local_box = cover.get_aabb()
	body = Link.new()
	body.name = "NexgenCoverBody"
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	body.set_meta(HandGrab.META_CARRY, self)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = _local_box.size.max(Vector3.ONE * 0.004)
	shape.shape = box
	shape.position = _local_box.get_center()
	body.add_child(shape)
	cover.add_child(body)
	body.install(2.0, 0.12, Transform3D.IDENTITY, true)


## True while the cover is on the box.
func is_mounted() -> bool:
	return place == Place.MOUNTED


## The cover's place on the box (world bounds).
func mount_aabb() -> AABB:
	return _rest * _local_box


## A new lane or a load: back on the box.
func reset() -> void:
	_mount()
	if body != null:
		body.reset_bearing()


# --- Carry protocol (HandGrab.KIND_CARRY) ---------------------------------------------------------

func carry_name() -> String:
	return "Nexgen front cover"


func carry_available() -> bool:
	return cover != null and place != Place.HELD


func carry_pick_up(_player: PlayerController) -> String:
	if cover == null:
		return "no cover"
	place = Place.HELD
	body.collision_layer = 0
	return ""


func carry_is_held() -> bool:
	return place == Place.HELD


func carry_span() -> float:
	return 0.4


func carry_grip_point() -> Vector3:
	return body.global_transform * _local_box.get_center()


## Upright across the body, its outer face toward the player as on the box (seen from the front).
func carry_follow(player: PlayerController) -> void:
	if player == null or player.eye == null or cover == null:
		return
	var eye: Transform3D = player.eye.global_transform
	var yaw: Basis = Basis(Vector3.UP, eye.basis.get_euler().y)
	var centre: Vector3 = eye.origin + yaw * Vector3(0.0, -CARRY_BELOW_M, -CARRY_AHEAD_M)
	var basis: Basis = yaw * _rest.basis
	cover.global_transform = Transform3D(basis, centre - basis * _local_box.get_center())


func carry_put_down(player: PlayerController, hit: Dictionary) -> String:
	if place != Place.HELD:
		return ""
	if _aims_at_mount(player, hit):
		var eye: Vector3 = player.eye.global_position
		var box: AABB = mount_aabb()
		var distance: float = eye.distance_to(eye.clamp(box.position, box.end))
		if distance > InteractionSystem.HAND_REACH_M:
			return "the Nexgen box is out of reach (%.1f m away; arm's reach %.1f m): step closer" % [distance, InteractionSystem.HAND_REACH_M]
		_mount()
		return ""
	return _lay_down(player)


func carry_cancel() -> void:
	if place == Place.HELD:
		_mount()


# --- Internals ------------------------------------------------------------------------------------

func _mount() -> void:
	if cover == null:
		return
	cover.global_transform = _rest
	place = Place.MOUNTED
	body.collision_layer = PhysicsLayers.WORLD


func _aims_at_mount(player: PlayerController, hit: Dictionary) -> bool:
	if player == null or player.eye == null:
		return false
	var box: AABB = mount_aabb()
	if hit.has("position"):
		var at: Vector3 = hit["position"]
		return at.distance_to(at.clamp(box.position, box.end)) <= MOUNT_AIM_M and String(hit.get("component_id", &"")).begins_with("nexgen.")
	return false


## Flat on the floor PUT_DOWN_AHEAD_M in front of the feet, its long side across the view.
func _lay_down(player: PlayerController) -> String:
	var world: World3D = get_world_3d()
	if world == null or player == null or player.eye == null:
		return "nothing to set it on"
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var exclude: Array[RID] = [body.get_rid(), player.get_rid()]
	var yaw: float = player.eye.global_basis.get_euler().y
	var spot: Vector3 = player.global_position + Basis(Vector3.UP, yaw) * Vector3(0.0, 0.0, -PUT_DOWN_AHEAD_M)
	# Nothing between the hands and the spot (it is not passed through a wall or the machine).
	var sight: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(player.global_position + Vector3.UP * 0.3, spot + Vector3.UP * 0.1, PUT_DOWN_MASK)
	sight.exclude = exclude
	if not space.intersect_ray(sight).is_empty():
		return "something is in the way: no room for the cover there"
	var down: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 0.4, spot + Vector3.DOWN * 0.6, PUT_DOWN_MASK)
	down.exclude = exclude
	var floor_hit: Dictionary = space.intersect_ray(down)
	if floor_hit.is_empty() or absf((floor_hit["position"] as Vector3).y - player.global_position.y) > 0.3:
		return "no floor there to lay the cover on"
	if (floor_hit["normal"] as Vector3).y < HandGrab.PLACE_MIN_NORMAL_Y:
		return "not level there: lay it on a floor"
	var on: StringName = ComponentRegistry.component_of(floor_hit.get("collider") as Node)
	if not LANE_FLOORS.has(ComponentRegistry.base_id(on)) and not HandGrab.put_down_refusal(floor_hit).is_empty():
		return HandGrab.put_down_refusal(floor_hit)
	var target: Transform3D = _lying_at(floor_hit["position"] as Vector3, yaw)
	if _blocked(target, space, exclude):
		return "no room for the cover there"
	cover.global_transform = target
	place = Place.LOOSE
	body.collision_layer = PhysicsLayers.WORLD
	return ""


## The cover lying flat (its sheet horizontal) on a floor point, its long side across the yaw.
func _lying_at(point: Vector3, yaw: float) -> Transform3D:
	var flat: Basis = Basis(Vector3.UP, yaw + PI / 2.0) * Basis(Vector3.RIGHT, -PI / 2.0) * _rest.basis
	var box: AABB = Transform3D(flat, Vector3.ZERO) * _local_box
	var lift: float = -box.position.y + 0.003
	var centre_offset: Vector3 = Vector3(box.get_center().x, 0.0, box.get_center().z)
	return Transform3D(flat, point - centre_offset + Vector3.UP * lift)


func _blocked(target: Transform3D, space: PhysicsDirectSpaceState3D, exclude: Array[RID]) -> bool:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = (_local_box.size - Vector3.ONE * 0.01).max(Vector3.ONE * 0.002)
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = PUT_DOWN_MASK | PhysicsLayers.PLAYER
	query.exclude = exclude
	query.transform = Transform3D(target.basis, target * _local_box.get_center() + Vector3.UP * 0.01)
	return not space.intersect_shape(query, 1).is_empty()
