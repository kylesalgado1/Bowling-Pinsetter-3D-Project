extends GutTest
## The feed runs use the original 22-pin inventory and real passing shovels.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
var previous: StringName


func before_each() -> void:
	# These scatters are tuned to a rack that is in the holders before the delivery.
	PinDeck.loads_early = true
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()


func after_each() -> void:
	PinDeck.loads_early = false
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func _note_lifts(deck: PinDeck, rack: Array[Pin], lifted: Dictionary) -> void:
	for pin: Pin in rack:
		var entry: Dictionary = deck._on_path.get(pin, {})
		if entry.has("lift_s") and entry.tray > 0:
			lifted[pin] = true


func _prepare_lane() -> BowlingLane:
	# Start on a solver boundary, with no contact history from other lanes.
	await get_tree().physics_frame
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	return hall


func _deliver(hall: BowlingLane, stance: float, power: float) -> void:
	hall.controller.clock_running = true
	hall.bowler.set_stance(stance, 4.4)
	hall.bowler.set_aim(0.0)
	hall.bowler.set_spin(0.0)
	assert_true(hall.bowler.select_weight(16))
	assert_true(hall.bowler.throw_ball(power))


func test_a_live_delivery_lifts_the_entire_rack() -> void:
	var hall := await _prepare_lane()
	var deck := hall.deck
	if not deck.transfers.enabled():
		return
	var rack := deck.pins.slice(0, 10)
	var lifted := {}
	# This is the clear-return strike from test_pin_slip. A dead-centre
	# shot can leave corner pins standing and send pins into the return.
	_deliver(hall, 0.045, 0.868)
	for tick: int in 6500:
		await get_tree().physics_frame
		_note_lifts(deck, rack, lifted)
		if lifted.size() == rack.size():
			break
	assert_eq(lifted.size(), 10)
	assert_eq(hall.controller.deliveries, [{"before": LaneController.FULL_RACK, "after": 0, "foul": false}])
	assert_true(hall.ball_return.on_rack)


func test_pins_in_the_accelerator_cannot_count_as_lifts() -> void:
	var hall := await _prepare_lane()
	var deck := hall.deck
	if not deck.transfers.enabled():
		return
	var original := deck.pins.duplicate()
	var rack := deck.pins.slice(0, 10)
	var lifted := {}
	# The coil of the door lock is open, and this is the throw from test_pin_slip that sends a
	# pin through the ball door. A sound lock keeps falling pins out of the return (OSM 1-9).
	assert_eq(hall.controller.machine(1).service.apply(LaneSimulation.ServiceCircuit.DOOR, "open_coil"), "")
	_deliver(hall, 0.300, 0.805)
	for tick: int in 6500:
		await get_tree().physics_frame
		_note_lifts(deck, rack, lifted)
	var service := hall.controller.accelerator
	var trapped: Array[Pin] = []
	for pin: Pin in rack:
		if service.in_pin_channel(pin.to_global(MID)):
			trapped.append(pin)
			assert_false(lifted.has(pin))
	assert_eq(hall.controller.displayed_code(), "BA")
	assert_gt(trapped.size(), 0)
	assert_true(trapped.has(service._wedged as Pin))
	assert_true(hall.controller.pair.link.blocked())
	assert_eq(deck.pins, original)


func _contact_impulse(pin: Pin, other: Pin) -> float:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	var total := 0.0
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == other:
			total += state.get_contact_impulse(i).length()
	return total


