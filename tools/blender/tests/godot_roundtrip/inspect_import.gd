extends SceneTree
## Loads an imported GLB scene and prints one JSON line per node:
## path, class, name, the component_id / prop_id metadata and the extras dictionary if any.
## Used by tools/blender/tests/test_godot_roundtrip.py; never touches the real project.

func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var scene_path: String = args[0] if args.size() > 0 else "res://asset.glb"
	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		printerr("ROUNDTRIP_ERROR could not load ", scene_path)
		quit(2)
		return
	var root: Node = packed.instantiate()
	_dump(root, root)
	var player: AnimationPlayer = _find_player(root)
	if player != null:
		for anim_name: StringName in player.get_animation_list():
			print("ROUNDTRIP_ANIM ", JSON.stringify({"name": String(anim_name), "length": player.get_animation(anim_name).length}))
	root.free()
	quit(0)


func _dump(node: Node, root: Node) -> void:
	var meta: Dictionary = {}
	for key: StringName in node.get_meta_list():
		meta[String(key)] = node.get_meta(key)
	var info: Dictionary = {
		"path": String(root.get_path_to(node)),
		"class": node.get_class(),
		"name": String(node.name),
		"meta": meta,
	}
	if node is CollisionShape3D:
		var shape: Shape3D = (node as CollisionShape3D).shape
		info["shape"] = shape.get_class() if shape != null else ""
	if node is MeshInstance3D:
		info["surfaces"] = _surfaces(node as MeshInstance3D)
	if node is Node3D:
		var n3: Node3D = node as Node3D
		info["position"] = [n3.position.x, n3.position.y, n3.position.z]
		info["scale"] = [n3.scale.x, n3.scale.y, n3.scale.z]
	print("ROUNDTRIP_NODE ", JSON.stringify(info))
	for child: Node in node.get_children():
		_dump(child, root)


## One entry per mesh surface: the material's name and what a material Track 3 drives needs
## (texture coordinates, a repeating albedo texture, a UV offset it can scroll).
func _surfaces(mi: MeshInstance3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if mi.mesh == null:
		return out
	for i: int in mi.mesh.get_surface_count():
		var mat: Material = mi.mesh.surface_get_material(i)
		var entry: Dictionary = {"material": "", "class": "", "has_uv": false}
		var arrays: Array = mi.mesh.surface_get_arrays(i)
		var uvs: Variant = arrays[Mesh.ARRAY_TEX_UV]
		if uvs != null and (uvs as PackedVector2Array).size() > 0:
			entry["has_uv"] = true
			var u_min: float = INF
			var u_max: float = -INF
			for uv: Vector2 in (uvs as PackedVector2Array):
				u_min = minf(u_min, uv.x)
				u_max = maxf(u_max, uv.x)
			entry["u_range"] = [u_min, u_max]
		if mat != null:
			entry["material"] = mat.resource_name
			entry["class"] = mat.get_class()
			if mat is BaseMaterial3D:
				var bm: BaseMaterial3D = mat as BaseMaterial3D
				entry["albedo_texture"] = bm.albedo_texture != null
				entry["texture_repeat"] = bm.texture_repeat
				entry["uv1_offset"] = [bm.uv1_offset.x, bm.uv1_offset.y, bm.uv1_offset.z]
		out.append(entry)
	return out


func _find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child: Node in node.get_children():
		var found: AnimationPlayer = _find_player(child)
		if found != null:
			return found
	return null
