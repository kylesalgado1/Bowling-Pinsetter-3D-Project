extends GutTest
## Component registration from the imported GLBs (Track 3 tests, docs/ASSET_CONTRACT.md section 3):
## for the lane, the environment and the pinsetter, registering by glTF metadata and registering
## by the sidecar alone (use_metadata = false) yield the same component id set; every registered
## id exists in data/components/components.json; every component resolves by id and every node
## traces back to its id through metadata, never through a node path.

const ASSETS: PackedStringArray = ["lane", "environment", "pinsetter"]


func before_each() -> void:
	ComponentRegistry.clear()


func after_each() -> void:
	ComponentRegistry.clear()


func _instance(asset: String) -> Node3D:
	var packed: PackedScene = load("res://assets/models/%s.glb" % asset) as PackedScene
	assert_not_null(packed, "%s.glb imported" % asset)
	var root: Node3D = packed.instantiate() as Node3D
	add_child_autofree(root)
	return root


func _register(asset: String, use_metadata: bool) -> Dictionary:
	ComponentRegistry.clear()
	var root: Node3D = _instance(asset)
	var count: int = ComponentRegistry.register_scene(root, asset, use_metadata)
	var result: Dictionary = {
		"count": count,
		"ids": ComponentRegistry.ids(),
		"metadata_hits": ComponentRegistry.last_metadata_hits,
		"sidecar_hits": ComponentRegistry.last_sidecar_hits,
		"root": root,
	}
	return result


func test_metadata_and_sidecar_register_the_same_ids() -> void:
	var known: Dictionary = Config.core_data().components
	for asset: String in ASSETS:
		var by_metadata: Dictionary = _register(asset, true)
		var meta_ids: PackedStringArray = by_metadata["ids"]
		assert_gt(meta_ids.size(), 0, "%s: components registered by metadata" % asset)
		assert_gt(int(by_metadata["metadata_hits"]), 0, "%s: metadata was used" % asset)
		var by_sidecar: Dictionary = _register(asset, false)
		var side_ids: PackedStringArray = by_sidecar["ids"]
		assert_eq(int(by_sidecar["metadata_hits"]), 0, "%s: metadata ignored on the fallback pass" % asset)
		assert_gt(int(by_sidecar["sidecar_hits"]), 0, "%s: the sidecar resolved the nodes" % asset)
		assert_eq(side_ids, meta_ids, "%s: the sidecar fallback yields the same id set" % asset)
		assert_eq(int(by_sidecar["count"]), int(by_metadata["count"]), "%s: same component count" % asset)
		for id: String in meta_ids:
			assert_true(known.has(id), "%s: '%s' exists in components.json" % [asset, id])


func test_components_resolve_by_id_not_by_path() -> void:
	for asset: String in ASSETS:
		ComponentRegistry.clear()
		var root: Node3D = _instance(asset)
		ComponentRegistry.register_scene(root, asset)
		for id: String in ComponentRegistry.ids():
			var node: Node3D = ComponentRegistry.node_of(StringName(id))
			assert_not_null(node, "%s: %s has a node" % [asset, id])
			if node == null:
				continue
			assert_true(root.is_ancestor_of(node), "%s: %s belongs to this scene" % [asset, id])
			# The node's id comes from the stamped metadata (component_of), not from its name: Godot
			# node names cannot hold the dots of a component id (CLAUDE.md).
			assert_eq(ComponentRegistry.component_of(node), StringName(id), "%s: %s traces back by metadata" % [asset, id])
			assert_false(String(node.name).contains("."), "%s: node names never carry the id" % asset)
			assert_true(ComponentRegistry.has_component(StringName(id)))
			assert_false(ComponentRegistry.entry(StringName(id)).is_empty(), "%s: %s has a registry entry" % [asset, id])


func test_the_three_assets_together_have_no_duplicate_components() -> void:
	var known: Dictionary = Config.core_data().components
	var total: int = 0
	for asset: String in ASSETS:
		var root: Node3D = _instance(asset)
		total += ComponentRegistry.register_scene(root, asset)
	var ids: PackedStringArray = ComponentRegistry.ids()
	assert_eq(ids.size(), total, "every component is registered from exactly one asset")
	for id: String in ids:
		assert_true(known.has(id))
	for id: StringName in [&"lane.foul_line", &"lane.pin_deck", &"table.swing_shaft", &"table.switch_ts1", &"nexgen.assembly"]:
		assert_true(ComponentRegistry.has_component(id), "%s registered from the GLBs" % id)
