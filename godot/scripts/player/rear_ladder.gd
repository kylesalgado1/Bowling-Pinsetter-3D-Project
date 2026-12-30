class_name RearLadder
extends Node3D
## One removable ladder per accelerator, built once and handled by HandGrab.KIND_CARRY.
## GS-X OM bb_om_47_902005_gbr p.31 names the ladder for access to Work Area 2.
## Parts 47-902712-000 pp. 2D–3D show the ladder at the rear of the box.
## Dimensions, mounting positions, detachability and parking are gameplay_assumption.

enum State { INSTALLED, CARRIED, DETACHED }

const GROUP: StringName = &"rear_ladder"
const MAX_WIDTH_M: float = 0.36
const RAIL_SIZE_M: float = 0.025
const DEPTH_M: float = 0.055
const GRIP_LENGTH_M: float = 0.16
## Step squarely onto the plate while the normal 0.60 m capsule still has
## room. The elevator frames begin blocking that profile 0.19 m in.
const LANDING_INSET_M: float = 0.12
const MAX_RUNG_PITCH_M: float = 0.30
const CARRY_AHEAD_M: float = 0.53
const PLACE_AHEAD_M: float = 0.85
const CLEAR_MASK: int = (PhysicsLayers.INTERACTION_MASK & ~PhysicsLayers.PICKABLE) | PhysicsLayers.WALK_DETAIL | PhysicsLayers.PLAYER

var gap: int = 1
var ladder_id: StringName
var mount_transform: Transform3D
var state: State = State.INSTALLED
var carried: bool:
	get: return state == State.CARRIED
var base_y: float
var front_z: float
var back_z: float
var width_m: float = MAX_WIDTH_M
var x_min: float
var x_max: float

var _body: StaticBody3D
var _height: float
var _grip_height: float
var _walkway: AABB
var _parking_yaw: float
var _parking_center: Vector3


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	_walkway = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	base_y = aisle.mechanic_top_y
	front_z = ServiceAisle.Catwalk.GALLERY_REAR_Z
	back_z = front_z - DEPTH_M
	_height = platform_top_y() - base_y
	ladder_id = id_for_gap(gap)
	var passage: ServiceAisle.Catwalk.Passage = aisle.catwalk.passage_for_gap(gap)
	var x: float = passage.center_x
	width_m = passage.ladder_width
	x_min = x - width_m * 0.5
	x_max = x + width_m * 0.5
	mount_transform = Transform3D(Basis.IDENTITY, Vector3(x, base_y, (front_z + back_z) * 0.5))
	global_transform = mount_transform
	_build()
	EventBus.lane_reset.connect(go_home)


static func id_for_gap(index: int) -> StringName:
	return StringName("ladder_%02d_%02d" % [index, index + 1])


static func for_gap(tree: SceneTree, index: int) -> RearLadder:
	for ladder: RearLadder in tree.get_nodes_in_group(GROUP):
		if ladder.gap == index:
			return ladder
	return null


static func ensure(parent: Node) -> RearLadder:
	var aisle: ServiceAisle = ServiceAisle.ensure(parent)
	for passage: ServiceAisle.Catwalk.Passage in aisle.catwalk.passages:
		var index: int = passage.gap
		if for_gap(parent.get_tree(), index) != null:
			continue
		var ladder: RearLadder = RearLadder.new()
		ladder.gap = index
		ladder.name = id_for_gap(index)
		parent.add_child(ladder)
	return for_gap(parent.get_tree(), 1)


func is_home() -> bool:
	return state == State.INSTALLED


func go_home() -> void:
	_set_pose(State.INSTALLED, mount_transform)


func _set_pose(next: State, pose: Transform3D) -> void:
	state = next
	global_transform = pose
	_body.collision_layer = 0 if carried else PhysicsLayers.WORLD


func platform_top_y() -> float:
	return ServiceAisle.Catwalk.DECK_Y


func center_x() -> float:
	return mount_transform.origin.x


func top_center() -> Vector3:
	return Vector3(center_x(), platform_top_y(), front_z + LANDING_INSET_M)


