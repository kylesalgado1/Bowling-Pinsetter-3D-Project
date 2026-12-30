extends GutTest
## Native reduced-coordinate checks. Mounted tests use real Jolt contacts
## and actual controller switch readings in test_transfer_impact.gd.

const DT := 1.0 / 120.0
const G := 9.8
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const MASS := Pin.MASS_KG
var solver: RefCounted


func before_each() -> void:
	solver = GsPhysics.create(&"GsTransfer")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
	else:
		assert_not_null(solver)
	if solver != null:
		solver.setup(Pin.HEIGHT_M, MASS, Pin.MOMENTS.x, G, 0.0)


func _clear(pose: Transform3D) -> Transform3D:
	return pose


func test_guide_turn_depends_on_inertia_at_the_same_belt_speed() -> void:
	if solver == null:
		return
	var start := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3.UP)
	var heading := Basis(Vector3.UP, 0.48) * start.basis
	var bow := Transform3D(heading, start * MID + Vector3.BACK * 0.52 - heading * MID)
	var turns := PackedFloat32Array()
	for moment: float in [Pin.MOMENTS.x, 4.0 * Pin.MOMENTS.x]:
		solver.setup(Pin.HEIGHT_M, MASS, moment, G, 1.4)
		solver.guide(start, bow, bow, false, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
		var pose := start
		for tick: int in 5:
			pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, _clear)
		assert_almost_eq((pose * MID).z - (start * MID).z, 5.0 * DT * 1.4, 0.00001)
		turns.append(start.basis.y.angle_to(pose.basis.y))
		for tick: int in 150:
			pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, _clear)
			if solver.arrived():
				break
		assert_true(solver.arrived())
		assert_lt(pose.basis.y.angle_to(bow.basis.y), 0.002)
	assert_gt(turns[1], 0.0)
	assert_gt(turns[0], turns[1] * 2.0)


func test_chute_keeps_the_pin_mark_even_if_the_receiver_has_a_different_roll() -> void:
	if solver == null:
		return
	var guide := Basis(Vector3.RIGHT, -PI / 2.0)
	var arrival := guide * Basis(Vector3.UP, 1.12)
	var pose := Transform3D(arrival, Vector3.UP)
	var target := Transform3D(guide, pose.origin + Vector3.DOWN * 0.30)
	solver.guide(pose, pose, target, true, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
	for tick: int in 60:
		pose = solver.advance(pose, DT, 0.0, Pin.FRICTION, _clear)
		if solver.arrived():
			break
	assert_true(solver.arrived())
	assert_lt(pose.basis.x.angle_to(arrival.x), 0.0001)


func test_handoff_keeps_crosswise_motion_until_a_hard_contact() -> void:
	if solver == null:
		return
	var pose := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3.UP)
	var bow := pose.translated(Vector3.BACK * 0.47)
	solver.guide(pose, bow, bow, false, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
	var incoming := Vector3(-0.25, -0.13, 0.76)
	var spin := Vector3(0.0, 2.0, 0.45)
	solver.arrive(incoming, spin)
	assert_almost_eq(solver.release_velocity(), incoming.slide(Vector3.UP), Vector3.ONE * 0.00001)
	assert_almost_eq(solver.release_spin(), spin, Vector3.ONE * 0.00001)
	var next: Transform3D = solver.advance(pose, DT, 1.4, Pin.FRICTION, _clear)
	assert_lt((next * MID).x, (pose * MID).x)
	assert_lt(next.basis.y.x, 0.0)
	var wall := func(_attempt: Transform3D) -> bool: return false
	assert_eq(solver.advance(next, DT, 1.4, Pin.FRICTION, wall), next)
	assert_eq(solver.release_velocity(), Vector3.ZERO)
	assert_eq(solver.release_spin(), Vector3.ZERO)


func test_rail_overlap_requires_traction_and_cannot_skip_a_blocked_climb() -> void:
	if solver == null:
		return
	var pose := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3.UP)
	var bow := pose.translated(Vector3(0.0, 0.023, 0.24))
	var rail := func(attempt: Transform3D) -> Variant:
		if attempt.origin.y > 1.008 and attempt.origin.y < 1.018:
			return false
		attempt.origin.y = maxf(attempt.origin.y, bow.origin.y)
		return attempt
	solver.guide(pose, bow, bow, false, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
	assert_eq(solver.advance(pose, DT, 0.0, Pin.FRICTION, rail), pose)
	for tick: int in 60:
		pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, rail)
	assert_between(pose.origin.y, 1.006, 1.008)
	assert_true(solver.jammed())
	assert_false(solver.arrived())
	assert_eq(solver.speed_m_s(), 0.0)


