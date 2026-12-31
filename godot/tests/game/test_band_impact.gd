extends GutTest
## A loaded sheet can drive one pin into another before either reaches a shovel.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
var hall: BowlingLane
var deck: PinDeck
var previous_mode: StringName


func before_each() -> void:
	previous_mode = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(5)
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true
	deck = hall.deck
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(deck._pickup)
	else:
		assert_not_null(deck._pickup)
	var lift := deck._lift
	lift.advance = fposmod(0.075 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()


func after_each() -> void:
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func _load_pin(index: int, column: int, depth: float, speed: float, heading := 1.0, yaw := 0.0, clearance := 0.0) -> Pin:
	var pin := deck.pins[index]
	var across := Basis(Vector3.BACK, heading * PI * 0.5)
	var axis := Basis(Vector3.UP, yaw) * PinDeck.BandRoll.orientation(across, 0.0, PinDeck.BandRoll.REST_TILT)
	var at := deck._band_slot(column) + Vector3.BACK * depth
	at.y = deck._band_support(axis.y, at) + clearance
	pin.spot = 0
	pin.release_at(Transform3D(axis, at - axis * MID), Pin.State.PIT)
	pin.linear_velocity = Vector3.FORWARD * speed
	return pin


func test_queue_pressure_stops_at_a_lateral_gap_beside_the_ball_door() -> void:
	var incoming := _load_pin(0, 0, 0.45, 0.75)
	var ahead := _load_pin(1, 0, 0.32, 0.0)
	var beside := _load_pin(2, 1, 0.32, 0.0)
	var hit := false
	var crossed := false
	for tick: int in 12:
		await get_tree().physics_frame
		var contacts := incoming.get_colliding_bodies()
		hit = hit or contacts.has(ahead)
		crossed = crossed or contacts.has(beside)
	assert_true(hit)
	assert_false(crossed)
	assert_false(incoming.freeze)
	assert_eq(beside.state, Pin.State.PIT)
	assert_lt(ahead.linear_velocity.z, beside.linear_velocity.z - 0.1)


func test_a_belly_impact_accelerates_and_turns_the_leader_before_pickup() -> void:
	var lead := _load_pin(0, 0, 0.32, 0.0)
	var rear := _load_pin(1, 0, 0.45, 0.75)
	var control := _load_pin(2, 1, 0.32, 0.0)
	var peak_gain := 0.0
	var peak_turn := 0.0
	var spin_change := 0.0
	for tick: int in 25:
		await get_tree().physics_frame
		var gain := control.linear_velocity.z - lead.linear_velocity.z
		if tick == 0:
			assert_almost_eq(gain, 0.0, 0.0001, "no impulse across an air gap")
		peak_gain = maxf(peak_gain, gain)
		peak_turn = maxf(peak_turn, absf(lead.global_basis.y.z - control.global_basis.y.z))
		var spin := lead.angular_velocity.dot(lead.global_basis.y)
		spin_change = maxf(spin_change, absf(spin - control.angular_velocity.dot(control.global_basis.y)))
	assert_gt(peak_gain, 0.2, "the leading pin receives the follower's momentum")
	assert_gt(peak_turn, 0.02, "belly contact is off centre and should turn the pin")
	assert_gt(spin_change, 0.1, "friction at the contact changes axial spin")
	assert_lt(lead.to_global(MID).z, control.to_global(MID).z - 0.01)
	assert_lt(lead.to_global(MID).z, rear.to_global(MID).z)


func test_releasing_a_moving_pin_preserves_its_approach_velocity_and_spin() -> void:
	var pin := _load_pin(0, 0, 0.42, 0.53)
	pin.angular_velocity = pin.global_basis.y * -3.25
	pin.ride_shovel()
	deck._queue_pin(pin)
	var before := pin.global_transform
	deck._release_band_pin(pin, deck._on_path[pin])
	assert_false(pin.freeze)
	assert_eq(pin.global_transform, before)
	assert_almost_eq(pin.linear_velocity.z, -0.53, 0.0001)
	assert_almost_eq(pin.angular_velocity.dot(pin.global_basis.y), -3.25, 0.0001)


func test_incoming_turn_survives_landing_on_the_moving_sheet() -> void:
	var pin := _load_pin(0, 0, 0.51, 0.0, -1.0)
	var axis := pin.global_basis
	var at := pin.to_global(MID)
	pin.angular_velocity = Vector3.UP * 2.0 + axis.y * 3.5
	await wait_physics_frames(10)
	assert_lt(pin.global_basis.y.z, -0.03, "existing yaw continues as the pin rolls")
	assert_gt(axis.z.angle_to(pin.global_basis.z), 0.1)
	await wait_physics_frames(80)
	assert_lt(pin.to_global(MID).z, at.z - 0.30)
	assert_false(pin.freeze)


## Isolate a pair in free fall above the sheet so the only horizontal
## impulse is between the two pin profiles.
func test_live_pair_exchanges_momentum_only_after_contact() -> void:
	const PAIR := 1 << 30
	var lead := _load_pin(0, 0, 0.32, 0.12, 1.0, 0.0, 0.15)
	var rear := _load_pin(1, 0, 0.46, 0.70, 1.0, 0.0, 0.15)
	for pin: Pin in [lead, rear]:
		pin.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		pin.collision_layer = PAIR
		pin.collision_mask = PAIR
	rear.angular_velocity = rear.global_basis.y * -4.0
	var initial := lead.linear_velocity + rear.linear_velocity
	var hit := false
	for tick: int in 12:
		await get_tree().physics_frame
		if tick == 0:
			assert_almost_eq(lead.linear_velocity.z, -0.12, 0.00001)
		var velocity := lead.linear_velocity + rear.linear_velocity
		assert_almost_eq(velocity.z, initial.z, 0.00001)
		assert_almost_eq(velocity.x, initial.x, 0.00001)
		hit = hit or lead.get_colliding_bodies().has(rear)
	assert_true(hit)
	# Some energy enters yaw as the two tapered bodies turn apart.
	assert_lt(lead.linear_velocity.z, -0.32)
	assert_gt(rear.linear_velocity.z, -0.50)
	assert_lt(lead.angular_velocity.y * rear.angular_velocity.y, 0.0)
	assert_gt(absf(lead.angular_velocity.dot(lead.global_basis.y)), 0.1)


func test_native_pair_impulses_conserve_momentum_and_require_closing_contact() -> void:
	if deck._pickup == null:
		return
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var front := Transform3D(axis, -(axis * MID))
	var incoming := Vector3(0.70, -4.0, 0.0)
	var ahead := Vector3(0.12, 0.0, 0.0)
	var body := Vector4(Pin.MASS_KG, Pin.MOMENTS.y, Pin.MOMENTS.x, Pin.COG_HEIGHT_M)
	var material := Vector2(Pin.FRICTION, Pin.BOUNCE)
	var profile := PackedVector2Array(Pin.PROFILE)
	var clear := front.translated(Vector3.BACK * 0.13)
	var contact := front.translated(Vector3.BACK * 0.121)
	var air: PackedVector3Array = deck._pickup.band_impact(clear, front, incoming, ahead, profile, body, material, false)
	assert_true(air.is_empty())
	var hit: PackedVector3Array = deck._pickup.band_impact(contact, front, incoming, ahead, profile, body, material, false)
	assert_eq(hit.size(), 3)
	if hit.size() != 3:
		return
	assert_almost_eq(hit[0].x + hit[1].x, incoming.x + ahead.x, 0.00001)
	assert_lt(hit[0].x, hit[1].x)
	assert_lt(hit[0].z * hit[1].z, 0.0, "opposite yaw impulses at the bellies")
	assert_gt(absf(hit[1].y), 0.1, "axial friction reaches the other pin")
	var separating: PackedVector3Array = deck._pickup.band_impact(contact, front, ahead, incoming, profile, body, material, false)
	assert_eq(separating[0], ahead)
	assert_eq(separating[1], incoming)


func test_scoop_can_separate_opposite_facing_pins_under_compression() -> void:
	var lead := _load_pin(0, 1, 0.0, 0.0, 1.0, 0.00052)
	var rear := _load_pin(1, 1, 0.10072, 0.0, -1.0, -0.10477)
	var start := lead.to_global(MID)
	var touched := false
	var lifted := false
	for tick: int in 1200:
		await get_tree().physics_frame
		touched = touched or lead.get_colliding_bodies().has(rear)
		# A passing shovel may part the pair and lose its load immediately.
		# Measure actual support on the moving steel, even for a short lift.
		if not lifted:
			for pin: Pin in [lead, rear]:
				if deck.intake._support(pin) > 0 and pin.to_global(MID).y > start.y + 0.01:
					lifted = true
		if lifted and not lead.get_colliding_bodies().has(rear):
			break
	assert_true(touched)
	assert_true(lifted)
	assert_gt(start.z - lead.to_global(MID).z, PinDeck.PIN_RADIUS_M)
	assert_false(lead.freeze)
	assert_false(rear.freeze)
	assert_false(lead.get_colliding_bodies().has(rear))


func _approaching_pair() -> Array[Pin]:
	var lead := _load_pin(0, 1, 0.109, 0.0, -1.0, -0.062)
	var rear := _load_pin(1, 1, 0.220, 0.0, -1.0, 0.082)
	lead.angular_velocity = Vector3.UP * 3.0
	return [lead, rear]


func test_a_pair_can_settle_and_leave_on_separate_shovels() -> void:
	var pins := _approaching_pair()
	var rides: Dictionary[Pin, int] = {}
	var before: Dictionary[Pin, Vector3] = {}
	var jump := 0.0
	for pin: Pin in pins:
		before[pin] = pin.to_global(MID)
	for tick: int in 1500:
		await get_tree().physics_frame
		for pin: Pin in pins:
			var at := pin.to_global(MID)
			jump = maxf(jump, at.distance_to(before[pin]))
			before[pin] = at
			if at.y > deck._band_y + 0.18 and not rides.has(pin):
				var tray := deck.intake._support(pin)
				if tray > 0:
					rides[pin] = tray
		if rides.size() == 2:
			break
	assert_eq(rides.size(), 2, "both pins have to ride on actual steel")
	assert_ne(rides.get(pins[0], 0), rides.get(pins[1], 0))
	assert_lt(jump, 0.025)
	for pin: Pin in pins:
		assert_false(pin.freeze)


func test_an_unbalanced_load_can_fall_back_into_the_pit() -> void:
	# The rollers and shoes square a pin before a shovel takes it, so an off-centre pickup is rare
	# now. Here the load loses its balance by hand: while the pin rides, it gets a push toward the
	# pit. Found by trial: 0.6 to 1.2 m/s tips it over the lip of the shovel, 0.3 m/s does not.
	# The lead pin lies ready at the comb and the next shovel gets there before the pile does.
	var lift := deck._lift
	lift.advance = fposmod(0.17 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	var lead := _load_pin(0, 1, -0.07, 0.0, -1.0, -0.062)
	var rear := _load_pin(1, 1, 0.220, 0.0, -1.0, 0.082)
	# A real pile backs up both columns. All seven pins are loose from the start.
	for i: int in 3:
		_load_pin(2 + i, 0, 0.10 + 0.15 * i, 0.0)
	for i: int in 2:
		_load_pin(5 + i, 1, 0.37 + 0.15 * i, 0.0)
	var initial := lead.to_global(MID)
	var lifted := false
	var pushed := false
	var fell := false
	var falling_speed := 0.0
	var peak := initial.y
	var previous := initial
	var jump := 0.0
	for tick: int in 800:
		await get_tree().physics_frame
		var at := lead.to_global(MID)
		jump = maxf(jump, previous.distance_to(at))
		previous = at
		if lifted:
			falling_speed = maxf(falling_speed, -lead.linear_velocity.y)
		if deck._on_path.has(lead):
			lifted = true
			peak = maxf(peak, at.y)
			if not pushed and at.y > initial.y + PinDeck.PIN_RADIUS_M + 0.02:
				pushed = true
				lead.apply_central_impulse(Vector3.BACK * lead.mass * 0.8)
		elif lifted and lead.is_free() and at.y < peak - PinDeck.PIN_RADIUS_M:
			fell = true
			break
	assert_true(lifted)
	assert_lt(jump, 0.025, "no abrupt relocation to or from the lip")
	assert_gt(peak - initial.y, PinDeck.PIN_RADIUS_M)
	assert_true(fell, "a load pushed off balance falls back under gravity")
	assert_gt(falling_speed, 0.4)
	assert_false(deck._on_path.has(lead))
	assert_false(lead.freeze)
	assert_false(rear.freeze)
	assert_lt(absf(lead.to_global(MID).x - deck._center_x), absf(initial.x - deck._center_x))
	assert_lt(lead.to_global(MID).z, deck._band_slot(1).z - PinDeck.PIN_RADIUS_M)