func foot_approach() -> Vector3:
	var floor_y: float = _walkway.end.y if _walkway.size != Vector3.ZERO else base_y
	return Vector3(center_x(), floor_y, front_z - 0.58)


func top_rung() -> Vector3:
	return global_transform * Vector3(0.0, _height - RAIL_SIZE_M * 0.5, 0.0)


func placement_grip() -> Vector3:
	return global_transform * (Vector3.UP * _grip_height)


func _at_foot(feet: Vector3, forward: Vector3) -> bool:
	var dist: float = back_z - feet.z
	return absf(feet.x - center_x()) < PlayerController.CAPSULE_RADIUS + 0.04 \
			and absf(feet.y - base_y) < 0.12 and dist > 0.24 and dist <= 0.90 and forward.z > 0.55


func _at_mount(feet: Vector3, forward: Vector3) -> bool:
	if _at_foot(feet, forward):
		return true
	var dist: float = feet.z - front_z
	return absf(feet.x - center_x()) < width_m * 0.5 \
			and absf(feet.y - platform_top_y()) < 0.07 and dist >= -0.06 and dist < 0.91 and forward.z < -0.55


func can_climb_from(feet: Vector3, forward: Vector3) -> bool:
	return is_home() and _at_mount(feet, forward)


## Move up beside the rails and step onto the plate. The lower endpoint has
## room for the regular standing body once the mechanic steps back off.
func climb_path(feet: Vector3) -> PackedVector3Array:
	if not is_home():
		return PackedVector3Array()
	var foot: Vector3 = foot_approach() + Vector3.UP * 0.008
	var low: Vector3 = Vector3(foot.x, foot.y, back_z - PlayerController.CAPSULE_RADIUS - 0.03)
	var above: Vector3 = Vector3(low.x, platform_top_y() + 0.02, low.z)
	if feet.y > base_y + _height * 0.5:
		return PackedVector3Array([feet, above, low, foot])
	return PackedVector3Array([feet, low, above, top_center() + Vector3.UP * 0.008])


func _build() -> void:
	_body = StaticBody3D.new()
	_body.name = "RailsAndRungs"
	_body.collision_layer = PhysicsLayers.WORLD
	_body.collision_mask = 0
	add_child(_body)
	var steel: Material = CenterBuilding.Surfaces.part("frame_steel")
	var tread: Material = CenterBuilding.Surfaces.part("step_plate")
	var dark: Material = CenterBuilding.Surfaces.part("controller_case")
	# Four rungs for the current 1.03 m rise. The grip below the landing
	# stays within standing reach from the rear grating.
	var count: int = maxi(2, ceili(_height / MAX_RUNG_PITCH_M))
	for index: int in range(1, count + 1):
		var y: float = (_height - RAIL_SIZE_M) * index / count + RAIL_SIZE_M * 0.5
		var grip: bool = index == count - 1
		_part("Rung%d" % index, Vector3(0.0, y, 0.0),
				Vector3(width_m - 2.0 * RAIL_SIZE_M, 0.072 if grip else RAIL_SIZE_M, DEPTH_M), dark if grip else tread)
		if grip:
			_grip_height = y
			var plate: Label3D = Label3D.new()
			plate.text = "%02d / %02d" % [gap, gap + 1]
			plate.font_size = 46
			plate.pixel_size = 0.0012
			plate.outline_size = 0
			plate.font = CenterFitout.BOLD_FACE
			plate.modulate = CenterBuilding.Surfaces.BONE
			plate.position = Vector3(0.0, y, -DEPTH_M * 0.5 - 0.001)
			plate.rotation.y = PI
			_body.add_child(plate)
	# Flush grip sections leave the opening clear right up to the deck edge.
	var lower: float = _grip_height - GRIP_LENGTH_M * 0.5
	var upper: float = _grip_height + GRIP_LENGTH_M * 0.5
	for side: String in ["Left", "Right"]:
		var x: float = (-1.0 if side == "Left" else 1.0) * carry_span() * 0.5
		_part(side + "Rail", Vector3(x, lower * 0.5, 0.0), Vector3(RAIL_SIZE_M, lower, DEPTH_M), steel)
		_part(side + "Grip", Vector3(x, _grip_height, 0.0), Vector3(RAIL_SIZE_M, GRIP_LENGTH_M, DEPTH_M), dark)
		_part(side + "RailTop", Vector3(x, (upper + _height) * 0.5, 0.0), Vector3(RAIL_SIZE_M, _height - upper, DEPTH_M), steel)


