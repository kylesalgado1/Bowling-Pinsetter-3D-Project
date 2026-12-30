extends Node
## ComponentRegistry autoload (SPEC section 22, docs/ASSET_CONTRACT.md section 3).
##
## Resolves imported GLB nodes by component ID. It never uses node names or hardcoded paths:
## the primary lookup is the glTF extras that Godot keeps as node metadata ("extras" ->
## {"component_id": ...}; verified by Track 2's round-trip test), and the fallback is the
## sidecar assets/models/<asset>.components.json, which maps each node's Godot path (relative
## to the imported scene root) to its component_id and role.
##
## Group and alias IDs (ASSET_CONTRACT section 4: group_of / alias_of in the build record) have
## no geometry of their own and resolve to their members.
##
## Every node that belongs to a component (the component node, its __col bodies, __mesh_NN
## parts, __pivot carriage and __mirror arm) is stamped with the metadata key
## META_COMPONENT so a physics hit can be traced back to its component (component_of).
##
## Pick colliders (add_pick_colliders): a component drawn by meshes but with no collision body of
## its own (the wiring harnesses: Track 2 exports them mesh-only) cannot be hit by the view ray, so
## the player could never select it. After a scene is registered, each such component gets a
## runtime StaticBody3D (ROLE_PICK) under its own node with a trimesh of its own meshes (the exact
## triangles, never a box or a hull: the ray lands only where the part is drawn). The body is on
## PhysicsLayers.PICKABLE, which only the interaction ray reads: nothing collides with it, so it
## never blocks the player, a pin or the ball.
##
## The playable lane keeps plain component IDs. Register each further GLB
## before pair mounting so moving a switch between housings retains its
## owner. Surface hits, wiring, pivots, individual members and aliases use
## the same "<component_id>@<lane number>" convention
## (instance_id). An instance id is not a component id: it is never sent to the core and never
## written to data; LaneController.route turns it back into (lane, component_id). entry(),
## display_name(), resolve(), world_aabb() and the highlights accept it; ids() lists component ids
## only, instance_ids() the instances.

signal scene_registered(asset: String, count: int)

const META_COMPONENT: StringName = &"bs_component_id"
const META_PROP: StringName = &"bs_prop_id"
const META_ROLE: StringName = &"bs_role"
const ROLE_COMPONENT: StringName = &"component"
const ROLE_COLLISION: StringName = &"collision"
const ROLE_MESH_PART: StringName = &"mesh_part"
const ROLE_PIVOT: StringName = &"pivot"
const ROLE_MIRROR: StringName = &"mirror"
const ROLE_PROP: StringName = &"prop"
const ROLE_PICK: StringName = &"pick"
const PICK_MESH_GROUP: StringName = &"component_pick_meshes"
const PICK_BODY_NAME: String = "PickCollider"
## Pick colliders left in the imported pose of a part that has moved away since. Nothing is
## drawn there, so the view ray passes them.
const LEFT_BEHIND_GROUP: StringName = &"component_pick_left_behind"
## On a mesh in PICK_MESH_GROUP: the part it selects when that is not its own component.
const META_PICK_AS: StringName = &"bs_pick_as"
const INSTANCE_SEPARATOR: String = "@"
const MODELS_DIR: String = "res://assets/models"
const RECORDS_DIR: String = "res://assets/build_records"

## How the last register_scene call resolved IDs: number of nodes found by metadata and by sidecar.
var last_metadata_hits: int = 0
var last_sidecar_hits: int = 0

## component id -> Node3D (the component's own node).
var _nodes: Dictionary = {}
## component id -> Array[MeshInstance3D] (its own meshes: node, __mesh_NN, __mirror).
var _meshes: Dictionary = {}
## component id -> asset name it was registered from.
var _asset_of: Dictionary = {}
## prop id -> Node3D.
var _props: Dictionary = {}
## asset name -> build record Dictionary (cached).
var _records: Dictionary = {}
## group/alias id -> PackedStringArray of member ids.
var _members: Dictionary = {}
## component id -> its __pivot carriage node (the part of a movable assembly that moves).
var _pivots: Dictionary = {}