func test_chute_acceleration_and_energy_converge_across_tick_rates() -> void:
	if solver == null:
		return
	var drop := Vector3(0.0, -0.32, 0.074)
	var top := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3.UP)
	var mu := Pin.FRICTION
	var a := G * (-drop.normalized().y - mu * drop.normalized().z)
	for hz: int in [60, 120, 240]:
		solver.setup(Pin.HEIGHT_M, MASS, Pin.MOMENTS.x, G, 0.0)
		solver.guide(top, top, top.translated(drop), true, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
		var pose := top
		for i: int in roundi(hz / 5.0):
			pose = solver.advance(pose, 1.0 / hz, 0.0, mu, _clear)
		var displacement := (pose * MID) - (top * MID)
		assert_almost_eq(displacement.length(), 0.5 * a * 0.2 * 0.2, 0.00001)
		assert_almost_eq(solver.speed_m_s(), 0.2 * a, 0.00001)
		var kinetic := 0.5 * MASS * pow(solver.speed_m_s(), 2.0)
		assert_almost_eq(kinetic, MASS * G * (-displacement.y - mu * displacement.z), 0.0001)
		assert_false(solver.arrived())


func test_seized_belt_and_clearance_have_no_stored_advance() -> void:
	if solver == null:
		return
	var pose := Transform3D.IDENTITY
	var target := pose.translated(Vector3.RIGHT * 0.3)
	solver.guide(pose, target, target, false, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
	var stop := func(_next: Transform3D) -> bool: return false
	for tick: int in 60:
		pose = solver.advance(pose, DT, 1.4, 0.35, stop)
	assert_eq(pose, Transform3D.IDENTITY)
	assert_true(solver.jammed())
	assert_eq(solver.speed_m_s(), 0.0)
	assert_almost_eq(solver.slip_m_s(), 1.4, 0.00001)
	assert_almost_eq(solver.load_n(), 0.35 * MASS * G, 0.00001)
	pose = solver.advance(pose, DT, 1.4, 0.35, _clear)
	assert_almost_eq(pose.origin.x, 0.5 * 0.35 * G * DT * DT, 0.000001)
	assert_false(solver.jammed())
	for tick: int in 120:
		pose = solver.advance(pose, DT, 1.4, 0.35, _clear)
	assert_true(solver.arrived())
	assert_almost_eq(pose.origin.x, 0.3, 0.00001)


func test_misaligned_load_escapes_a_closed_capture_envelope() -> void:
	if solver == null:
		return
	var pose := Transform3D.IDENTITY
	var target := pose.translated(Vector3.DOWN * 0.32)
	solver.guide(pose, pose, target, true, PackedVector3Array(), PinDeck.PIN_RADIUS_M * 2.0)
	pose = solver.advance(pose, DT, 1.4, 0.35, _clear)
	var displaced := pose.translated(Vector3.RIGHT * 0.05)
	assert_eq(solver.advance(displaced, DT, 1.4, 0.35, _clear), displaced)
	assert_true(solver.escaped())
	assert_false(solver.arrived())
	assert_lt(solver.release_velocity().y, 0.0)


func test_unseated_grip_release_preserves_lateral_position_and_momentum() -> void:
	if solver == null:
		return
	var support := GsPhysics.create(&"GsPinSupport")
	support.setup(Pin.HOLDER_GRIP, Pin.COG_HEIGHT_M, MASS, Pin.MOMENTS.x, Vector3.DOWN * G)
	var from := Transform3D(Basis.IDENTITY, Vector3(0.023, 0.045, 0.0))
	support.advance(from, DT, 1, Vector3.ZERO, Pin.HOLDER_LIMIT)
	var at: Transform3D = support.advance(from.translated(Vector3(0.002, -0.003, 0.0)), DT, 2, Vector3.ZERO, Pin.HOLDER_LIMIT)
	var before: Vector3 = support.release_velocity()
	assert_eq(support.set_down(0.0), at)
	assert_eq(support.release_velocity(), before)
	assert_gt(before.x, 0.1)
	assert_lt(before.y, -0.2)
	var seated: Transform3D = support.set_down(at.origin.y)
	assert_almost_eq(seated.origin.x, at.origin.x, 0.00001)
	assert_almost_eq(support.release_velocity().y, 0.0, 0.00001)
	assert_almost_eq(support.release_velocity().x, before.x, 0.00001)


func test_diagonal_turn_clears_the_end_of_a_parked_pin_before_crossing() -> void:
	if solver == null:
		return
	# At the first occupied bow the two centres pass widely apart but
	# the leading end of the moving pin would cut across the parked head.
	var basis := Basis(Vector3.RIGHT, -PI / 2.0)
	var start := Vector3(-0.115, 1.074, -19.558)
	var parked := Vector3(-0.152, 1.076, -19.179)
	var target := Vector3(-0.457, 1.074, -19.179)
	var seat := Transform3D(basis, target - basis * MID)
	var pose := Transform3D(basis, start - basis * MID)
	solver.guide(pose, seat, seat, false, PackedVector3Array([parked]), PinDeck.PIN_RADIUS_M * 2)
	var peak := start.y
	for tick: int in 220:
		pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, _clear)
		peak = maxf(peak, (pose * MID).y)
		if solver.arrived():
			break
	assert_true(solver.arrived())
	assert_gt(peak, parked.y + PinDeck.PIN_RADIUS_M * 2.0)
	assert_almost_eq(pose * MID, target, Vector3.ONE * 0.001)