func _part(part_name: String, point: Vector3, size: Vector3, material: Material) -> void:
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = point
	_body.add_child(shape)
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var part: MeshInstance3D = MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.position = point
	_body.add_child(part)


# HandGrab.KIND_CARRY protocol -------------------------------------------------------------------

func carry_name() -> String:
	return "Ladder %02d / %02d" % [gap, gap + 1]


func carry_is_held() -> bool:
	return carried


func carry_span() -> float:
	return width_m - RAIL_SIZE_M


func carry_grip_point() -> Vector3:
	return placement_grip()


func carry_pick_up(player: PlayerController) -> String:
	if carried:
		return "the ladder is already being carried"
	if player == null or player.role != PlayerController.ROLE_MECHANIC:
		return "switch to mechanic to move the ladder"
	if player.is_climbing():
		return "finish climbing before removing the ladder"
	if player.is_prone():
		return "you cannot lift a ladder lying down"
	var hand: HandGrab = HandGrab.find(get_tree())
	if hand != null and hand.is_holding():
		return "free both hands to carry the ladder"
	if _supports(player):
		return "step off the ladder before moving it"
	var load_name: String = resting_on_it()
	if not load_name.is_empty():
		return "the %s is on the ladder. Please take it off first" % load_name
	_set_pose(State.CARRIED, global_transform)
	carry_follow(player)
	return ""


func carry_follow(player: PlayerController) -> void:
	if player == null or not carried:
		return
	var base: Vector3 = player.global_position
	base.y = maxf(base.y + 0.10, player.eye.global_position.y - _grip_height - 0.35)
	var pose: Transform3D = Transform3D(Basis(Vector3.UP, player.yaw + PI), base)
	# Pull the ladder in when approaching a wall or working beneath a projecting platform.
	var query: PhysicsShapeQueryParameters3D = _volume(pose)
	query.exclude = [_body.get_rid(), player.get_rid()]
	query.motion = pose.basis.z * CARRY_AHEAD_M
	var free: float = get_world_3d().direct_space_state.cast_motion(query)[0]
	pose.origin += query.motion * free
	global_transform = pose


func can_install_from(player: PlayerController) -> bool:
	return carried and player != null and player.is_on_floor() and _at_mount(player.global_position, -player.global_basis.z)


func carry_put_down(player: PlayerController, _hit: Dictionary) -> String:
	if not carried or player == null:
		return "pick up the ladder first"
	if not player.is_on_floor() or player.is_climbing():
		return "stand on the rear floor to set the ladder down"
	if can_install_from(player):
		if not _clear(mount_transform):
			return "clear the ladder mounting area first"
		go_home()
		return ""
	for other: RearLadder in get_tree().get_nodes_in_group(GROUP):
		if other != self and other._at_mount(player.global_position, -player.global_basis.z):
			return "install this ladder between lanes %02d and %02d" % [gap, gap + 1]
	var center: Vector3 = player.global_position - player.global_basis.z * PLACE_AHEAD_M
	center.y = base_y
	# Lay it flat, across the view. The whole footprint must be beyond the grating.
	return _park(center, player.yaw + PI * 0.5)


func carry_cancel() -> void:
	if carried:
		go_home()


## Used by the project's offline capture scenes. Gameplay goes through carry_put_down.
func place_at(point: Vector3, yaw: float) -> String:
	if carried:
		return "put the ladder down using the hand"
	return _park(point, yaw)