## Registers every component node under `root`, the instanced scene of assets/models/<asset>.glb.
## With use_metadata false only the sidecar is used (tests prove the fallback that way).
## Returns the number of components registered.
func register_scene(root: Node, asset: String, use_metadata: bool = true, number: int = 1) -> int:
	last_metadata_hits = 0
	last_sidecar_hits = 0
	var sidecar: Dictionary = _sidecar(asset)
	var by_path: Dictionary = {}
	for entry_variant: Variant in sidecar.get("nodes", []):
		var entry: Dictionary = entry_variant
		by_path[str(entry.get("godot_path", ""))] = entry
	var registry: Dictionary = Config.core_data().components
	var count: int = 0
	for node: Node in _descendants(root):
		var path: String = String(root.get_path_to(node))
		var entry: Dictionary = by_path.get(path, {})
		var id: String = ""
		var prop: String = ""
		if use_metadata and node.has_meta(&"extras"):
			var extras: Variant = node.get_meta(&"extras")
			if extras is Dictionary:
				id = str((extras as Dictionary).get("component_id", ""))
				prop = str((extras as Dictionary).get("prop_id", ""))
				if not id.is_empty() or not prop.is_empty():
					last_metadata_hits += 1
		if id.is_empty() and prop.is_empty() and not entry.is_empty():
			var sid: Variant = entry.get("component_id")
			var spid: Variant = entry.get("prop_id")
			id = sid if sid is String else ""
			prop = spid if spid is String else ""
			if not id.is_empty() or not prop.is_empty():
				last_sidecar_hits += 1
		var role: StringName = _role(node, entry)
		if not prop.is_empty():
			if number > 1:
				continue  # There is one physical tool set for the whole room.
			node.set_meta(META_PROP, prop)
			node.set_meta(META_ROLE, role)
			if role == ROLE_PROP and node is Node3D:
				_props[prop] = node
			continue
		if id.is_empty():
			continue
		if not registry.has(id):
			push_error("ComponentRegistry: %s node '%s' names unknown component '%s'" % [asset, path, id])
			continue
		if number > 1:
			id = String(instance_id(id, number))
		node.set_meta(META_COMPONENT, id)
		node.set_meta(META_ROLE, role)
		if role == ROLE_PIVOT and node is Node3D:
			_pivots[id] = node
		if role == ROLE_COMPONENT and node is Node3D:
			if _nodes.has(id) and is_instance_valid(_nodes[id]) and _nodes[id] != node:
				push_error("ComponentRegistry: component '%s' registered twice" % id)
			_nodes[id] = node
			_asset_of[id] = asset
			count += 1
		if node is MeshInstance3D and (role == ROLE_COMPONENT or role == ROLE_MESH_PART or role == ROLE_MIRROR):
			var list: Array = _meshes.get(id, [])
			list.append(node)
			_meshes[id] = list
			# Only the tiny switch has an imported collider. Let the ray
			# hit its visible bracket without adding a body to the pin deck.
			if role == ROLE_MESH_PART and base_id(StringName(id)) == NexgenCycle.G:
				node.add_to_group(PICK_MESH_GROUP)
	_load_members(asset, number)
	scene_registered.emit(asset, count)
	return count


## Forgets every component registered from nodes under `root` (before the scene is freed).
func unregister_scene(root: Node) -> void:
	for id: Variant in _nodes.keys():
		var node: Node = _nodes[id]
		if not is_instance_valid(node) or root == node or root.is_ancestor_of(node):
			_nodes.erase(id)
			_meshes.erase(id)
			_asset_of.erase(id)
	for id: Variant in _pivots.keys():
		var pivot: Node = _pivots[id]
		if not is_instance_valid(pivot) or root == pivot or root.is_ancestor_of(pivot):
			_pivots.erase(id)
	for prop: Variant in _props.keys():
		var node: Node = _props[prop]
		if not is_instance_valid(node) or root == node or root.is_ancestor_of(node):
			_props.erase(prop)


## ID of a physical part on one numbered machine. Shared assemblies
## (e.g. the accelerator and Nexgen) are mounted on the odd carrier.
func mounted_id(component_id: StringName, number: int) -> StringName:
	var id: StringName = base_id(component_id)
	if number <= 1:
		return id
	var local: StringName = instance_id(id, number)
	if number % 2 == 1 or has_component(local):
		return local
	for prefix: String in ["nexgen.", "ball_accelerator.", "safety_controller.", "ball_return.transition_track"]:
		if String(id).begins_with(prefix):
			return id if number == 2 else instance_id(id, number - 1)
	return local


## "<component_id>@<lane number>" (see the header).
static func instance_id(component_id: StringName, lane_number: int) -> StringName:
	return StringName("%s%s%d" % [component_id, INSTANCE_SEPARATOR, lane_number])


## The component id of an id or instance id.
static func base_id(id: StringName) -> StringName:
	var text: String = String(id)
	var at: int = text.find(INSTANCE_SEPARATOR)
	return StringName(text.substr(0, at)) if at >= 0 else id


## The lane number of an instance id, 0 for a plain component id (the playable lane's machine).
static func instance_lane(id: StringName) -> int:
	var text: String = String(id)
	var at: int = text.find(INSTANCE_SEPARATOR)
	if at < 0:
		return 0
	var number: String = text.substr(at + 1)
	return number.to_int() if number.is_valid_int() else 0


