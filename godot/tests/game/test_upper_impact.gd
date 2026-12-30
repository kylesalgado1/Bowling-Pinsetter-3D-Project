extends GutTest
## Contact at the actual pin profile on the upper distributor belts.

const BODY := Vector4(Pin.MASS_KG, Pin.MOMENTS.y, Pin.MOMENTS.x, Pin.COG_HEIGHT_M)
const MATERIAL := Vector2(Pin.FRICTION, Pin.BOUNCE)
const DT := 1.0 / 120.0
const V := Vector3.BACK
var solver: RefCounted
var rear := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(-0.3, 1.0, -19.5))
var front := rear.translated(V * Pin.HEIGHT_M)


func before_each() -> void:
	solver = GsPhysics.create(&"GsTransfer")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
	else:
		assert_not_null(solver)
	if solver != null:
		solver.setup(Pin.HEIGHT_M, Pin.MASS_KG, Pin.MOMENTS.x, 9.8, 0.0)


func _hit(a: Transform3D, b: Transform3D, va: Vector3, vb := Vector3.ZERO,
		wa := Vector3.ZERO, fixed := false) -> PackedVector3Array:
	return solver.upper_impact(a, b, va, vb, wa, Vector3.ZERO, PackedVector2Array(Pin.PROFILE), BODY, MATERIAL, fixed)


func _angular_momentum(pose: Transform3D, v: Vector3, w: Vector3, point: Vector3) -> Vector3:
	var arm := pose * (Vector3.UP * Pin.COG_HEIGHT_M) - point
	var axial := w.project(pose.basis.y)
	return arm.cross(v * Pin.MASS_KG) + axial * Pin.MOMENTS.y + (w - axial) * Pin.MOMENTS.x


func test_end_on_impact_passes_momentum_to_the_leading_pin() -> void:
	if solver == null:
		return
	assert_true(_hit(rear, front.translated(V * 0.003), V).is_empty())
	var hit := _hit(rear, front, V)
	assert_eq(hit.size(), 7)
	assert_almost_eq(hit[0].z, (1.0 - Pin.BOUNCE) * 0.5, 0.0001)
	assert_almost_eq(hit[1].z, (1.0 + Pin.BOUNCE) * 0.5, 0.0001)
	assert_almost_eq(hit[5], (hit[0] - V) * Pin.MASS_KG, Vector3.ONE * 0.0001)
	assert_almost_eq(hit[6], rear.origin, Vector3.ONE * 0.00001)
	assert_lt(hit[2].length() + hit[3].length(), 0.0001)


func test_rebound_decays_under_traction_and_station_guide_has_a_backstop() -> void:
	if solver == null:
		return
	var hit := _hit(rear, front, V, Vector3.ZERO, Vector3.ZERO, true)
	assert_almost_eq(hit[0].z, -Pin.BOUNCE, 0.0001)
	assert_eq(hit[1], Vector3.ZERO)
	assert_eq(hit[3], Vector3.ZERO)
	solver.set_speed_m_s(hit[0].z)
	assert_lt(solver.convey(DT, 1.4, Pin.FRICTION), 0.0)
	assert_gt(solver.speed_m_s(), hit[0].z)
	solver.convey(0.2, 1.4, Pin.FRICTION)
	assert_gt(solver.speed_m_s(), 0.0)
	solver.guide(rear, front, front, false, PackedVector3Array(), 0.121)
	solver.set_spin_rad_s(4.0)
	assert_almost_eq(solver.release_spin(), rear.basis.y * 4, Vector3.ONE * 0.00001)
	solver.set_speed_m_s(-0.4)
	var next: Transform3D = solver.advance(rear, DT, 1.4, Pin.FRICTION, func(p: Transform3D) -> Transform3D: return p)
	assert_gt(next.origin.z, rear.origin.z)


