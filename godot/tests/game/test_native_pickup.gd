extends GutTest
## Exercise the mounted band, receiving flight and lip without a fault draw.

const DT := 1.0 / 120.0
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const Pan := preload("res://scripts/bowling/elevator_pan.gd")
const DOWNHILL := Vector3(0, Pan.NORMAL.z, -Pan.NORMAL.y)
const APPROACH := -0.150
var solver: RefCounted


func before_each() -> void:
	solver = GsPhysics.create(&"GsPickup")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
	else:
		assert_not_null(solver)


func test_queue_traction_pushes_only_along_the_sheet_and_cannot_pull_a_faster_pin() -> void:
	if solver == null:
		return
	var sheet := GsPhysics.create(&"GsReturn")
	var step := Vector3(0.0, 0.001, -0.005)
	var loaded: Vector3 = sheet.pin_traction(step, Vector3.ZERO, 0.76, Pin.MASS_KG, 9.8)
	assert_almost_eq(loaded, Vector3.FORWARD * (Pin.MASS_KG * 0.65 * 9.8), Vector3.ONE * 0.00001)
	assert_eq(sheet.pin_traction(step, Vector3.FORWARD, 0.76, Pin.MASS_KG, 9.8), Vector3.ZERO)
	assert_eq(sheet.pin_traction(Vector3.UP, Vector3.ZERO, 0.76, Pin.MASS_KG, 9.8), Vector3.ZERO)


func test_stalled_band_load_has_to_accelerate_again() -> void:
	if solver == null:
		return
	var waiting: Vector4 = solver.convey(Vector3.ZERO, Vector3.ZERO, 0.7, 0.76, Pin.MASS_KG, 9.8, DT)
	assert_eq(waiting, Vector4.ZERO)
	var light: Vector4 = solver.convey(Vector3.ZERO, Vector3.FORWARD, waiting.w, 0.76, Pin.MASS_KG, 9.8, DT)
	var heavy: Vector4 = solver.convey(Vector3.ZERO, Vector3.FORWARD, waiting.w, 0.76, 4.0, 9.8, DT)
	assert_gt(light.w, heavy.w)
	assert_gt(heavy.w, 0.0)
	assert_lt(light.w, 0.76)
	assert_almost_eq(-light.z, DT * light.w * 0.5, 0.000001)
	var off: Vector4 = solver.convey(Vector3.ZERO, Vector3.FORWARD, light.w, 0.0, Pin.MASS_KG, 9.8, DT)
	assert_eq(off, Vector4.ZERO)


func _roll(angle: float, friction: float, state := Vector2.ZERO) -> Vector3:
	return solver.breakaway(state, angle, 9.8, Pin.MASS_KG, Pin.MOMENTS.y,
		PinDeck.PIN_RADIUS_M, friction, DT)


func test_centering_wedge_cannot_turn_a_stopped_load_or_exceed_its_braking_torque() -> void:
	if solver == null:
		return
	var target := Basis(Vector3.BACK, PI * 0.5)
	var initial := Basis(Vector3.UP, 0.15) * target
	var profile := PackedVector2Array(Pin.PROFILE)
	var stopped: Transform3D = solver.align(initial, target, Vector3.UP, 0.0, 0.0, Pin.MOMENTS.x, profile, DT)
	assert_true(initial.is_equal_approx(stopped.basis))
	var normal: Transform3D = solver.align(initial, target, Vector3.UP, 0.0, 0.76, Pin.MOMENTS.x, profile, DT)
	var heavy: Transform3D = solver.align(initial, target, Vector3.UP, 0.0, 0.76, 4 * Pin.MOMENTS.x, profile, DT)
	assert_gt(heavy.basis.y.angle_to(target.y), normal.basis.y.angle_to(target.y))
	assert_lt(heavy.basis.y.angle_to(target.y), 0.15)
	assert_almost_eq(normal.origin.y, 1.0 - 0.76 * DT, 0.00001)


