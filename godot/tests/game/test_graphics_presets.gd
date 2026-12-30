extends GutTest
## The look of the building: four presets, the emergency lighting and the painted fittings. The picture may change,
## the machine may not: nothing here owns a collider, and no preset touches a component's own visibility.

var hall: BowlingCenter
var graphics: GraphicsSettings
var lighting: CenterLighting


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	graphics = GraphicsSettings.find(get_tree())
	lighting = CenterLighting.find(get_tree())


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _shadowed_rows() -> int:
	var count: int = 0
	for row: AreaLight3D in lighting.rows:
		count += int(row.shadow_enabled)
	return count


func _casting() -> int:
	var count: int = 0
	for node: Node in hall.find_children("*", "MeshInstance3D", true, false):
		count += int((node as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	return count


func _hidden_components() -> int:
	var count: int = 0
	for node: Node in hall.find_children("*", "MeshInstance3D", true, false):
		count += int(ComponentRegistry.component_of(node) != &"" and not (node as MeshInstance3D).visible)
	return count


func test_each_preset_switches_its_own_lamps_and_effects() -> void:
	var rows: Array[int] = []
	var casting: Array[int] = []
	var hidden: int = _hidden_components()
	for name: String in GraphicsSettings.NAMES:
		assert_true(graphics.apply_preset(name), name)
		var low: bool = name == "Low"
		assert_ne(hall.get_viewport().msaa_3d, Viewport.MSAA_DISABLED, name + " smooths thin edges")
		assert_eq(lighting.rows[0].visible, not low, name + " area lights")
		assert_eq(lighting.plain[0].visible, low, name + " plain lamps")
		assert_eq(hall._environment.ssr_enabled, name in ["High", "Ultra"], name + " reflections")
		assert_eq(hall._environment.ssao_enabled, not low, name + " ambient shadow")
		assert_eq(_hidden_components(), hidden, name + " hides no component")
		rows.append(_shadowed_rows())
		casting.append(_casting())
	assert_eq(rows, [0, 1, 2, 3] as Array[int], "shadowed rows from Low to Ultra")
	for i: int in 3:
		assert_lt(casting[i], casting[i + 1], "%s lets more parts cast a shadow than %s" % [GraphicsSettings.NAMES[i + 1], GraphicsSettings.NAMES[i]])
	assert_false(graphics.apply_preset("cinematic"), "an unknown preset is refused")


func test_presets_come_back_to_where_they_were() -> void:
	graphics.apply_preset("Ultra")
	var before: int = _casting()
	graphics.apply_preset("Low")
	graphics.apply_preset("Ultra")
	assert_eq(_casting(), before)


func test_the_machine_keeps_running_while_the_preset_changes() -> void:
	var tick: int = Engine.get_physics_frames()
	var rate: int = Engine.physics_ticks_per_second
	for name: String in GraphicsSettings.NAMES:
		graphics.apply_preset(name)
		assert_eq(Engine.physics_ticks_per_second, rate)
		assert_eq(Engine.time_scale, 1.0)
	await wait_physics_frames(5)
	assert_gt(Engine.get_physics_frames(), tick)


func test_emergency_fittings_take_over_when_the_overhead_lights_go_out() -> void:
	graphics.apply_preset("High")
	for beam: SpotLight3D in lighting.emergency:
		assert_false(beam.visible)
	graphics.set_overhead_lights(false)
	assert_false(lighting.rows.any(func(row: AreaLight3D) -> bool: return row.visible))
	assert_true(lighting.emergency.all(func(beam: SpotLight3D) -> bool: return beam.visible))
	graphics.set_overhead_lights(true)
	assert_true(lighting.rows.all(func(row: AreaLight3D) -> bool: return row.visible))
	assert_false(lighting.emergency[0].visible)


func test_the_trouble_light_colours_the_air_only_while_it_is_lit() -> void:
	await wait_process_frames(3)
	assert_eq(lighting.beacons.size(), 4)
	for index: int in 4:
		var lamp: AABB = ComponentRegistry.world_aabb(&"elevator.trouble_light" if index == 0 else ComponentRegistry.instance_id(&"elevator.trouble_light", index + 1))
		assert_almost_eq(lighting.beacons[index].global_position, lamp.get_center(), Vector3.ONE * 0.001)
		assert_false(lighting.beacons[index].visible, "nothing is wrong on lane %d" % (index + 1))
	lighting.set_beacon(2, true)
	assert_true(lighting.beacons[2].visible)
	assert_false(lighting.beacons[1].visible)


## The routes, the drop-down openings and the ladders are colliders. Decoration must never be one.
func test_nothing_painted_hung_or_lit_can_be_bumped_into() -> void:
	for part: Node3D in [CenterBuilding.find(get_tree()).fitout, lighting]:
		assert_gt(part.get_child_count(), 5, part.name)
		assert_eq(part.find_children("*", "CollisionObject3D", true, false).size(), 0, part.name)
		assert_eq(part.find_children("*", "CollisionShape3D", true, false).size(), 0, part.name)


func test_the_reflection_atlas_has_room_for_every_probe() -> void:
	var probes: Array[Node] = hall.find_children("*", "ReflectionProbe", true, false)
	assert_gt(probes.size(), 0)
	assert_true(probes.size() <= int(ProjectSettings.get_setting("rendering/reflections/reflection_atlas/reflection_count")), "a probe without a place in the atlas (project.godot) is not drawn")


func test_every_lane_carries_its_number() -> void:
	await wait_process_frames(3)
	for number: int in range(1, 5):
		var picture: String = "paint_%02d.webp" % number
		var signs: Array[Node] = hall.find_children("*", "Decal", true, false).filter(func(node: Node) -> bool: return (node as Decal).texture_albedo.resource_path.ends_with(picture))
		assert_gt(signs.size(), 2, "lane %d is numbered in the hall, over the machine and on the floor" % number)
