extends GutTest
## The same pin keeps its axial momentum from the shovel to the bow.
const DT := 1.0 / 120.0
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const RING := Pin.PROFILE[5]
const PULL := Pin.MASS_KG * 9.8 * Pin.FRICTION
const Overlap := preload("res://tests/game/pin_overlap.gd")
var solver: RefCounted


func before_each() -> void:
	solver = GsPhysics.create(&"GsTransfer")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
	else:
		assert_not_null(solver)


func test_pit_contact_shares_traction_between_speed_and_spin_and_respects_the_stop() -> void:
	if solver == null:
		return
	var sheet := GsPhysics.create(&"GsReturn")
	var roll := PinDeck.BandRoll.new(0.0)
	var axis := Basis(Vector3.BACK, -PI * 0.5)
	var motion := Vector3(BallReturn.BAND_M_S, 0.0, BallReturn.BAND_M_S)
	var sliding := roll.trial(sheet, axis, motion, 0.0, 9.8, DT)
	assert_eq(sliding[PinDeck.BandRoll.SPEED], 0.0)
	assert_eq(sliding[PinDeck.BandRoll.SPIN], 0.0)
	var distance := 0.0
	var shift := 0.0
	for tick: int in 60:
		var trial := roll.trial(sheet, axis, motion, Pin.FRICTION, 9.8, DT)
		distance += trial[PinDeck.BandRoll.TRAVEL]
		shift += trial[PinDeck.BandRoll.SIDE_STEP]
		motion.y = trial[PinDeck.BandRoll.SPEED]
		motion.z -= trial[PinDeck.BandRoll.TRAVEL]
		roll.commit(trial)
	assert_between(distance / (BallReturn.BAND_M_S * 60 * DT), 0.53, 0.92, "share of the way of the sheet")
	assert_between(shift, 0.004, 0.008)
	assert_between(roll.spin * RING.y / BallReturn.BAND_M_S, 0.08, 0.32, "share of the speed of the sheet")
	assert_almost_eq(motion.y + roll.spin * RING.y, BallReturn.BAND_M_S, 0.00001)
	motion.z = 0.0
	var stopped := roll.trial(sheet, axis, motion, Pin.FRICTION, 9.8, DT)
	assert_eq(stopped[PinDeck.BandRoll.TRAVEL], 0.0)
	assert_eq(stopped[PinDeck.BandRoll.SPEED], 0.0)
	assert_gt(stopped[PinDeck.BandRoll.SPIN], roll.spin)