func test_tilted_guide_reaches_its_measured_support_height() -> void:
	if solver == null:
		return
	# A near-horizontal captured pin. The supplied level already
	# includes the change in belly height due to the measured tilt.
	var axis := Basis(Vector3.BACK, PI * 0.5 - 0.000431)
	var profile := PackedVector2Array(Pin.PROFILE)
	var level: float = -0.32 + solver.support(profile, axis.y.y)
	var seat := Vector3(-0.22, level, -19.92379)
	var result: Transform3D = solver.align(axis, axis, seat, level, 0.76, Pin.MOMENTS.x, profile, DT)
	assert_almost_eq(result.origin.y, level, 0.000001)


func test_horizontal_tray_retains_load_and_slippery_bead_slides_faster() -> void:
	if solver == null:
		return
	assert_eq(_roll(0.0, 0.0), Vector3.ZERO)
	var slope := deg_to_rad(35.0)
	var roll := _roll(slope, Pin.FRICTION)
	var sliding := _roll(slope, 0.01)
	assert_gt(sliding.y, roll.y)
	assert_gt(roll.y, 0.0)
	assert_eq(roll.z, 0.0)
	for i: int in 18:
		roll = _roll(slope, Pin.FRICTION, Vector2(roll.x, roll.y))
		if roll.z > 0:
			break
	assert_eq(roll.z, 1.0)
	assert_almost_eq(roll.x, 0.018, 0.00001)
	assert_lt(roll.y * roll.y, 2.0 * 9.8 * roll.x * sin(slope))