static func is_instance(id: StringName) -> bool:
	return String(id).contains(INSTANCE_SEPARATOR)


## Registered instance ids, sorted.
func instance_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for id: Variant in _nodes:
		if is_instance(StringName(str(id))) and is_instance_valid(_nodes[id]):
			result.append(str(id))
	result.sort()
	return result


func clear() -> void:
	_nodes.clear()
	_meshes.clear()
	_asset_of.clear()
	_props.clear()
	_members.clear()
	_pivots.clear()


## True when `id` has a registered node of its own or registered members.
func has_component(id: StringName) -> bool:
	return _node(String(id)) != null or not members_of(id).is_empty()


## Registered component ids, sorted.
func ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for id: Variant in _nodes:
		if is_instance_valid(_nodes[id]) and not is_instance(StringName(str(id))):
			result.append(str(id))
	result.sort()
	return result


## The component's own node, or null (groups and aliases have no geometry: use resolve()).
func node_of(id: StringName) -> Node3D:
	return _node(String(id))


## The __pivot carriage of a movable assembly (ASSET_CONTRACT section 3, assets/README.md
## "Carriage pattern"), or null.
func pivot_node(id: StringName) -> Node3D:
	var node: Variant = _pivots.get(String(id))
	if is_instance_valid(node) and node is Node3D:
		return node
	return null