func test_both_heads_rock_and_the_print_keeps_turning_in_transit() -> void:
	if solver == null:
		return
	var previous := Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(6)
	hall.controller.clock_running = false
	var deck := hall.deck
	for column: int in 2:
		var pin := deck.pins[column]
		var axis := Basis(Vector3.BACK, PI * (column - 0.5))
		var at := deck._band_slot(column) + Vector3.BACK * 0.51
		pin.release_at(Transform3D(axis, at - axis * MID), Pin.State.PIT)
		pin.state = Pin.State.PIT
		assert_false(pin.freeze)
		assert_false(deck._on_path.has(pin))
	# The head drops onto the sheet, and the pin steps toward it as it rocks. The sheet still
	# slips under the pin then. A pin that rolls on its two rings also runs in a curve afterwards.
	var down := -0.8 * sin(PinDeck.BandRoll.REST_TILT)
	var steps := PackedFloat64Array([NAN, NAN])
	for tick: int in 31:
		await get_tree().physics_frame
		for column: int in 2:
			var pin := deck.pins[column]
			if is_nan(steps[column]) and pin.global_basis.y.y < down:
				steps[column] = (pin.to_global(MID).x - deck._band_slot(column).x) * signf(pin.global_basis.y.x)
	var before: Array[Transform3D] = []
	for column: int in 2:
		assert_between(steps[column], 0.002, 0.012, "the head comes down and the pin steps toward it")
		before.append(deck.pins[column].global_transform)
	var ticks := 27
	for tick: int in ticks:
		await get_tree().physics_frame
	for column: int in 2:
		var pin := deck.pins[column]
		var displacement := before[column] * MID - pin.to_global(MID)
		assert_between(displacement.z / (BallReturn.BAND_M_S * ticks * DT), 0.64, 0.94, "share of the way of the sheet")
		assert_gt(pin.global_basis.z.angle_to(before[column].basis.z), 0.25)
		assert_gt(pin.to_global(MID).z - deck._band_slot(column).z, 0.15)
		assert_true(pin.is_free())
		# The two heads meet on the way. They may touch, but only as deep as Jolt lets any contact be.
		for depth: float in Overlap.depths(pin, PinDeck.FEED_MASK).values():
			assert_lte(depth, Overlap.allowed())
		var on_belt := false
		for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD, 0.003):
			if ComponentRegistry.component_of(hit.collider) == &"ball_return.transport_band":
				on_belt = true
		assert_true(on_belt, "the moving collision surface touches the rolling pin")
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func test_contact_slip_drives_either_heading_and_airborne_spin_is_preserved() -> void:
	if solver == null:
		return
	for side: float in [-1.0, 1.0]:
		var axis := Basis(Vector3.BACK, -side * PI / 2.0)
		var start := Transform3D(axis, -(axis * MID))
		var velocity := Vector3.BACK * 0.36
		var end := start.translated(velocity * DT)
		var first: Vector2 = solver.roll_step(start, end, Vector3.ZERO, RING, 0.0, Pin.MOMENTS.y, PULL, DT)
		assert_almost_eq(first.y * side, PULL * RING.y * DT / Pin.MOMENTS.y, 0.00001)
		assert_almost_eq(first.x, first.y * DT * 0.5, 0.00001)
		var spin := first.y
		for tick: int in 12:
			spin = solver.roll_step(start, end, Vector3.ZERO, RING, spin, Pin.MOMENTS.y, PULL, DT).y
		assert_almost_eq(spin * side * RING.y, velocity.z, 0.00001)
		var coast: Vector2 = solver.roll_step(start, end, velocity, RING, spin, Pin.MOMENTS.y, 0.0, DT)
		assert_almost_eq(coast, Vector2(spin * DT, spin), Vector2.ONE * 0.00001)
		var riding: Vector2 = solver.roll_step(start, end, velocity, RING, 0.0, Pin.MOMENTS.y, PULL, DT)
		assert_almost_eq(riding, Vector2.ZERO, Vector2.ONE * 0.00001)


func test_crossing_to_a_bow_rolls_the_pin_and_a_wall_rejects_the_whole_step() -> void:
	if solver == null:
		return
	var axis := Basis(Vector3.RIGHT, -PI / 2.0)
	var pose := Transform3D(axis, -(axis * MID))
	var end := pose.translated(Vector3.RIGHT * 0.31)
	solver.setup(Pin.HEIGHT_M, Pin.MASS_KG, Pin.MOMENTS.x, 9.8, 0.0)
	solver.guide(pose, end, end, false, PackedVector3Array(), 2.0 * RING.y)
	solver.set_roller(RING, Pin.MOMENTS.y, 0.0)
	var clear := func(next: Transform3D) -> Transform3D: return next
	for tick: int in 24:
		pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, clear)
	assert_almost_eq(pose.basis.y, axis.y, Vector3.ONE * 0.00001)
	assert_gt(pose.basis.x.angle_to(axis.x), 0.7)
	var blocked := func(_next: Transform3D) -> bool: return false
	for tick: int in 6:
		assert_eq(solver.advance(pose, DT, 1.4, Pin.FRICTION, blocked), pose)
	assert_eq(solver.release_spin(), Vector3.ZERO)
	for tick: int in 70:
		pose = solver.advance(pose, DT, 1.4, Pin.FRICTION, clear)
	assert_true(solver.arrived())
	assert_almost_eq(pose * MID, end * MID, Vector3.ONE * 0.00001)


func test_spill_keeps_both_the_arriving_spin_and_the_last_angular_impulse() -> void:
	if solver == null:
		return
	var axis := Basis(Vector3.RIGHT, -PI / 2.0)
	var pose := Transform3D(axis, -(axis * MID))
	var end := pose.translated(Vector3.BACK * 0.31)
	solver.setup(Pin.HEIGHT_M, Pin.MASS_KG, Pin.MOMENTS.x, 9.8, 0.0)
	solver.guide(pose, end, end, false, PackedVector3Array(), 2.0 * RING.y)
	solver.set_roller(RING, Pin.MOMENTS.y, 3.0)
	solver.impact(Vector3.RIGHT * 2.5, axis.y * Pin.MOMENTS.y * 1.25)
	assert_true(solver.escaped())
	assert_almost_eq(solver.release_spin(), axis.y * 4.25, Vector3.ONE * 0.00001)