func test_missed_shovel_waits_for_another_flight_while_neighbours_feed() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	hall.controller.clock_running = true
	var loads: Array[Pin] = []
	for cycle: PinsetterCycle in hall.cycles:
		var deck := cycle.deck
		var lift := deck._lift
		lift.advance = fposmod(APPROACH - lift._shovels[0].rest_s, lift._length)
		lift._pose_chain()
		var pin := deck.pins[0]
		var axis := Basis(Vector3.BACK, PI * 0.5)
		# Start at the crest so the same approaching shovel can be
		# observed on all four lanes before the obstruction matters.
		var crest := deck.intake._pan.global_position + Vector3(0, PinDeck.PIN_RADIUS_M, Pan.START_Z + 0.034)
		pin.release_at(Transform3D(axis, crest - axis * MID), Pin.State.PIT)
		loads.append(pin)
	var blocked := hall.cycles[2].deck
	var stop := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.49, 0.19, 0.008)
	collider.shape = box
	stop.add_child(collider)
	stop.collision_layer = PhysicsLayers.WORLD
	stop.position = loads[2].to_global(MID) + Vector3(0.0, 0.04, -0.081)
	add_child_autofree(stop)
	await wait_physics_frames(4)
	var entry: Dictionary = blocked._on_path.get(loads[2], {})
	assert_false(blocked._on_path.has(loads[2]))
	assert_true(await wait_until(func() -> bool: return blocked._lift.pickup_travel(1) > 0.145, 3.0,
		"the original tray has passed the obstructed pin"))
	assert_false(entry.has("lift_s"), "reservation never counted as support")
	assert_eq(loads[2].state, Pin.State.PIT)
	assert_false(loads[2].freeze)
	hall.controller.clock_running = false
	var waiting := loads[2].global_basis
	await wait_physics_frames(10)
	assert_gt(loads[2].global_basis.z.angle_to(waiting.z), 0.01, "the pin can still turn after a missed flight")
	for index: int in [0, 1, 3]:
		var lane := hall.cycles[index].deck
		assert_eq(lane._on_path[loads[index]].tray, 1)
		assert_gt(loads[index].to_global(MID).y, loads[2].to_global(MID).y + 0.10)
	stop.collision_layer = 0
	hall.controller.clock_running = true
	assert_true(await wait_until(func() -> bool: return blocked._on_path.get(loads[2], {}).has("lift_s"), 5.0))
	entry = blocked._on_path.get(loads[2], {})
	assert_gt(int(entry.get("tray", 0)), 1)
	assert_true(entry.has("lift_s"), "the same body rides a later empty shovel")
	assert_same(blocked.pins[0], loads[2])
	assert_eq(blocked.pins.size(), PinDeck.PIN_COUNT)
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_isolated_skewed_deadwood_rolls_onto_the_band_on_all_lanes() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	var prior: Array[Vector3] = []
	for index: int in 4:
		var deck := hall.cycles[index].deck
		var axis := Basis(Vector3.UP, 0.49) * Basis(Vector3.BACK, PI * 0.5)
		var center := deck._band_slot(0) + Vector3(0.19, 0.10, 0.47)
		prior.append(center)
		var pin := deck.pins[0]
		pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)
		deck.intake.observe()
		assert_false(pin.freeze, "no initial snap to a queue column")
	var peak := 0.0
	for frame: int in 650:
		await get_tree().physics_frame
		for index: int in 4:
			var pin := hall.cycles[index].deck.pins[0]
			var at := pin.to_global(MID)
			peak = maxf(peak, prior[index].distance_to(at))
			prior[index] = at
	assert_lt(peak, 0.025, "position stays continuous through band intake and pickup")
	for index: int in 4:
		var deck := hall.cycles[index].deck
		var pin := deck.pins[0]
		assert_true(deck._on_path.has(pin), "lane %d" % (index + 1))
		assert_gt(pin.to_global(MID).y, deck._band_slot(0).y + 0.1)
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_rear_contact_cannot_hold_back_the_leading_pin() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	var deck := hall.deck
	hall.controller.clock_running = false
	deck.set_physics_process(false)
	var lift := deck._lift
	lift.advance = fposmod(0.075 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	var axis := Basis(Vector3.BACK, PI * 0.5)
	# Start the two bodies in light compression on the actual moving band.
	var point := deck._band_slot(0) + Vector3.BACK * 0.21
	point.x = deck._center_x
	for index: int in 2:
		var pin := deck.pins[index]
		var center := point + Vector3.BACK * index * 0.116
		pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)
	var lead := deck.pins[0]
	var rear := deck.pins[1]
	var contacts: Array[Node] = []
	lead.body_entered.connect(func(other: Node) -> void: contacts.append(other))
	await wait_physics_frames(2)
	assert_has(contacts, rear, "Jolt resolves the initial compression before the pins separate")
	deck.set_physics_process(true)
	await wait_physics_frames(105)
	assert_false(lead.freeze)
	assert_false(rear.freeze)
	assert_lt(lead.to_global(MID).z, point.z - 0.10, "the leading pin moves down the sheet")
	assert_gt(rear.to_global(MID).z, lead.to_global(MID).z)
	# The two surfaces can still touch. The actual bellies must stay apart.
	var belly := Vector3.UP * Pin.PROFILE[5].x
	assert_gt(lead.to_global(belly).distance_to(rear.to_global(belly)), Pin.PROFILE[5].y * 2 - 0.004)
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_curtain_dissipates_a_glancing_hit_only_during_contact_on_every_lane() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	# A glancing, base-first impact recorded during a second-ball sweep.
	var heading := Vector3(0.5105, -0.2501, 0.8227).normalized()
	var axis := Basis(Quaternion(Vector3.UP, heading))
	var incoming := Vector3(-0.89, 0.29, -3.22)
	var spin := Vector3(2.7, 1.2, -6.0)
	var retained: Vector2 = solver.curtain_retention(Pin.MASS_KG, Pin.MOMENTS.x, DT)
	var half: Vector2 = solver.curtain_retention(Pin.MASS_KG, Pin.MOMENTS.x, DT / 2)
	assert_almost_eq(half * half, retained, Vector2.ONE * 0.00001)
	assert_gt(retained.x, 0.0)
	assert_lt(retained.x, 1.0)
	assert_gt(retained.y, 0.0)
	assert_lt(retained.y, 1.0)
	for i: int in 4:
		var deck := hall.cycles[i].deck
		var pin := deck.pins[0]
		var base := Vector3(deck._center_x - 0.1598, deck.deck_y + 0.261, deck.pit_edge_z - 0.3586)
		pin.release_at(Transform3D(axis, base + Vector3.BACK * 0.08))
		pin.linear_velocity = incoming
		pin.angular_velocity = spin
		deck._collect_pit_pins(DT)
		assert_almost_eq(pin.linear_velocity, incoming, Vector3.ONE * 0.00001)
		assert_almost_eq(pin.angular_velocity, spin, Vector3.ONE * 0.00001)
		# The raised end can also skim the hem as the body passes under
		# it. The cloth cannot wrap a pin whose centre is already below.
		pin.global_position = base + Vector3.DOWN * 0.132
		assert_lt(pin.to_global(pin.center_of_mass).y, deck._curtain_hem_y)
		assert_false(pin.contacts_at(pin.global_transform, PhysicsLayers.PIN_CONTACT, 0.002).is_empty())
		deck._collect_pit_pins(DT)
		assert_almost_eq(pin.linear_velocity, incoming, Vector3.ONE * 0.00001)
		assert_almost_eq(pin.angular_velocity, spin, Vector3.ONE * 0.00001)
		pin.global_position = base
		deck._collect_pit_pins(DT)
		assert_almost_eq(pin.linear_velocity, incoming, Vector3.ONE * 0.00001)
		assert_almost_eq(pin.angular_velocity, spin, Vector3.ONE * 0.00001)
		assert_false(pin.freeze)
		assert_eq(pin.global_position, base)
	# Only the contact solver is allowed to change the incoming velocities.
	await wait_physics_frames(3)
	for i: int in 4:
		var pin := hall.cycles[i].deck.pins[0]
		assert_gt(pin.linear_velocity.z, incoming.z + 0.15)
		assert_gt(pin.angular_velocity.distance_to(spin), 0.1)
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func _inlet_response(at: Vector3, axis: Vector3, belt: float, friction: float) -> PackedVector3Array:
	return solver.intake(at, axis, Vector3.ZERO, Vector3.ZERO,
		Vector3(-0.22, 0, -0.6), Vector3(0.22, 0, -0.6), 0.0, 0.0, belt,
		Pin.MASS_KG, Pin.MOMENTS.x, 9.8, friction, false)


