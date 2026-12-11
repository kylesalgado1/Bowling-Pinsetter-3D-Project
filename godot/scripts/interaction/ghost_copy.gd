class_name GhostCopy
extends RefCounted
## A visual-only copy of a component's node tree (exploded view, demonstrations, removed parts).
##
## Only Node3D structure and MeshInstance3D drawing are copied: no collision objects or shapes
## (so a copy never pushes a pin or blocks the player or a ray), no metadata (so a copy never
## resolves to a component or a prop, and cannot be selected or highlighted as the real part), no
## groups, no scripts. The real nodes are never changed.

## The copy of the source node (the caller places it).
var root: Node3D = null
## Source Node3D -> its copy, for every copied node.
var map: Dictionary = {}


## Copies `source` and its descendants. `material`, when set, draws every copied mesh (a
## translucent ghost); otherwise the meshes keep their own materials. `rest` (Callable(Node3D) ->
## Transform3D), when valid, gives each node's local transform (e.g. the machine at home);
## otherwise the current one is copied. `skip` (Callable(Node) -> bool), when valid, leaves out a
## node and its subtree.
static func build(source: Node3D, material: Material = null, rest: Callable = Callable(), skip: Callable = Callable()) -> GhostCopy:
	var copy: GhostCopy = GhostCopy.new()
	copy.root = copy._copy(source, material, rest, skip)
	return copy


## World bounds of the copy's meshes (the copy must be in the tree).
func world_aabb() -> AABB:
	var have: bool = false
	var box: AABB = AABB()
	for ghost: Variant in map.values():
		var mesh: MeshInstance3D = ghost as MeshInstance3D
		if mesh == null or mesh.mesh == null or not mesh.is_inside_tree():
			continue
		var world: AABB = mesh.global_transform * mesh.get_aabb()
		box = world if not have else box.merge(world)
		have = true
	return box


func free_copy() -> void:
	if root != null and is_instance_valid(root):
		root.queue_free()
	root = null
	map.clear()


func _copy(source: Node3D, material: Material, rest: Callable, skip: Callable) -> Node3D:
	var ghost: Node3D = null
	var mesh_source: MeshInstance3D = source as MeshInstance3D
	if mesh_source != null:
		var mesh: MeshInstance3D = MeshInstance3D.new()
		mesh.mesh = mesh_source.mesh
		if material != null:
			mesh.material_override = material
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mesh.material_override = mesh_source.material_override
			if mesh_source.mesh != null:
				for surface: int in mesh_source.get_surface_override_material_count():
					mesh.set_surface_override_material(surface, mesh_source.get_surface_override_material(surface))
		ghost = mesh
	else:
		ghost = Node3D.new()
	ghost.name = source.name
	ghost.transform = (rest.call(source) as Transform3D) if rest.is_valid() else source.transform
	map[source] = ghost
	for child: Node in source.get_children():
		if child is CollisionObject3D or child is CollisionShape3D or not (child is Node3D):
			continue
		if skip.is_valid() and bool(skip.call(child)):
			continue
		ghost.add_child(_copy(child as Node3D, material, rest, skip))
	return ghost