## How far the belly is past the point where the pan lets go. ShovelLoad
## changes the record 8 mm beyond the rolled bead.
func _past_bead(lift: ElevatorDrive, pin: Pin) -> float:
	var belly := pin.to_global(Vector3.UP * RING.x)
	var pan: Node3D = lift._shovels[0].node
	return (belly - pan.global_position).dot(lift._flights[0].global_basis.z) - (PinDeck.ShovelLoad.BEAD + 0.008)


func _spin(pin: Pin) -> float:
	return pin.angular_velocity.dot(pin.global_basis.y)


func test_loaded_shovel_rolls_the_real_pin_over_the_lip_and_into_the_turn() -> void:
	if solver == null:
		return
	var previous := Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	hall.controller.clock_running = false
	var deck := hall.deck
	var lift := deck._lift
	# Load a pan just below the cam and let the chain carry it there, as in
	# test_elevator_exit. Contact and gravity do the rest.
	lift.advance = fposmod(deck._tip_at - 0.119 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	await wait_physics_frames(2)
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var pin := deck.pins[0]
	var travel := lift.shovel_s(1)
	pin.release_at(Transform3D(axis, lift.pin_center(travel) - axis * MID), Pin.State.PATH)
	pin.ride_shovel()
	deck._queue_pin(pin)
	var entry: Dictionary = deck._on_path[pin]
	entry.tray = 1
	entry.lift_s = travel
	hall.controller.clock_running = true
	# The pan has 20 ticks beyond the tipping point to lose its load.
	var beyond := 0
	var past := PackedFloat64Array()
	for tick: int in 200:
		await get_tree().physics_frame
		if entry.tray < 0 or beyond >= 20:
			break
		past.append(_past_bead(lift, pin))
		if lift.shovel_s(1) >= deck._tip_at:
			beyond += 1
	assert_eq(entry.tray, -1)
	# The record follows the crossing at once and never comes before it.
	assert_gte(_past_bead(lift, pin), 0.0, "the pin rolls across the bead before its record changes")
	assert_lt(past[-2], 0.0, "the record changes as the belly crosses")
	assert_gt(pin.global_basis.x.angle_to(axis.x), 0.15, "printed face rolls over the lip")
	assert_lt(entry.roll.spin, -1.0)
	assert_lt(_spin(pin), -1.0)
	# A stopped motor holds the pan but not the pin (docs/NATIVE_INTAKE.md).
	# The pin keeps its roll and falls farther than the chain would have run.
	hall.controller.clock_running = false
	var pan := lift.shovel_s(1)
	var held := pin.global_transform
	await wait_physics_frames(10)
	assert_eq(lift.shovel_s(1), pan)
	assert_false(pin.freeze)
	assert_gt((held * MID).y - pin.to_global(MID).y, lift._pitch / ElevatorDrive.PULSE_INTERVAL_S * 10.0 * DT)
	assert_lt(_spin(pin), -1.0)
	hall.controller.clock_running = true
	var turned := 0.0
	for tick: int in 30:
		await get_tree().physics_frame
		turned += _spin(pin) * DT
	assert_gt(absf(turned), 0.5)
	# The wedges also turn the long axis. Same limits as test_elevator_exit,
	# where a pin loaded at this height reaches the shaft in 330 ticks.
	var shaft := deck._part(&"distributor.rear_shaft").global_position
	for tick: int in 330 - past.size() - 40:
		if pin.to_global(MID).z >= shaft.z:
			break
		await get_tree().physics_frame
	assert_gte(pin.to_global(MID).z, shaft.z)
	assert_gt(pin.global_basis.y.dot(Vector3.FORWARD), 0.90, "the pin lies lengthwise on the belt")
	assert_same(deck.pins[0], pin)
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)
	Config.set_game_mode(previous)
	ComponentRegistry.clear()
