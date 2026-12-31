extends GutTest
## Check the same geometry used by the rendered machine, including on a
## headless runner. Physics bodies keep their own coarse contact surfaces.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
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
