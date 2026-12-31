extends GutTest

const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const TRAY := 2
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	TestPhysicsWorld.clear_band(hall)


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func _start_off_center(deck: PinDeck, pin: Pin, side: float) -> void:
	hall.controller.clock_running = false
	var lift := deck._lift
	lift.advance = fposmod(0.015 - lift._shovels[TRAY - 1].rest_s, lift._length)
	lift._pose_chain()
	await wait_physics_frames(3)
	var start := lift.shovel_s(TRAY)
	var axis := Basis(Vector3.BACK, side * PI * 0.5)
	var center := lift.pin_center(start) + Vector3.RIGHT * side * 0.026
	pin.spot = 0
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(axis, center - axis * MID))
	deck._queue_pin(pin)
	var entry: Dictionary = deck._on_path[pin]
	entry.tray = TRAY
	entry.lift_s = start
	entry.band_axis = axis
	hall.controller.clock_running = true


func test_a_rising_pin_slides_inward_against_the_near_shoe(lane: Variant = use_parameters([1, 2])) -> void:
	var deck: PinDeck = hall.cycles[lane - 1].deck
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var side := -1.0 if lane == 1 else 1.0
	var guide := ComponentRegistry.mounted_id(&"elevator.guides", lane)
	var shovel := ComponentRegistry.mounted_id(&"elevator.shovel.%02d" % TRAY, lane)
	var origin := deck.spots[1].origin
	var pin := deck.pins[lane - 1]
	# Mirror the load with its base facing the nearer shoe. From here only
	# the machine and Jolt move it, including the initial settling on the tray.
	await _start_off_center(deck, pin, side)
	var last := pin.to_global(MID) - origin
	var entered := false
	var guided_travel := 0.0
	var max_step := 0.0
	var min_rise := INF
	# The comb starts a full 106 mm below the former shaft.
	for tick: int in 640:
		await get_tree().physics_frame
		var center := pin.to_global(MID) - origin
		if not entered:
			if center.y < -0.111:
				last = center
				continue
			entered = true
			assert_gt(center.x * side, 0.012, "still displaced before reaching the shoe")
		var entry: Dictionary = deck._on_path.get(pin, {})
		if pin.freeze or entry.get("tray") != TRAY or not entry.has("lift_s"):
			fail_test("lost the dynamic load on shovel %d at tick %d" % [TRAY, tick])
			return
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		var touching := false
		var supported := false
		for i: int in state.get_contact_count():
			var body := state.get_contact_collider_object(i) as Node
			if body == null:
				continue
			var id := ComponentRegistry.component_of(body)
			if id == shovel and state.get_contact_local_normal(i).y > 0.5:
				supported = true
			if id == guide and (state.get_contact_collider_position(i).x - origin.x) * side > 0.185:
				touching = true
		if touching and supported:
			guided_travel += side * (last.x - center.x)
		max_step = maxf(max_step, last.distance_to(center))
		min_rise = minf(min_rise, center.y - last.y)
		last = center
		if center.y > 0.248:
			break
	assert_gt(guided_travel, 0.010, "slides inward against the near shoe while supported by the shovel")
	assert_gt(min_rise, 0.0, "keeps rising through the narrowing gap")
	assert_lt(max_step, 0.005, "no jumps on the way through the guides")
	assert_gt(last.y, 0.248, "the entire load clears the upper end of the shoes")
	assert_lt(absf(last.x), 0.003, "stays centered after leaving the guides")


## Compare lined and bare steel in each direction. All four lanes use
## the same plate shape, incoming angle and pin from their original rack.
func test_guide_facing_brakes_downward_slip_and_allows_upward_travel() -> void:
	hall.controller.clock_running = true
	var pins: Array[Pin] = []
	var tangent := Vector3.ZERO
	var plates: Array[RID] = []
	for i: int in 4:
		var deck: PinDeck = hall.cycles[i].deck
		var motor := deck.belts.motor
		var pin := deck.pins[0]
		pins.append(pin)
		plates.append(motor._guide)
		tangent = motor._along
		var normal := tangent.cross(Vector3.RIGHT)
		# The strip ends just above the ball cushion. No pin may get down to the cushion while
		# they are compared, so they start on the upper half of the lining and slide slowly.
		# Found by trial: 0.40 to 0.70 m/s works from here, and 0.55 from the whole upper half.
		var impact := motor._foot + tangent * (motor.FACING_LENGTH_M * 0.75)
		var center := impact + normal * 0.067
		var across := Basis(Vector3.BACK, PI * 0.5)
		pin.spot = 0
		var pose := Transform3D(across, center - across * MID)
		var overlaps := pin.contacts_at(pose, Pin.TRANSIT_MASK)
		assert_true(overlaps.is_empty(), "each pin starts clear of the rail")
		pin.release_at(pose, Pin.State.PIT)
		var slip := -0.55 if i < 2 else 0.55
		pin.apply_central_impulse(pin.mass * (tangent * slip - normal))
		if i % 2 == 1:
			motor._guide = RID() # Bare steel control. Jolt keeps the same collider.
	var hits := {}
	var strangers := {}
	for step: int in 4:
		await get_tree().physics_frame
		for i: int in pins.size():
			var state := PhysicsServer3D.body_get_direct_state(pins[i].get_rid())
			for j: int in state.get_contact_count():
				if state.get_contact_impulse(j).length() <= 0.001:
					continue
				if state.get_contact_collider(j) == plates[i]:
					hits[i] = true
					continue
				# The engine also lists contacts across a gap that is still open.
				var gap := state.get_contact_local_position(j) - state.get_contact_collider_position(j)
				if gap.dot(state.get_contact_local_normal(j)) < 0.001:
					strangers[(state.get_contact_collider_object(j) as Node).name] = i
	assert_eq(hits.size(), 4)
	assert_true(strangers.is_empty(), "only the guide touches the pins: %s" % strangers)
	assert_gt(pins[0].linear_velocity.dot(tangent), pins[1].linear_velocity.dot(tangent) + 0.10)
	assert_lt(pins[0].linear_velocity.dot(tangent), 0.0)
	assert_almost_eq(pins[2].linear_velocity.dot(tangent), pins[3].linear_velocity.dot(tangent), 0.005)