func test_intake_needs_moving_loaded_contact_and_uses_bounded_guide_forces() -> void:
	if solver == null:
		return
	var at := Vector3(0.22, 0, -0.3)
	var stopped := _inlet_response(at, Vector3.RIGHT, 0.0, Pin.FRICTION)
	var airborne := _inlet_response(at + Vector3.UP * 0.03, Vector3.RIGHT, 0.76, Pin.FRICTION)
	var slippery := _inlet_response(at, Vector3.RIGHT, 0.76, 0.0)
	for response: PackedVector3Array in [stopped, airborne, slippery]:
		assert_eq(response[2].y, 0.0, "no capture without traction")
		assert_eq(response[0].z, 0.0)
	assert_eq(stopped[0], Vector3.ZERO)
	assert_eq(stopped[1], Vector3.ZERO)
	var bearing := _inlet_response(at, Vector3.RIGHT, 0.76, Pin.FRICTION)
	assert_eq(bearing[2].y, 1.0)
	assert_lt(bearing[0].z, 0.0)
	assert_gte(bearing[0].z, -12.0)
	for side: float in [-1.0, 1.0]:
		var skew := Vector3(0.4 * side, 0, 0.9).normalized()
		var outside := _inlet_response(Vector3(0.55 * side, 0, -0.3), skew, 0.76, Pin.FRICTION)
		assert_eq(outside[2].y, 0.0)
		assert_lt(outside[0].x * side, 0.0)
		assert_lte(absf(outside[0].x), 24.001)
		assert_gt(outside[1].dot(skew.cross(Vector3.RIGHT * side)), 0.0)
		assert_lte(outside[1].length(), 1.851)
		assert_almost_eq(outside[1].dot(skew), 0.0, 0.0001, "guides leave axial spin free")
		# Nose-first under another pin, the leading end bears against
		# the taper as the rear stop compresses. There is no capture yet.
		var nose := Vector3(0.135 * side, -0.125, 0.983).normalized()
		var pressed := _inlet_response(Vector3(0.22 * side, 0, -0.533), nose, 0.76, Pin.FRICTION)
		assert_eq(pressed[2].y, 0.0)
		assert_gt(pressed[1].dot(nose.cross(Vector3.RIGHT * side)), outside[1].length())
		assert_lte(pressed[1].length(), 1.85 + 24.0 * 0.127)
		assert_almost_eq(pressed[1].dot(nose), 0.0, 0.0001)
	var stop := _inlet_response(Vector3(0.22, 0.0, -0.62), Vector3.RIGHT, 0.76, Pin.FRICTION)
	assert_eq(stop[2].y, 0.0)
	assert_gt(stop[0].z, 0.0, "the backstop resists a load past the mouth")


