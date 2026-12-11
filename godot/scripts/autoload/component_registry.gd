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
func register_scene(root: Node, asset: String, use_metadata: bool = true) -> int:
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
	_load_members(asset)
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
		if is_instance_valid(_nodes[id]):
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
	if node is Node3D and is_instance_valid(node):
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
	if node is Node3D and is_instance_valid(node):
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
			if mesh is MeshInstance3D and is_instance_valid(mesh):
				result.append(mesh)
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


## The registry entry from data/components/components.json ({} for an unknown id).
func entry(id: StringName) -> Dictionary:
	var components: Dictionary = Config.core_data().components
	var value: Variant = components.get(String(id), {})
	return value if value is Dictionary else {}


func display_name(id: StringName) -> String:
	var value: Variant = entry(id).get("display_name", String(id))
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
		var value: Variant = (pivots as Dictionary).get(String(id), {})
		if value is Dictionary:
			return value
	return {}


func asset_of(id: StringName) -> String:
	return str(_asset_of.get(String(id), ""))


func _node(id: String) -> Node3D:
	var node: Variant = _nodes.get(id)
	if node is Node3D and is_instance_valid(node):
		return node
	return null


func _load_members(asset: String) -> void:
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
					members.append(str(member))
				_members[str(id)] = members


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