func test_slow_queue_passes_belt_load_without_repeated_bounces() -> void:
	if solver == null:
		return
	for tick: int in 20:
		solver.convey(DT, 1.4, Pin.FRICTION)
		var v: Vector3 = V * solver.speed_m_s()
		var pair := _hit(rear, front, v)
		assert_almost_eq(pair[0], v * 0.5, Vector3.ONE * 0.00001)
		assert_almost_eq(pair[1], pair[0], Vector3.ONE * 0.00001)
		var stopped := _hit(rear, front, v, Vector3.ZERO, Vector3.ZERO, true)
		assert_almost_eq(stopped[5].length() / DT, solver.load_n(), 0.0001)
		solver.set_speed_m_s(stopped[0].z)
		assert_almost_eq(solver.speed_m_s(), 0.0, 0.00001)


func test_separating_contact_corrects_penetration_without_a_second_kick() -> void:
	if solver == null:
		return
	var hit := _hit(rear, front.translated(-V * 0.002), Vector3.ZERO, V)
	assert_eq(hit[0], Vector3.ZERO)
	assert_eq(hit[1], V)
	assert_eq(hit[5], Vector3.ZERO)
	assert_lt(hit[4].z, -0.002)


func test_belly_hit_turns_both_pins_and_surface_friction_transfers_spin() -> void:
	if solver == null:
		return
	var a := Transform3D(Basis(Vector3.BACK, PI / 2.0), rear.origin)
	var b := a.translated(V * 2.0 * Pin.PROFILE[5].y)
	var w := a.basis.y * 4.0
	var hit := _hit(a, b, V, Vector3.ZERO, w)
	assert_almost_eq(hit[0] + hit[1], V, Vector3.ONE * 0.00001)
	assert_gt(hit[2].y, 0.1)
	assert_lt(hit[3].y, -0.1)
	assert_lt(absf(hit[2].dot(a.basis.y)), 4.0)
	assert_gt(absf(hit[3].dot(b.basis.y)), 0.1)
	assert_lte(hit[5].slide(V).length(), Pin.FRICTION * absf(hit[5].z) + 0.00001)
	assert_almost_eq(hit[6], a.origin + a.basis.y * Pin.PROFILE[5].x + V * Pin.PROFILE[5].y, Vector3.ONE * 0.00001)
	var before := _angular_momentum(a, V, w, hit[6])
	var after := _angular_momentum(a, hit[0], hit[2], hit[6]) + _angular_momentum(b, hit[1], hit[3], hit[6])
	assert_almost_eq(after, before, Vector3.ONE * 0.00001)


func test_crossed_belts_allow_neck_clearance_and_resolve_vertical_hits() -> void:
	if solver == null:
		return
	var a := Transform3D(Basis(Vector3.BACK, PI / 2.0), rear.origin)
	var neck := a.origin + a.basis.y * Pin.PROFILE[10].x
	var b := Transform3D(rear.basis, neck - rear.basis.y * Pin.PROFILE[5].x)
	assert_true(_hit(a, b.translated(Vector3.UP * 0.095), Vector3.UP).is_empty())
	b = b.translated(Vector3.UP * 0.082)
	var hit := _hit(a, b, Vector3.UP)
	assert_gt(hit[1].y, 0.1)
	assert_lt(hit[4].y, 0.0)
	var reverse := _hit(b, a, Vector3.ZERO, Vector3.UP)
	assert_almost_eq(hit[5], -reverse[5], Vector3.ONE * 0.00001)
	assert_almost_eq(hit[6], reverse[6], Vector3.ONE * 0.00001)


func test_pose_delta_returns_world_spin_across_the_angle_wrap() -> void:
	if solver == null:
		return
	var axis := Vector3(1, 2, 3).normalized()
	var before := Basis(axis, PI - DT) * rear.basis
	var after := Basis(axis, PI + DT) * rear.basis
	assert_almost_eq(solver.angular_velocity(before, after, DT), axis * 2, Vector3.ONE * 0.0001)
	assert_eq(solver.angular_velocity(before, after, 0.0), Vector3.ZERO)