## Nodes that make up `id`: its own node, or for a group/alias its members' nodes.
func resolve(id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	var members: PackedStringArray = members_of(id)
	if members.is_empty():
		var own: Node3D = _node(String(id))
		if own != null:
			result.append(own)
		return result
	for member: String in members:
		var node: Node3D = _node(member)
		if node != null:
			result.append(node)
	return result


## Member ids of a group (group_of) or alias (alias_of) id, or [] for a plain component.
func members_of(id: StringName) -> PackedStringArray:
	return (_members.get(String(id), PackedStringArray()) as PackedStringArray).duplicate()


## The component a node belongs to (the node or its nearest stamped ancestor), or &"".
## A collision body hit by a ray resolves to its component this way.
func component_of(node: Node) -> StringName:
	var current: Node = node
	while current != null:
		if current.has_meta(META_COMPONENT):
			return StringName(str(current.get_meta(META_COMPONENT)))
		current = current.get_parent()
	return &""


## The prop a node belongs to (pins, balls, tools, furniture), or &"".
func prop_of(node: Node) -> StringName:
	var current: Node = node
	while current != null:
		if current.has_meta(META_PROP):
			return StringName(str(current.get_meta(META_PROP)))
		current = current.get_parent()
	return &""


func prop_node(prop: StringName) -> Node3D:
	var node: Variant = _props.get(String(prop))
	if is_instance_valid(node) and node is Node3D:
		return node
	return null


## The meshes that draw `id` (for a group/alias: its members' meshes). Child components' meshes
## are not included: each component is highlighted on its own.
func meshes_of(id: StringName) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	var members: PackedStringArray = members_of(id)
	var ids_to_scan: PackedStringArray = members if not members.is_empty() else PackedStringArray([String(id)])
	for member: String in ids_to_scan:
		for mesh: Variant in _meshes.get(member, []):
			if is_instance_valid(mesh) and mesh is MeshInstance3D:
				# A frame can carry a bearing reference and a separate
				# mesh on its inertial body. Bounds, outlines and safety
				# beams must all see the steel in its measured position.
				var skin := mesh.get_meta(&"moving_skin", mesh) as MeshInstance3D
				result.append(skin if is_instance_valid(skin) else mesh)
	return result


## World-space bounds of the component's meshes (members for a group). Falls back to the node's
## origin when it has no mesh (an empty assembly: then its registered descendants' meshes).
func world_aabb(id: StringName) -> AABB:
	var meshes: Array[MeshInstance3D] = meshes_of(id)
	if meshes.is_empty():
		var nodes: Array[Node3D] = resolve(id)
		for node: Node3D in nodes:
			for child: Node in node.find_children("*", "MeshInstance3D", true, false):
				meshes.append(child as MeshInstance3D)
	var have: bool = false
	var box: AABB = AABB()
	for mesh: MeshInstance3D in meshes:
		if not mesh.is_inside_tree() or mesh.mesh == null:
			continue
		var world: AABB = mesh.global_transform * mesh.get_aabb()
		box = world if not have else box.merge(world)
		have = true
	if not have:
		var nodes: Array[Node3D] = resolve(id)
		if not nodes.is_empty() and nodes[0].is_inside_tree():
			return AABB(nodes[0].global_position, Vector3.ZERO)
	return box


## Adds a pick-only collider to every component registered under `root` that has meshes and no
## collision body resolving to it (see the header). Returns the ids that got one.
func add_pick_colliders(root: Node) -> PackedStringArray:
	var has_body: Dictionary = {}
	for body: Node in root.find_children("*", "CollisionObject3D", true, false):
		var owner_id: StringName = component_of(body)
		if not owner_id.is_empty():
			has_body[owner_id] = true
	var added: PackedStringArray = PackedStringArray()
	var keys: Array = _nodes.keys()
	keys.sort()
	for key: Variant in keys:
		var id: StringName = StringName(str(key))
		var node: Node3D = _node(String(id))
		if node == null or has_body.has(id) or not root.is_ancestor_of(node):
			continue
		var faces: PackedVector3Array = PackedVector3Array()
		var to_node: Transform3D = node.global_transform.affine_inverse()
		for mesh: MeshInstance3D in meshes_of(id):
			if mesh.mesh == null:
				continue
			var local: Transform3D = to_node * mesh.global_transform
			for vertex: Vector3 in mesh.mesh.get_faces():
				faces.append(local * vertex)
		if faces.is_empty():
			continue
		var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		var body: StaticBody3D = StaticBody3D.new()
		body.name = PICK_BODY_NAME
		body.collision_layer = PhysicsLayers.PICKABLE
		body.collision_mask = 0
		body.set_meta(META_COMPONENT, String(id))
		body.set_meta(META_ROLE, ROLE_PICK)
		var collision: CollisionShape3D = CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
		node.add_child(body)
		added.append(String(id))
	return added


## The registry entry from data/components/components.json ({} for an unknown id). An instance id
## gives its component's entry.
func entry(id: StringName) -> Dictionary:
	var components: Dictionary = Config.core_data().components
	var value: Variant = components.get(String(base_id(id)), {})
	return value if value is Dictionary else {}


## The registry display name; an instance id adds its lane ("STOP/RUN switch (lane 2)").
func display_name(id: StringName) -> String:
	var value: Variant = entry(id).get("display_name", String(id))
	if is_instance(id):
		return "%s (lane %d)" % [str(value), instance_lane(id)]
	return str(value)


## The asset build record (assets/build_records/<asset>.json), cached; {} when missing.
func build_record(asset: String) -> Dictionary:
	if not _records.has(asset):
		_records[asset] = _read_json("%s/%s.json" % [RECORDS_DIR, asset])
	return _records[asset]


## The pivot record of a component (axis, travel, extras), {} when it has none.
func pivot_of(id: StringName) -> Dictionary:
	var asset: String = str(_asset_of.get(String(id), "pinsetter"))
	var pivots: Variant = build_record(asset).get("pivots", {})
	if pivots is Dictionary:
		var value: Variant = (pivots as Dictionary).get(String(base_id(id)), {})
		if value is Dictionary:
			return value
	return {}


func asset_of(id: StringName) -> String:
	return str(_asset_of.get(String(id), ""))


func _node(id: String) -> Node3D:
	var node: Variant = _nodes.get(id)
	if is_instance_valid(node) and node is Node3D:
		return node
	return null


func _load_members(asset: String, number: int) -> void:
	var objects: Variant = build_record(asset).get("objects", {})
	if not (objects is Dictionary):
		return
	for id: Variant in objects:
		var object: Dictionary = objects[id]
		for key: String in ["group_of", "alias_of"]:
			var list: Variant = object.get(key)
			if list is Array:
				var members: PackedStringArray = PackedStringArray()
				for member: Variant in list:
					members.append(str(member) if number == 1 else String(instance_id(member, number)))
				var key_id := str(id) if number == 1 else String(instance_id(id, number))
				_members[key_id] = members


func _role(node: Node, entry: Dictionary) -> StringName:
	if not entry.is_empty():
		return StringName(str(entry.get("role", "component")))
	var name: String = String(node.name)
	# Collision bodies arrive as StaticBody3D named <id>__col (Godot drops the import hint).
	if name.contains("__col") or node is CollisionObject3D or node is CollisionShape3D:
		return ROLE_COLLISION
	if name.contains("__mesh_"):
		return ROLE_MESH_PART
	if name.ends_with("__pivot"):
		return ROLE_PIVOT
	if name.ends_with("__mirror"):
		return ROLE_MIRROR
	return ROLE_COMPONENT


func _sidecar(asset: String) -> Dictionary:
	return _read_json("%s/%s.components.json" % [MODELS_DIR, asset])


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


static func _descendants(root: Node) -> Array[Node]:
	var result: Array[Node] = [root]
	result.append_array(root.find_children("*", "", true, false))
	return result