func _park(point: Vector3, yaw: float) -> String:
	var pose: Transform3D = _parking_pose(point, yaw)
	var problem: String = _parking_refusal(pose)
	if problem.is_empty():
		_parking_center = point
		_parking_yaw = yaw
		_set_pose(State.DETACHED, pose)
	return problem


func _parking_pose(point: Vector3, yaw: float) -> Transform3D:
	var axes: Basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN)
	return Transform3D(axes, point + Vector3.UP * DEPTH_M * 0.5 - axes.y * _height * 0.5)


func _size() -> Vector3:
	return Vector3(width_m, _height, DEPTH_M)


func _volume(pose: Transform3D) -> PhysicsShapeQueryParameters3D:
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	# Keep surface contact with the floor and the mounting edge out of the overlap query.
	shape.size = _size() - Vector3.ONE * 0.002
	query.shape = shape
	query.collision_mask = CLEAR_MASK
	query.transform = pose.translated_local(Vector3.UP * (_height * 0.5))
	query.exclude = [_body.get_rid()]
	return query


func _clear(pose: Transform3D, ignore_ladders: bool = false) -> bool:
	var query: PhysicsShapeQueryParameters3D = _volume(pose)
	if ignore_ladders:
		var exclude: Array[RID] = []
		for ladder: RearLadder in get_tree().get_nodes_in_group(GROUP):
			exclude.append(ladder._body.get_rid())
		query.exclude = exclude
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func _bounds(pose: Transform3D) -> AABB:
	return pose * AABB(Vector3(-width_m * 0.5, 0.0, -DEPTH_M * 0.5), _size())


func _parking_refusal(pose: Transform3D, loading: bool = false) -> String:
	var room: CenterBuilding = CenterBuilding.find(get_tree())
	if room == null:
		return "no rear service room"
	var area: AABB = _bounds(pose)
	if area.position.x < room.machine_room_left_x + 0.01 or area.end.x > room.right_x - 0.01 \
			or area.position.z < room.rear_z + 0.01 or area.end.z > _walkway.position.z - 0.01 \
			or absf(area.position.y - base_y) > 0.002:
		return "lay the ladder on the rear floor, clear of the walkway"
	if not _clear(pose, loading):
		return "no room for the ladder there"
	# Use the same footprint reservation as save validation, including when two
	# ladders are placed during a single physics tick.
	if not loading:
		for other: RearLadder in get_tree().get_nodes_in_group(GROUP):
			if other != self and other.state == State.DETACHED and area.intersects(other._bounds(other.global_transform)):
				return "leave space between the ladders"
	return ""


func _supports(player: PlayerController) -> bool:
	var bounds: AABB = _bounds(global_transform)
	return absf(player.global_position.y - bounds.end.y) < 0.045 and bounds.grow(0.05).has_point(player.global_position)


## Never move the support out from beneath a tool or loose object.
func resting_on_it() -> String:
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(width_m - 0.01, 0.05, DEPTH_M - 0.01) if is_home() else Vector3(width_m - 0.01, _height, 0.05)
	var center: Vector3 = top_rung() + Vector3.UP * (RAIL_SIZE_M * 0.5) if is_home() else _bounds(global_transform).get_center() + Vector3.UP * (DEPTH_M * 0.5)
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.transform = Transform3D(global_basis, center + Vector3.UP * 0.03)
	query.collision_mask = CLEAR_MASK & ~PhysicsLayers.PLAYER
	query.exclude = [_body.get_rid()]
	var hits: Array[Dictionary] = get_world_3d().direct_space_state.intersect_shape(query, 1)
	if hits.is_empty():
		return ""
	var node: Node = hits[0].get("collider") as Node
	var prop: StringName = ComponentRegistry.prop_of(node)
	return String(prop) if not prop.is_empty() else "object"


# SaveService stores the three positions by mount ID. The mount itself is always rebuilt
# from the current scene. A carried ladder follows the player's hands, never a stale pose.