## Start inside the guide and keep the incoming pose through the
## first sweep. A pin on the open sheet would remain a loose body.
func test_two_pins_in_compression_keep_their_momentum_until_actual_pickup() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	var across := Basis(Vector3.BACK, PI * 0.5)
	var deck := hall.deck
	deck.set_physics_process(false)
	var leading := deck.pins[0]
	var following := deck.pins[1]
	# An unseated arrival slips in ahead of the column. The guide
	# envelope is wider than the neck of the actual free body.
	var load := deck._band_slot(0) + Vector3.BACK * 0.16
	load.x = deck._center_x
	following.release_at(Transform3D(across, load - across * MID), Pin.State.PIT)
	assert_false(deck._on_path.has(following))
	leading.release_at(Transform3D(across, load - across * MID + Vector3.FORWARD * 0.107), Pin.State.PIT)
	await wait_physics_frames(1)
	var before := following.global_transform
	var incoming := following.linear_velocity
	deck._advance_path(DT)
	assert_eq(following.linear_velocity, incoming)
	assert_false(following.freeze)
	assert_eq(following.state, Pin.State.PIT)
	assert_eq(following.global_transform, before, "contact releases the pin without a jump")
	deck.set_physics_process(true)
	var trays := {}
	for tick: int in 900:
		await get_tree().physics_frame
		for pin: Pin in [leading, following]:
			if not trays.has(pin) and deck._on_path.has(pin):
				trays[pin] = deck._on_path[pin].tray
		if trays.size() == 2:
			break
	assert_eq(trays.size(), 2)
	assert_ne(trays.get(leading, 0), trays.get(following, 0))
	assert_eq(deck.pins.size(), 22)
	assert_eq(hall.controller.displayed_code(1), "")
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_ball_touching_the_trailing_face_of_a_scoop_allows_only_separation() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	var deck := hall.deck
	hall.controller.clock_running = false
	deck.set_physics_process(false)
	var lift := deck._lift
	lift.advance = fposmod(APPROACH - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var point := deck._band_slot(1)
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(axis, point - axis * MID))
	deck._queue_pin(pin, 1)
	var entry: Dictionary = deck._on_path[pin]
	entry.tray = 1
	entry.band_axis = axis
	var ball := hall.ball
	ball.freeze = true
	ball.collision_layer = PhysicsLayers.BALL
	ball.global_position = point + Vector3(0.109, 0.054, 0.146)
	await wait_physics_frames(2)
	assert_false(pin.contacts_at(pin.global_transform, PhysicsLayers.BALL).is_empty())
	var before := pin.to_global(MID)
	var old := ball.global_position
	deck._lift_pin(pin, entry, DT)
	assert_eq(pin.to_global(MID), before)
	assert_false(pin.freeze)
	await wait_physics_frames(4)
	var after := pin.to_global(MID)
	assert_lt(after.z, before.z)
	assert_gt(after.distance_to(old), before.distance_to(old))
	assert_lt(after.y - before.y, 0.002, "no lift without a supporting shovel")
	assert_eq(ball.global_position, old)
	assert_null(deck.elevator_contact.blocking_body())
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_bunched_intake_advances_before_turning_against_a_follower() -> void:
	if solver == null:
		return
	var previous_mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(20)
	var deck := hall.deck
	deck.set_physics_process(false)
	# A swept pair at the pit lip on machine 01. The belly can move
	# forward, but an immediate yaw correction would strike the follower.
	var leading := deck.pins[7]
	var following := deck.pins[1]
	var at := Vector3(-0.235081, -0.262773, -19.40047)
	var rear := Vector3(-0.193138, -0.242446, -19.28164)
	var axis := Basis(Quaternion(Vector3.UP, Vector3(0.996593, 0.006759, 0.082198).normalized()))
	var other := Basis(Quaternion(Vector3.UP, Vector3(0.995549, 0.050225, 0.079749).normalized()))
	leading.release_at(Transform3D(axis, at - axis * MID), Pin.State.PIT)
	following.release_at(Transform3D(other, rear - other * MID), Pin.State.PIT)
	following.freeze = true
	await get_tree().physics_frame
	assert_false(deck._on_path.has(leading))
	for tick: int in 25:
		var pose := leading.global_transform
		deck.belts.step(DT)
		deck._advance_path(DT)
		assert_eq(leading.global_transform, pose, "no scripted heading correction")
		await get_tree().physics_frame
		assert_false(leading.freeze)
	assert_lt(leading.to_global(MID).z, at.z - 0.01)
	assert_lt(absf(leading.global_basis.y.z), 0.3, "the pin clears the follower without snapping square")
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_the_ramp_preserves_both_headings_and_responds_to_impacts() -> void:
	var mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	hall.controller.clock_running = false
	for cycle: PinsetterCycle in hall.cycles:
		var deck := cycle.deck
		deck.set_physics_process(false)
		var lift := deck._lift
		lift.advance = fposmod(APPROACH - lift._shovels[0].rest_s, lift._length)
		lift._pose_chain()
	await wait_physics_frames(2)
	for cycle: PinsetterCycle in hall.cycles:
		var deck := cycle.deck
		var pin := deck.pins[0]
		var heading := -1.0 if deck._number % 2 else 1.0
		var direction := -1.0 if deck._number < 3 else 1.0
		var basis := Basis(Vector3.BACK, heading * PI * 0.5)
		var center := deck.intake._anchor + Vector3(0, PinDeck.PIN_RADIUS_M + 0.003, Pan.START_Z + 0.02)
		pin.release_at(Transform3D(basis, center - basis * MID), Pin.State.PIT)
		pin.linear_velocity = Vector3(0.0, -0.01, -0.43)
		pin.angular_velocity = basis.y * 3.0 + Vector3.UP * 0.2
		var initial := pin.global_transform
		var velocity := pin.linear_velocity
		var spin := pin.angular_velocity
		deck.intake.observe()
		assert_false(deck._on_path.has(pin), "a tray cannot carry a pin still on the ramp")
		assert_eq(pin.global_transform, initial)
		assert_eq(pin.linear_velocity, velocity)
		assert_eq(pin.angular_velocity, spin)
		assert_false(pin.freeze)
		pin.apply_central_impulse(Vector3.RIGHT * (direction * pin.mass * 0.15))
	await wait_physics_frames(3)
	for cycle: PinsetterCycle in hall.cycles:
		var deck := cycle.deck
		var pin := deck.pins[0]
		var direction := -1.0 if deck._number < 3 else 1.0
		var offset := pin.to_global(MID) - deck.intake._anchor
		assert_gt(direction * offset.x, 0.001, "impulses displace the pin in either direction")
		assert_lt(offset.z, Pan.START_Z + 0.015, "the incoming speed carries the pin forward")
		assert_false(pin.freeze)
	Config.set_game_mode(mode)
	ComponentRegistry.clear()


