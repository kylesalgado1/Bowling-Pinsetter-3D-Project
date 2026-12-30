extends GutTest
## Check the same geometry used by the rendered machine, including on a
## headless runner. Physics bodies keep their own coarse contact surfaces.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const Rollers := preload("res://scripts/bowling/transfer_rollers.gd")
const Traction := preload("res://scripts/bowling/belt_traction.gd")
const Bow := preload("res://scripts/bowling/split_bow.gd")
const PIT := AABB(Vector3(-0.72, -0.10, -0.363354), Vector3(1.44, 0.10, 0.869448))


func test_band_fits_both_rollers_and_has_an_unbroken_load_face() -> void:
	var web := Profile.new()
	web.sheet(PIT)
	var mesh := web.build()
	assert_almost_eq(mesh.get_aabb().position, PIT.position, Vector3.ONE * 0.00001)
	assert_almost_eq(mesh.get_aabb().end, PIT.end, Vector3.ONE * 0.00001)
	var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var lo := PIT.position.z + 0.05
	var hi := PIT.end.z - 0.05
	var tangent_samples := 0
	var side_points := 0
	for p: Vector3 in web.rest:
		if absf(p.x) < 0.00001 and absf(p.y) < 0.00001:
			tangent_samples += 1
		if absf(p.x) > 0.719 and p.y < -0.00001 and p.y > -0.00499:
			side_points += 1
	assert_gte(tangent_samples, 17, "continuous top samples for loaded sag")
	assert_gt(side_points, 0, "both long edges roll over into the side plies")
	var error := 0.0
	for p: Vector3 in vertices:
		if absf(p.x) < 0.7 and (p.z < lo or p.z > hi):
			var r := Vector2(p.y + 0.05, p.z - clampf(p.z, lo, hi)).length()
			error = maxf(error, minf(absf(r - 0.05), absf(r - 0.045)))
	assert_lt(error, 0.00001, "5 mm sheet follows the 45 mm roller all round")


func test_round_cord_has_a_constant_section_and_one_continuous_loop() -> void:
	var set := Profile.new()
	var span := PackedVector3Array([Vector3.ZERO, Vector3.BACK * 0.7])
	set.cord(span, 0.072)
	var mesh := set.build()
	var data := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = data[Mesh.ARRAY_TEX_UV]
	var travel := 0.0
	var edges := 0
	var error := 0.0
	var facing := 1.0
	for i: int in v.size():
		var center := Vector3(0, 0, clampf(v[i].z, 0.0, 0.7))
		var radial := (v[i] - center).slide(Vector3.RIGHT).normalized()
		var offset := v[i] - center - radial * 0.072
		error = maxf(error, absf(offset.length() - 0.006))
		facing = minf(facing, offset.normalized().dot(n[i]))
		travel = maxf(travel, uv[i].y)
		if is_zero_approx(uv[i].y):
			edges += 1
	assert_lt(error, 0.00001)
	assert_gt(facing, 0.999, "smooth radial normals on both pulley arcs")
	assert_gte(edges, 12)
	assert_almost_eq(travel, 1.4 + TAU * 0.072, 0.00001, "UV distance includes both wraps")


func test_increasing_shaft_travel_runs_the_whole_load_face_toward_the_elevator() -> void:
	var web := Profile.new()
	web.sheet(PIT)
	var data := web.build().surface_get_arrays(0)
	var uv: PackedVector2Array = data[Mesh.ARRAY_TEX_UV]
	var loop: PackedVector2Array = data[Mesh.ARRAY_TEX_UV2]
	var start := PIT.end.z - 0.05
	var circuit := 2.0 * (PIT.size.z - 0.1) + TAU * 0.0475
	var error := 0.0
	for i: int in web.rest.size():
		# The shader samples UV.y - advance_m. A mark with larger UV.y
		# must lie closer to the elevator on both edges and in the centre.
		error = maxf(error, absf(uv[i].y - (start - web.rest[i].z)))
		error = maxf(error, absf(loop[i].x - circuit))
	assert_lt(error, 0.00001)


func test_station_cord_and_rollers_meet_the_contact_plane_on_both_leaves() -> void:
	for side: int in [-1, 1]:
		var leaf := RigidBody3D.new()
		var size := Vector3(0.064, 0.012, 0.378)
		Bow._bar(leaf, Vector3(-side * 0.034, 0.003, 0), size, StandardMaterial3D.new())
		var slot := leaf.get_child(0) as CollisionShape3D
		var part := slot.get_child(0) as MeshInstance3D
		var finish := ShaderMaterial.new()
		var period := Rollers.fit(part, slot, finish)
		assert_eq((slot.shape as BoxShape3D).size, size)
		assert_eq(part.mesh.get_surface_count(), 3)
		for i: int in 2:
			assert_same(part.get_active_material(i), finish)
			var data := part.mesh.surface_get_arrays(i)
			var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
			var loop: PackedVector2Array = data[Mesh.ARRAY_TEX_UV2]
			var box := AABB(points[0], Vector3.ZERO)
			for point: Vector3 in points:
				box = box.expand(point)
			assert_almost_eq(box.end.y, size.y * 0.5, 0.00001)
			if i == 0:
				assert_almost_eq(loop[0].x, period, 0.00001)
				assert_lt(box.get_center().x * side, 0.0, "the cord faces the opening")
				assert_almost_eq(box.size.z, size.z, 0.00001)
			else:
				assert_almost_eq(loop[0].x, -Rollers.SLEEVE, 0.00001)
				assert_gt(box.get_center().x * side, 0.0, "outboard cross rollers")
		leaf.free()


func test_tread_displacement_uses_each_shaft_speed_through_coast_and_stop() -> void:
	var feed := Traction.new()
	var run := Traction.Run.new()
	run.crossover = true
	run.surface = ShaderMaterial.new()
	run.surface.shader = preload("res://shaders/distributor_tread.gdshader")
	run.period = Vector2(TAU * Rollers.SLEEVE, 0.76)
	feed.runs[RID()] = run
	run.demand = 0.44
	run.cross_demand = -0.23
	var expected := Vector2.ZERO
	var dt := 1.0 / 120.0
	for tick: int in 300:
		if tick == 240:
			run.demand = 0.0
			run.cross_demand = 0.0
		feed.step(dt)
		expected += Vector2(run.lateral, run.speed) * dt
		if tick == 240:
			assert_gt(run.speed, 0.0, "the belt still has momentum")
			assert_lt(run.lateral, 0.0)
	var seen := Vector2(run.surface.get_shader_parameter(&"cross_m"), run.surface.get_shader_parameter(&"advance_m"))
	assert_almost_eq(seen, expected.posmodv(run.period), Vector2.ONE * 0.00001)
	feed.step(dt)
	assert_eq(run.travel, seen, "both marks stop when the shafts stop")
	feed.reset()
	assert_eq(run.surface.get_shader_parameter(&"advance_m"), 0.0)
	assert_eq(run.surface.get_shader_parameter(&"cross_m"), 0.0)