static func save_all(tree: SceneTree) -> Dictionary:
	var result: Dictionary = {}
	for ladder: RearLadder in tree.get_nodes_in_group(GROUP):
		var entry: Dictionary = {"state": State.keys()[ladder.state]}
		if ladder.state == State.DETACHED:
			entry["x"] = ladder._parking_center.x
			entry["z"] = ladder._parking_center.z
			entry["yaw"] = ladder._parking_yaw
		result[String(ladder.ladder_id)] = entry
	return result


static func check_save(data: Variant) -> String:
	if not data is Dictionary:
		return "invalid ladder data"
	var records: Dictionary = data
	if records.is_empty():
		return ""  # Saves from before independent ladders, and lane-only test scenes.
	# The original layout also mounted a ladder in each division. Validate
	# those records, then restore only IDs with a physical mount. A retired
	# ladder must not occupy a player's hands or reserve floor space.
	var legacy: bool = records.size() == CenterBuilding.NEIGHBOUR_LANES
	if not legacy and records.size() != _mount_count():
		return "wrong number of ladders"
	var holding: bool = false
	for index: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 1):
		if not legacy and not CenterBuilding.shares_accelerator(index):
			continue
		var record: Variant = records.get(String(id_for_gap(index)))
		if not record is Dictionary or not State.has(record.get("state")):
			return "missing ladder or invalid ladder state"
		if record["state"] == "CARRIED":
			if holding:
				return "only one ladder can be carried"
			holding = true
		elif record["state"] == "DETACHED":
			for key: String in ["x", "z", "yaw"]:
				var value: Variant = record.get(key)
				if not (value is float or value is int) or not is_finite(float(value)) or absf(float(value)) > 1000.0:
					return "invalid ladder position"
	return ""


static func _mount_count() -> int:
	var count: int = 0
	for index: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 1):
		if CenterBuilding.shares_accelerator(index):
			count += 1
	return count


## Validate before lane_reset mutates the scene. Ignore the outgoing ladder positions
## and test the saved footprints against the room and one another.
static func check_placements(tree: SceneTree, records: Dictionary) -> String:
	if records.is_empty():
		return ""
	var player: PlayerController = PlayerController.find(tree)
	if player == null or HandGrab.find(tree) == null or tree.get_nodes_in_group(GROUP).size() != _mount_count():
		return "the saved maintenance ladders need the full scene"
	if player.is_climbing():
		return "finish climbing before loading"
	var parked: Array[AABB] = []
	for ladder: RearLadder in tree.get_nodes_in_group(GROUP):
		var record: Dictionary = records[String(ladder.ladder_id)]
		if record["state"] == "INSTALLED" and not ladder.is_home() and not ladder._clear(ladder.mount_transform, true):
			return "clear the ladder mount before loading"
		if record["state"] != "DETACHED":
			continue
		var pose: Transform3D = ladder._parking_pose(ladder._saved_center(record), float(record["yaw"]))
		var refusal: String = ladder._parking_refusal(pose, true)
		if not refusal.is_empty():
			return refusal
		var area: AABB = ladder._bounds(pose)
		for other: AABB in parked:
			if other.intersects(area):
				return "saved ladders overlap"
		parked.append(area)
	return ""


func _saved_center(record: Dictionary) -> Vector3:
	return Vector3(float(record["x"]), base_y, float(record["z"]))


static func restore_all(tree: SceneTree, records: Dictionary) -> void:
	if records.is_empty():
		return
	for ladder: RearLadder in tree.get_nodes_in_group(GROUP):
		var record: Dictionary = records[String(ladder.ladder_id)]
		match record["state"]:
			"DETACHED":
				ladder._parking_center = ladder._saved_center(record)
				ladder._parking_yaw = float(record["yaw"])
				ladder._set_pose(State.DETACHED, ladder._parking_pose(ladder._parking_center, ladder._parking_yaw))
			"CARRIED":
				var player: PlayerController = PlayerController.find(tree)
				player.set_role(PlayerController.ROLE_MECHANIC)
				ladder._set_pose(State.CARRIED, ladder.mount_transform)
				ladder.carry_follow(player)
				HandGrab.find(tree).restore_ladder(ladder)