## Hold up the first right-hand load just beyond the blade. Send the
## opposite heading from the next tray, then a third load to the right.
func test_mixed_headings_meet_on_a_blocked_upper_run() -> void:
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(4)
	var deck := hall.deck
	var lift := deck._lift
	var original := deck.pins.duplicate()
	hall.controller.clock_running = true
	lift.advance = fposmod(deck._tip_at - 0.119 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	await wait_physics_frames(2)
	var stop := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.15, 0.10, 0.012)
	shape.shape = box
	stop.add_child(shape)
	stop.collision_layer = PhysicsLayers.LOOSE
	stop.collision_mask = 0
	hall.add_child(stop)
	stop.global_position = deck._path_points[deck._shark_index] + Vector3(Layout.LANES[2], 0, 0.42)
	var rack := deck.pins.slice(0, 3)
	for i: int in rack.size():
		var pin: Pin = rack[i]
		var across := Basis(Vector3.BACK, PI * (-0.5 if i == 1 else 0.5))
		for tray: int in range(1, lift._shovels.size() + 1):
			var distance := lift.shovel_s(tray)
			if absf(lift.shovel_s(1) - distance - i * lift._pitch) > 0.001:
				continue
			pin.spot = 0
			pin.release_at(Transform3D(across, lift.pin_center(distance) - across * MID), Pin.State.PATH)
			pin.ride_shovel()
			deck._queue_pin(pin)
			deck._on_path[pin].tray = tray
			deck._on_path[pin].lift_s = distance
			break
	var stopped := false
	var touched := false
	var impulse := 0.0
	var departed := false
	for tick: int in 1200:
		await get_tree().physics_frame
		if rack[0].get_colliding_bodies().has(stop):
			stopped = true
		if stopped and not touched:
			# A pin on the distributor can fill its 16 reported contacts
			# against the stop, cords and blade. The other body can still
			# report the reaction. Count the pair only once per step.
			impulse += maxf(_contact_impulse(rack[0], rack[2]), _contact_impulse(rack[2], rack[0]))
			if impulse > 0.08:
				touched = true
				stop.collision_layer = 0
		if touched and rack[0].to_global(MID).z > stop.global_position.z:
			departed = true
			break
	assert_true(stopped)
	assert_true(touched, "the right-hand loads press against each other")
	assert_true(departed, "the leader can move on when the stop is removed")
	assert_eq(hall.view.shark.pins_passed, 3)
	assert_eq(deck.pins, original)
	for pin: Pin in rack:
		assert_false(pin.freeze)


func test_moving_pins_and_unpowered_belts_cannot_build_pressure() -> void:
	var body := GsPhysics.create(&"GsUpperBelt")
	if body == null:
		return
	var drive := Vector4(1.0 / 120.0, PinDeck.PATH_SPEED, Pin.FRICTION, 9.8)
	var expected := Vector2.ZERO
	for tick: int in 90:
		var rear := Vector3.BACK * (0.001 * tick)
		expected += Vector2(body.pressure(rear, rear + Vector3.BACK * Pin.HEIGHT_M, Vector3.LEFT,
			drive, PinDeck.WEDGE_SETTLE_S, false))
	assert_eq(expected, Vector2.ZERO)
	drive.y = 0.0
	for tick: int in 90:
		expected += Vector2(body.pressure(Vector3.ZERO, Vector3.BACK * Pin.HEIGHT_M, Vector3.LEFT,
			drive, PinDeck.WEDGE_SETTLE_S, true))
	assert_eq(expected, Vector2.ZERO)


func test_cord_tracking_relaxes_per_run_and_resets_with_the_machine() -> void:
	var belt := GsPhysics.create(&"GsBelt")
	if belt == null:
		return
	var tip := Vector3(0.3, 0, -18)
	belt.configure(0.0, -19.2, -20.1, -17.5, -18.0, -19.5, -19.8, tip, tip + Vector3.RIGHT * 0.25)
	assert_eq(belt.fork_load(1.3, true), 0.0)
	assert_eq(belt.fork_load(1.3, false), 0.0)
	assert_gt(belt.fork_load(1.3, true), 0.9)
	assert_eq(belt.fork_load(1.3, true), 0.0, "the previous load let the cord slip back into its groove")
	assert_eq(belt.fork_load(-1.3, true), 0.0)
	assert_eq(belt.fork_load(1.3, true), 0.0)
	# Give the two runs equal starting deflection before comparing
	# three seconds of unladen travel on one to eighteen on the other.
	belt.reset()
	assert_eq(belt.fork_load(1.3, true), 0.0)
	assert_eq(belt.fork_load(1.3, false), 0.0)
	for i: int in 180:
		belt.step(1.0 / 60.0, 0.0, 1.4, 2, 0.0, 9.8)
	var medium: float = belt.fork_load(1.3, true)
	assert_gt(medium, 0.9)
	for i: int in 900:
		belt.step(1.0 / 60.0, 0.0, 1.4, 2, 0.0, 9.8)
	assert_lt(belt.fork_load(1.3, false), medium)
	belt.reset()
	assert_eq(belt.fork_load(1.3, true), 0.0)