func test_the_receiving_shovel_has_to_catch_the_rolling_pin() -> void:
	if solver == null:
		return
	var mode := Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	hall.controller.clock_running = false
	var deck := hall.deck
	var lift := deck._lift
	var tray: Node3D = lift._shovels[0].node
	# Hold the chain in the release window but move the actual tray away.
	# Let Jolt update the tray's collider before the pin enters the queue.
	lift.advance = fposmod(APPROACH - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	lift._flights[0].initialize(tray.global_transform.translated(Vector3.FORWARD * 0.25))
	await wait_physics_frames(2)
	var pin := deck.pins[0]
	var axis := Basis(Vector3.UP, 0.08) * Basis(Vector3.BACK, PI * 0.5)
	var ramp := deck.intake._pan
	var initial := ramp.global_transform
	var face := ramp.global_position + Vector3(0, 0, Pan.START_Z)
	var start := deck.intake._anchor + Vector3(0, 0.067, 0.243)
	pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.PIT)
	pin.linear_velocity = Vector3.FORWARD * 0.35
	pin.angular_velocity = axis.y * (0.35 / Pin.PROFILE[5].y)
	var borne := 0.0
	var braked := 0.0
	var spin := pin.angular_velocity.x
	var max_step := 0.0
	var prior := start
	for tick: int in 145:
		await get_tree().physics_frame
		var center := pin.to_global(MID)
		max_step = maxf(max_step, center.distance_to(prior))
		assert_false(pin.freeze)
		assert_false(deck._on_path.has(pin), "an empty space cannot carry a pin")
		# Probe the actual surface while the belly is rolling downhill.
		var belly := pin.to_global(Vector3.UP * Pin.PROFILE[5].x)
		var reach := Pin.PROFILE[5].y + 0.005
		var ray := PhysicsRayQueryParameters3D.create(belly, belly - Pan.NORMAL * reach, PhysicsLayers.PIN_CONTACT)
		var hit := pin.get_world_3d().direct_space_state.intersect_ray(ray)
		if not hit.is_empty() and hit.rid == ramp.support() and hit.normal.z < -0.05:
			assert_true(hit.collider is StaticBody3D)
			# The fingers slope more steeply than the upstream sheet.
			var root := ramp.global_position + Vector3(0, -Pan.DROP, Pan.END_Z)
			var comb: bool = hit.position.z < root.z
			var normal := Vector3(0, Pan.END_Z + 0.039, Pan.DROP - 0.015).normalized() if comb else Pan.NORMAL
			assert_almost_eq(hit.normal, normal, Vector3.ONE * 0.001)
			assert_almost_eq((hit.position - (root if comb else face)).dot(normal), 0.0, 0.0001)
		# The centre ray can pass through a slot while the belly is
		# bearing on an adjacent finger. Count each supported tick once.
		if center.z < prior.z:
			var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
			for i: int in state.get_contact_count():
				var normal := state.get_contact_local_normal(i)
				if ramp.is_surface(state.get_contact_collider(i)) and normal.z < -0.05 and normal.y > 0.8:
					borne += (center - prior).dot(DOWNHILL)
					braked += spin - pin.angular_velocity.x
					break
		spin = pin.angular_velocity.x
		prior = center
	# The band (1.4 m/s) runs under the pin faster than the pin moves and gives it a backspin
	# of about 10 rad/s. On the ramp the belly slides, and its friction takes that spin away.
	assert_gt(borne, Pan.START_Z - Pan.END_Z, "the ramp carries it over its whole length")
	assert_gt(braked, 7.0, "the ramp brakes the backspin and turns the pin downhill")
	assert_lt(prior.y, start.y - Pan.DROP * 0.5)
	assert_lt(prior.z, face.z, "the loose load reaches the comb without a tray")
	lift._pose_chain()
	hall.controller.clock_running = true
	var seated := Vector3.INF
	var supported := false
	for frame: int in 340:
		await get_tree().physics_frame
		assert_false(pin.freeze, "the body stays dynamic from the crest through pickup")
		var center := pin.to_global(MID)
		max_step = maxf(max_step, center.distance_to(prior))
		prior = center
		var entry: Dictionary = deck._on_path.get(pin, {})
		if not entry.has("lift_s"):
			continue
		if not seated.is_finite():
			seated = center
			assert_eq(entry.tray, 1)
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			var contact := state.get_contact_collider_object(i)
			if ComponentRegistry.component_of(contact) == &"elevator.shovel.01":
				supported = true
		if entry.lift_s > 0.12:
			break
	assert_eq(ramp.global_transform, initial)
	assert_same(pin, deck.pins[0])
	assert_true(seated.is_finite())
	assert_true(supported, "direct contact with the receiving shovel")
	assert_gt(pin.to_global(MID).y, seated.y + 0.08, "the actual flight carries it past the bend")
	var belly := pin.to_global(Vector3.UP * Pin.PROFILE[5].x) - tray.global_position
	assert_between(belly.z, -0.01, 0.073, "the belly is between the axle and the front bead")
	assert_almost_eq(belly.y, Pin.PROFILE[5].y + 0.003, 0.007, "the tray supports the belly")
	assert_lt(max_step, 0.025)
	Config.set_game_mode(mode)
	ComponentRegistry.clear()
