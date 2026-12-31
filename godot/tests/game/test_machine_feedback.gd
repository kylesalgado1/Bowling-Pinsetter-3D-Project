extends GutTest
## The scene supplies the physical cause. No incident selection or requested
## code enters these tests.

const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
## The widest ring of the profile. Pins that turn on the band keep their distance here.
const BELLY := Vector3.UP * 0.1143
const Belts := preload("res://scripts/bowling/pin_belts.gd")
const Pan := preload("res://scripts/bowling/elevator_pan.gd")
## These sweep a whole rack. What the pins do next must not hang on the test before.
const OWN_SPACE: Array[String] = [
	"test_independent_set_cycles_use_real_decks_and_pause_at_stop",
	"test_a_swept_rack_queues_without_crossing_other_pins_on_the_band",
	"test_each_rising_pin_follows_one_real_shovel_and_stops_with_its_drive",
	"test_a_pin_landing_on_the_band_travels_to_the_queue_before_rolling_in_place",
]
var hall: BowlingCenter
var lane: LaneController
var machine: BowlingLane


func before_each() -> void:
	# This scatter is tuned to a rack that loads as soon as the table is home.
	PinDeck.loads_early = gut.get_current_test_object().name == "test_a_swept_rack_queues_without_crossing_other_pins_on_the_band"
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	if gut.get_current_test_object().name in OWN_SPACE:
		# A tuned scatter needs a physics space of its own (physics_world.gd).
		TestPhysicsWorld.mount(self, hall)
	else:
		add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 1045), "")
	TestPhysicsWorld.load_tables(hall.lane)
	machine = hall.lane
	lane = machine.controller
	lane.clock_running = false


func after_each() -> void:
	PinDeck.loads_early = false
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _service(target: StringName) -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	assert_false(lane.interact(target, &"clear_obstruction").allowed)
	hall.controls.set_stop_run(false)
	assert_true(lane.nexgen_powered())
	assert_false(lane.machine(1).safety.main_power_locked_out)
	assert_true(lane.interact(target, &"inspect").allowed)
	var result := lane.interact(target, &"clear_obstruction")
	assert_true(result.validated, result.reason)
	hall.controls.set_stop_run(true)
	assert_false(machine.view.elevator.is_turning())
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(2), &"running", "service left the partner running")
	assert_eq(lane.machine_state(), &"running")


## load_tables leaves the pit band at rest. Let it run up before a pin meets it.
func _start_band() -> void:
	assert_true(await wait_until(func() -> bool:
		return machine.deck.belts.band_speed(0.0) >= 0.95 * BallReturn.BAND_M_S, 1.0, "the pit band is at speed"))


## Waits like wait_physics_frames while the running band takes a free pin along from rest. Returns
## the least and the most that friction can have moved it, in metres (NATIVE_INTAKE.md, "Rolling
## on the sheet"). At least like a cylinder with the pin's own mass and inertia: the band slips
## under it until its surface keeps up, then it rolls. At most like a pin that never starts to
## roll: friction brings it up to the speed of the band. The load for that is the one that the
## engine reports, tick by tick. While a pin settles it is more than the weight.
func _ride(pin: Pin, ticks: int) -> Vector2:
	var step := 1.0 / Engine.physics_ticks_per_second
	var push := Belts.BAND_FRICTION * machine.deck._gravity
	var inertia := Pin.MOMENTS.y / (Pin.MASS_KG * PinDeck.PIN_RADIUS_M * PinDeck.PIN_RADIUS_M)
	var rolling := BallReturn.BAND_M_S * inertia / (1.0 + inertia)
	var speed := 0.0
	var most := 0.0
	for tick: int in ticks + 1:
		speed = minf(BallReturn.BAND_M_S, speed + Belts.BAND_FRICTION * _load_on_band(pin) / Pin.MASS_KG)
		await get_tree().physics_frame
		most += speed * step
	return Vector2(rolling * (ticks * step - 0.5 * rolling / push), most)


## Impulse of the last step on the pit band, N s.
func _load_on_band(pin: Pin) -> float:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	var load := 0.0
	for i: int in state.get_contact_count():
		if state.get_contact_collider(i) == (pin.get_parent() as PinDeck).belts.motor._sheet:
			load += absf(state.get_contact_impulse(i).dot(state.get_contact_local_normal(i)))
	return load


func test_displaced_real_headpin_blocks_the_first_detection_stroke() -> void:
	var pin := machine.deck.pins[0]
	pin.global_position.x += 0.16
	machine.cycle.run_cycle(1023, true, true)
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", 4.0, "blocked table returns to A"))
	assert_eq(lane.displayed_code(), "P0")
	assert_true(machine.cycle.guard_down)
	assert_same(machine.deck.out_of_range, pin)
	assert_null(machine.view.stuck_object(NexgenCycle.SURFACE), "no second synthetic pin")
	assert_eq(machine.deck.standing_mask(), 1023)
	assert_false(machine.deck.has_gripped())
	_service(NexgenCycle.SURFACE)
	assert_true(await wait_until(machine.cycle.is_ready, 4.0, "guard raised on restart"))
	assert_almost_eq(pin.global_position.x, 0.0, 0.004)
	assert_eq(machine.deck.standing_mask(), 1023)
	assert_eq(lane.deliveries.size(), 0)


func test_jammed_station_prevents_reload_until_repaired() -> void:
	assert_not_null(machine.deck.holder_pin(4))
	var target := NexgenCycle.station(4)
	EventBus.motion_blocked.emit(target, &"lane.playing_surface")
	await wait_physics_frames(3)
	assert_not_null(machine.view.stuck_object(target))
	assert_null(machine.deck.holder_pin(4))
	assert_eq(machine.deck.loaded_count(), 9)
	# The two spares lie in slots 01 and 02. Fill the two before them as well, so that the belts of
	# this side carry the next pin past station 4.
	var deck := machine.deck
	for i: int in 2:
		deck.take_carried_pin(deck.pins[i])
		deck._park_in_distributor(deck.pins[i], [8, 5][i])
	var passing := deck.pins[2]
	deck.take_carried_pin(passing)
	TestPhysicsWorld.ride(deck, passing, -1)
	assert_true(await wait_until(func() -> bool: return passing.spot > 0, 6.0, "the next pin of this side finds a slot"))
	assert_eq(passing.spot, 7, "it rides past the jammed station")
	assert_null(deck.holder_pin(4), "which lets no pin through")
	for i: int in 8:
		lane.pair.advance_time_ms(4999)
		for number: int in [1, 2]:
			lane.machine_input(number, &"elevator_pulsed")
	assert_eq(lane.displayed_code(), "")
	lane.pair.advance_time_ms(8)
	assert_eq(lane.displayed_code(), "04")
	_service(target)
	assert_null(deck.holder_pin(4))
	await wait_physics_frames(60)
	var spare := deck.pins[3]
	deck.take_carried_pin(spare)
	TestPhysicsWorld.ride(deck, spare, -1)
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(4) != null, 6.0, "released station refills holder 4"))
	assert_same(deck.holder_pin(4), spare, "with the next pin that came along")
	assert_null(machine.view.stuck_object(target))
	assert_not_null(machine.deck.holder_pin(4))
	assert_eq(machine.deck.loaded_count(), 10)
	assert_eq(lane.sensor_reading(NexgenCycle.holder(4)), "closed")


func test_failed_guard_needs_the_command_before_it_can_report() -> void:
	EventBus.motion_blocked.emit(NexgenCycle.SWEEP, NexgenCycle.SURFACE)
	assert_not_null(machine.view.stuck_object(NexgenCycle.SWEEP))
	assert_eq(lane.displayed_code(), "")
	EventBus.ball_detected.emit()
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "75", 2.0))
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
	_service(NexgenCycle.SWEEP)
	assert_null(machine.view.stuck_object(NexgenCycle.SWEEP))


func test_both_sides_share_one_interlocked_belt_and_return_to_their_own_rack() -> void:
	var feed := machine.ball_return
	for channel: PairReturn in feed.channels:
		for side: int in 2:
			var initial := channel.doors[side].global_basis
			channel.detect(side)
			channel.advance(PairReturn.LOCK_SECONDS - 0.1, true)
			assert_false(channel.admit(side))
			assert_eq(channel.active_side, -1)
			channel.advance(0.11, true)
			assert_false(channel.admit(side))
			channel.advance(PairReturn.OPEN_SECONDS, true)
			assert_true(channel.admit(side))
			assert_false(channel.admit(1 - side))
			assert_false(channel.doors[side].global_basis.is_equal_approx(initial))
			channel.release()
			channel.advance(PairReturn.OPEN_SECONDS, true)
			assert_eq(channel.active_side, -1)
			assert_true(channel.doors[side].global_basis.is_equal_approx(initial))
			feed.take()
			var index := channel.first - 1 + side
			var pit := Vector3(MachinePairAssembly.center(index), -0.19, channel.head_z - 1.3)
			# Carrying a frozen ball over the pit must not start the return.
			machine.ball.global_position = pit
			feed._physics_process(1.0)
			assert_false(feed.is_travelling())
			machine.ball.launch(pit, Vector3.ZERO, Vector3.ZERO)
			assert_true(feed.is_in_pit(machine.ball.global_position))
			# Jolt must integrate the ball between gate and drum samples.
			# Calling the machine callback by itself leaves it motionless.
			for step: int in 2400:
				await get_tree().physics_frame
				if feed.is_travelling() and machine.ball.freeze:
					fail_test("a return froze its rolling body")
					break
				if feed.on_rack:
					break
			assert_true(feed.on_rack, str(machine.ball.global_position))
			assert_almost_eq(machine.ball.global_position.x, feed.rack_point.x + channel.axis_x - feed.channels[0].axis_x, 0.001)


func test_independent_set_cycles_use_real_decks_and_pause_at_stop() -> void:
	var old_racks: Array[Pin] = []
	for number: int in range(1, 5):
		var id := OperatorControls.SET_PINS if number == 1 else ComponentRegistry.instance_id(OperatorControls.SET_PINS, number)
		var rig := machine.views[number - 1]
		old_racks.append(rig.deck.holder_pin(1))
		assert_eq(rig.deck.standing_mask(), 1023)
		assert_eq(hall.controls.operate(id), "")
		assert_false(hall.controls.operate(id).is_empty())
		assert_true(machine.cycles[number - 1].running)
	await wait_physics_frames(110)
	var right := machine.views[1]
	assert_true(right.driver.is_active(NexgenCycle.SWEEP, &"sweep_once"))
	assert_eq(hall.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await wait_physics_frames(3)
	var held := right.driver.motion_time(NexgenCycle.SWEEP, &"sweep_once")
	assert_gt(held, 0.0)
	await wait_physics_frames(35)
	assert_eq(right.driver.motion_time(NexgenCycle.SWEEP, &"sweep_once"), held)
	assert_gt(machine.views[0].driver.motion_time(NexgenCycle.SWEEP, &"sweep_once"), held)
	assert_eq(hall.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_true(right.driver.paused)
	assert_eq(hall.controls.operate(OperatorControls.PARTNER_RESET), "")
	for cycle: PinsetterCycle in machine.cycles:
		assert_true(await wait_until(cycle.is_ready, 10.0))
	await wait_physics_frames(30)
	for index: int in 4:
		var rig := machine.views[index]
		assert_eq(rig.deck.standing_mask(), 1023, "fresh rack on %d" % (index + 1))
		assert_eq(old_racks[index].state, Pin.State.DECK)
		assert_almost_eq(old_racks[index].global_position.x, MachinePairAssembly.center(index), 0.003)
		assert_eq(rig.deck.pins.size(), 22)
		assert_eq(lane.machine(index + 1).draw_log.size(), 0)
	assert_eq(lane.deliveries.size(), 0)


func _park_between_flights(deck: PinDeck) -> void:
	var lift := deck._lift
	lift.advance = fposmod(0.075 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()


## Signed tangential speed at the belly. Both end-first orientations
## roll toward the elevator with positive rotation about world X.
func _rolling_speed(pins: Array[Pin], ticks: int) -> PackedFloat32Array:
	var speed := PackedFloat32Array()
	speed.resize(pins.size())
	for tick: int in ticks:
		await get_tree().physics_frame
		for i: int in pins.size():
			speed[i] += pins[i].angular_velocity.x * PinDeck.PIN_RADIUS_M / ticks
	return speed


func test_waiting_pins_roll_on_both_sides_of_every_band() -> void:
	# Start pose found by trial: clear of the plates, which then stop the pin at its own side.
	# From its plate a pin rolls to the middle in a curve, in 0.6 s or more. The stop and the
	# restart of lane 1 fall into that time.
	const LANDING := Vector2(0.50, -1.55)
	const RAMP_Z := -1.71
	var queued: Array[Pin] = []
	for cycle: PinsetterCycle in machine.cycles:
		var deck := cycle.deck
		assert_true(deck._drive_runs(PinDeck.ELEVATOR))
		_park_between_flights(deck)
		for side: int in [-1, 1]:
			var pin := deck.pins[0 if side < 0 else 1]
			if deck._pickup != null:
				var axis := Basis(Vector3.UP, -side * 0.12) * Basis(Vector3.BACK, side * PI * 0.5)
				var start := deck.spots[1].origin + Vector3(side * LANDING.x, 0.0, LANDING.y)
				start.y = deck._band_support(axis.y, start)
				pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.PIT)
			else:
				var column := 0 if side < 0 else 1
				var axis := Basis(Vector3.BACK, -side * PI * 0.5)
				pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
				pin.place(Transform3D(axis, deck._band_slot(column) - axis * MID))
				deck._queue_pin(pin, column)
				deck._on_path[pin].band_axis = axis
			queued.append(pin)
	if machine.deck._pickup == null:
		await _check_guided_roll(queued)
		return
	# One motor drives the lift and the band (DRIVE_CONDITIONS.md). A parked chain cannot wind up
	# the intake clutch, which draws a pin off the side plates (RIGID_MACHINE.md).
	lane.clock_running = true
	# After contact one pin can already be on the ramp while the other
	# is still rolling at the side. Observe the actual contact window.
	var touched := {}
	for tick: int in 70:
		await get_tree().physics_frame
		for pin: Pin in queued:
			var deck := pin.get_parent() as PinDeck
			var at := pin.to_global(MID) - deck.spots[1].origin
			if absf(at.x) > PinDeck.DEFLECTOR_INNER.x and deck._touches_deflector(pin):
				touched[pin] = signf(at.x)
	var running := await _rolling_speed(queued, 12)
	var full := machine.deck.belts.band_speed(0.0)
	for i: int in queued.size():
		var pin := queued[i]
		var deck := pin.get_parent() as PinDeck
		var label := "Lane %d %s" % [deck._number, pin.name]
		assert_eq(touched.get(pin, 0.0), -1.0 if i % 2 == 0 else 1.0, label + " touched its own red plate")
		assert_eq(pin.state, Pin.State.PIT)
		assert_false(pin.freeze, label + " is loose until the next shovel")
		assert_gt(running[i], BallReturn.BAND_M_S * 0.5, label + " rolls toward the lift")
	hall.controls.set_stop_run(false)
	var coast := await _rolling_speed(queued, 6)
	await wait_physics_frames(20)
	var slower := await _rolling_speed(queued, 12)
	for side: int in 2:
		assert_gt(coast[side], 0.05, "the pin keeps its momentum at STOP")
		assert_lt(absf(slower[side]), running[side] * 0.5, "friction slows the loose pin")
		assert_gt(slower[side + 2], BallReturn.BAND_M_S * 0.5, "the other lane still rolls")
	hall.controls.set_stop_run(true)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	# The band runs up with the shaft of its motor (NATIVE_CIRCULATION.md, "How it runs").
	assert_true(await wait_until(func() -> bool: return machine.deck.belts.band_speed(0.0) >= 0.95 * full,
		1.0, "the band is back at its speed before STOP"))
	var resumed := await _rolling_speed(queued, 24)
	for side: int in 2:
		assert_gt(resumed[side], BallReturn.BAND_M_S * 0.5, "the same pin rolls again after restart")
	for pin: Pin in queued:
		var deck := pin.get_parent() as PinDeck
		assert_true(await wait_until(func() -> bool:
			return pin.to_global(MID).z < deck.spots[1].origin.z + RAMP_Z, 1.0),
			"Lane %d %s rolled forward under its own weight" % [deck._number, pin.name])


func _check_guided_roll(queued: Array[Pin]) -> void:
	await wait_physics_frames(105)
	var before: Array[Transform3D] = []
	for pin: Pin in queued:
		before.append(pin.global_transform)
	await wait_physics_frames(12)
	for i: int in queued.size():
		var pin := queued[i]
		var roll := (pin.global_basis * before[i].basis.inverse()).get_rotation_quaternion()
		assert_gt(roll.get_axis().x, 0.95, "lane %d rolls toward the lift" % (1 + i / 2))
		assert_almost_eq(roll.get_angle() * PinDeck.PIN_RADIUS_M, BallReturn.BAND_M_S * 0.1, 0.012)
		assert_lt(pin.to_global(MID).distance_to(before[i] * MID), 0.005, "waits against the guide")
		assert_true(pin.contacts_at(pin.global_transform, PinDeck.BAND_MASK).is_empty())
	hall.controls.set_stop_run(false)
	await wait_physics_frames(3)
	var stopped := queued[0].global_transform
	var running := queued[2].global_transform
	await wait_physics_frames(12)
	assert_true(stopped.is_equal_approx(queued[0].global_transform))
	assert_false(running.is_equal_approx(queued[2].global_transform), "other lane still rolls")
	hall.controls.set_stop_run(true)
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	await wait_physics_frames(18)
	assert_false(stopped.is_equal_approx(queued[0].global_transform), "the same pin rolls again after restart")


func test_a_pin_landing_on_the_band_travels_to_the_queue_before_rolling_in_place() -> void:
	var deck := machine.deck
	_park_between_flights(deck)
	await _start_band()
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, -PI / 2.0)
	var front := deck._band_slot(0)
	# Found by trial, as in test_feed_roll: the rocking head is down at the first check.
	var landing := front + Vector3.BACK * 0.51
	pin.release_at(Transform3D(axis, landing - axis * MID), Pin.State.PIT)
	pin.state = Pin.State.PIT
	assert_eq(pin.state, Pin.State.PIT if deck._pickup != null else Pin.State.PATH)
	assert_almost_eq(pin.to_global(MID), landing, Vector3.ONE * 0.001)
	# The head drops onto the belt and rocks up again, so keep its lowest point.
	var lowest: Array[float] = [0.0]
	var watch := func() -> void: lowest[0] = minf(lowest[0], pin.global_basis.y.y)
	get_tree().physics_frame.connect(watch)
	var travel := await _ride(pin, 30)
	get_tree().physics_frame.disconnect(watch)
	assert_gt(pin.to_global(MID).z, front.z + 0.20, "no jump to the elevator")
	assert_between(landing.z - pin.to_global(MID).z, travel.x, travel.y, "the belt advances the pin by friction")
	# A pin that rolls on its belly and its narrower head runs in a curve. Rolling without any
	# slip would have turned it by 26 degrees up to here.
	assert_gt(pin.global_basis.y.x, 0.90, "the same end stays ahead")
	assert_lt(lowest[0], -0.10, "the narrower head comes down on the belt")
	var rolling := pin.to_global(MID).z
	await wait_physics_frames(26)
	# The same stretch and limits as in test_feed_roll.
	assert_between((rolling - pin.to_global(MID).z) / (BallReturn.BAND_M_S * 27.0 / Engine.physics_ticks_per_second),
		0.64, 0.94, "it keeps rolling toward the lift")
	await wait_physics_frames(109)
	if deck._pickup != null:
		assert_eq(pin.state, Pin.State.PIT)
		assert_false(pin.freeze, "a clear center feed rolls loose to the ramp")
		assert_lt(pin.to_global(MID).z, front.z - PinDeck.PIN_RADIUS_M)
		# The curve takes it past the low flare to the slotted intake (NATIVE_INTAKE.md). There it
		# waits against the parked shovel. It comes to the centre when the lift takes it.
		assert_lt(absf(pin.to_global(MID).x - deck._center_x), Pan.WIDTH * 0.5, "it waits on the ramp")
		var ahead := pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT, 0.002)
		assert_true(ahead.any(func(hit: Dictionary) -> bool:
			return ComponentRegistry.component_of(hit.collider).begins_with("elevator.shovel.")), "against the shovel")
		var at := pin.to_global(MID)
		var speeds := await _rolling_speed([pin], 12)
		assert_gt(speeds[0], BallReturn.BAND_M_S * 0.50)
		assert_lt(pin.to_global(MID).distance_to(at), PinDeck.PIN_RADIUS_M * 0.5)
		lane.clock_running = true
		assert_true(await wait_until(func() -> bool: return deck._on_path.get(pin, {}).has("lift_s"),
			4.0, "the next shovel picked up the same pin"))
		assert_lt(absf(pin.to_global(MID).x - deck._center_x), PinDeck.PIN_RADIUS_M, "it rises at the centre")
		return
	assert_almost_eq(pin.to_global(MID).z, front.z, 0.002)
	var pose := pin.global_transform
	await wait_physics_frames(12)
	assert_false(pin.global_basis.is_equal_approx(pose.basis))
	assert_almost_eq(pin.to_global(MID), pose * MID, Vector3.ONE * 0.001)


func test_a_swept_rack_queues_without_crossing_other_pins_on_the_band() -> void:
	lane.clock_running = true
	# Found by trial. About every second starting tick gives a scatter with an overlap.
	await wait_physics_frames(4)
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	var deck := machine.deck
	var peak := 0
	var lip := ComponentRegistry.world_aabb(&"ball_return.transport_band").end.z
	var closest := INF
	for tick: int in 900:
		await wait_physics_frames(1)
		# A pin can leave the guides under its own weight. Count the loose
		# arrivals that are fully past the lip and still on the band.
		var count := deck.pins_on_path()
		for loose: Pin in deck.pins:
			if deck._pickup == null or loose.state != Pin.State.PIT or loose.freeze:
				continue
			var center := loose.to_global(MID)
			if deck._over_pit(center) and center.z <= lip - PinDeck.PIN_RADIUS_M \
					and absf(center.y - deck._band_y) < 2.0 * PinDeck.PIN_RADIUS_M:
				count += 1
		peak = maxi(peak, count)
		for pin: Pin in deck._on_path:
			if deck._on_path[pin].tray == 0:
				closest = minf(closest, lip - pin.to_global(MID).z)
			for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.PINS):
				if deck._on_path.has(hit.collider):
					fail_test("%s and %s overlapped on tick %d" % [pin.name, hit.collider.name, tick])
					return
	assert_eq(peak, 10)
	assert_gte(closest, PinDeck.PIN_RADIUS_M - 0.001, "no pin straddles the pit lip")


func test_elevator_uses_physical_band_order_when_an_overflow_joins_a_gap() -> void:
	# A returning pin can land ahead of one already on the band.
	# Leave the leading body on the second spot, with no contact ahead.
	var deck := machine.deck
	await _start_band()
	var back := deck.pins[0]
	var front := deck.pins[1]
	var axis := Basis(Vector3.BACK, PI / 2.0)
	for pin: Pin in [back, front]:
		pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
		pin.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		pin.place(Transform3D(axis, deck._band_slot(4 if pin == back else 2) - axis.y * Pin.HEIGHT_M * 0.5))
		deck._queue_pin(pin, 0)
	var initial := front.global_position
	var at := front.to_global(MID)
	var travel := await _ride(front, 8)
	assert_lt(front.global_position.z, initial.z)
	assert_between((front.to_global(MID) - at).slide(Vector3.UP).length(), travel.x, travel.y, "the belt rolls the leader on from rest")
	assert_lt(front.to_global(BELLY).z, back.to_global(BELLY).z - 2.0 * PinDeck.PIN_RADIUS_M)
	assert_true(front.contacts_at(front.global_transform, PhysicsLayers.PINS).is_empty())
	await wait_physics_frames(8)
	assert_gt((front.to_global(MID) - at).slide(Vector3.UP).length(), 0.04, "the leader follows the flare")
	assert_lt(front.to_global(BELLY).z, back.to_global(BELLY).z - 2.0 * PinDeck.PIN_RADIUS_M)
	assert_true(front.contacts_at(front.global_transform, PhysicsLayers.PINS).is_empty())


func test_a_pin_already_on_an_open_band_spot_joins_when_both_tails_are_full() -> void:
	var deck := machine.deck
	await _start_band()
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var half := axis.y * Pin.HEIGHT_M * 0.5
	for side: int in 2:
		var tail := deck.pins[side]
		tail.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
		tail.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		tail.place(Transform3D(axis, deck._band_slot(10 + side) - half))
		deck._queue_pin(tail, side)
	var pin := deck.pins[2]
	var here := deck._band_slot(2) - half
	pin.release_at(Transform3D(axis, here), Pin.State.PIT)
	pin.state = Pin.State.PIT
	assert_eq(pin.state, Pin.State.PIT if deck._pickup != null else Pin.State.PATH)
	assert_almost_eq(pin.global_position, here, Vector3.ONE * 0.001, "already aligned in the gap")
	if deck._pickup != null:
		assert_false(pin.freeze)
		assert_eq(pin.linear_velocity, Vector3.ZERO, "a stationary arrival starts from rest")
	await wait_physics_frames(8)
	if deck._pickup != null:
		# A free pin accelerates from rest as the sleeve contacts the band.
		assert_between(here.z - pin.global_position.z, 0.010, 0.026)
		await wait_physics_frames(8)
	assert_lt(pin.global_position.z, here.z)
	# A free pin also turns on the band. Measure its centre, not its base.
	assert_gt((pin.to_global(MID) - here - half).slide(Vector3.UP).length(), 0.04)


func test_supported_cross_pin_cannot_sleep_across_both_powered_feeds() -> void:
	# Reproduce the two backed-up columns from a double rack change.
	var deck := machine.deck
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var half := axis.y * Pin.HEIGHT_M * 0.5
	var front := deck._band_slot(0)
	var used := 0
	for side: int in 2:
		var depths := [0.274, 0.399, 0.522, 0.647, 0.772] if side == 0 else [0.137, 0.274, 0.399, 0.525, 0.650, 0.775]
		for depth: float in depths:
			var pin := deck.pins[used]
			used += 1
			pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
			pin.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
			pin.place(Transform3D(axis, deck._band_slot(side) + Vector3.BACK * depth - half))
			deck._queue_pin(pin, side)
	var bridge := deck.pins[used]
	var tilt := Basis(Vector3(0.0475, 0.9153, 0.4000), Vector3(-0.9988, 0.0491, 0.0062),
		Vector3(-0.0140, -0.3998, 0.9165)).orthonormalized()
	bridge.release_at(Transform3D(tilt, front + Vector3(0.4567, 0.0465, 0.2049)), Pin.State.PIT)
	bridge.sleeping = true
	lane.clock_running = true
	var lifted := func() -> bool:
		for entry: Dictionary in deck._on_path.values():
			if entry.tray > 0:
				return true
		return false
	assert_true(await wait_until(lifted, 6.0, "at least one shovel receives a pin"))
	assert_eq(lane.displayed_code(), "")
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)


func test_each_rising_pin_follows_one_real_shovel_and_stops_with_its_drive() -> void:
	lane.clock_running = true
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	# An incoming tray now reserves its pin on the lower bend. Track
	# that exact reservation until contact before measuring seat slip.
	# Ten swept pins compete for the shovels. A second pin on a shovel soon falls off again
	# (OSM 1-10), so wait for two shovels with one pin each. In 52 racks the second pin was on
	# its way after 3.4 to 13.5 s. The restart below needs a finished SET cycle.
	var deck := machine.deck
	var drive := machine.view.elevator
	var used: Dictionary = {}
	assert_true(await wait_until(func() -> bool:
		used.clear()
		var riding := 0
		for pin: Pin in deck._on_path:
			var tray: int = deck._on_path[pin].tray
			if tray > 0:
				used[tray] = pin
				riding += 1
		return used.size() >= 2 and riding == used.size() and not machine.cycle.running,
		16.0, "two shovels have one pin each"))
	if used.size() < 2:
		return
	for tray: int in used:
		var pin: Pin = used[tray]
		for tick: int in 90:
			if deck._on_path.get(pin, {}).has("lift_s"):
				break
			await get_tree().physics_frame
		assert_eq(deck._on_path.get(pin, {}).get("tray", 0), tray, "the original tray retained its pin")
		assert_true(deck._on_path[pin].has("lift_s"), "shovel %d received its reserved pin" % tray)
		var center := pin.to_global(MID)
		var target := drive.pin_center(drive.shovel_s(tray))
		# A rocking pin can settle farther back against its hub.
		# Check the steel underneath, including during the lower turn.
		assert_lt(center.distance_to(target), PinDeck.PIN_RADIUS_M)
		var support := StringName("elevator.shovel.%02d" % tray)
		var probe := pin.global_transform.translated(Vector3.DOWN * 0.009)
		var contacts := pin.contacts_at(probe, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT)
		assert_true(contacts.any(func(hit: Dictionary) -> bool:
			return ComponentRegistry.component_of(hit.collider) == support), "supported by shovel %d" % tray)
	assert_eq(machine.view.shark.pins_passed, 0, "pins still below the turn wedges")
	hall.controls.set_stop_run(false)
	await wait_physics_frames(3)
	var phase := drive.advance
	var held: Dictionary = {}
	for pin: Pin in used.values():
		held[pin] = pin.to_global(MID)
	await wait_physics_frames(60)
	assert_eq(drive.advance, phase)
	for pin: Pin in used.values():
		assert_false(pin.freeze)
		assert_lt(pin.to_global(MID).distance_to(held[pin]), PinDeck.PIN_RADIUS_M)
		assert_same(used[deck._on_path[pin].tray], pin)
	hall.controls.set_stop_run(true)
	assert_false(drive.is_turning())
	# Restart the stopped chain with its original load. At this point
	# SET would also sweep a second full rack into the occupied pit.
	var queued := deck.pins_on_path()
	assert_true(lane.request_restart(1))
	assert_true(drive.is_turning())
	assert_eq(deck.pins_on_path(), queued)
	assert_false(machine.cycle.running)
	var passed: bool = await wait_until(func() -> bool: return machine.view.shark.pins_passed > 0, 16.0)
	assert_true(passed, "first shovel reached the shark after restart, state %s, code %s, shaft %.3f to %.3f, %d pins in feed" % [
		lane.machine_state(), lane.displayed_code(), phase, drive.advance, deck.pins_on_path()])


func test_fallen_pin_bridging_gutter_lip_needs_a_running_band_and_a_clear_deck() -> void:
	var deck := machine.deck
	# It is the last pin of its rack. The SET stroke sweeps no others in front of it.
	deck.reset_all(1 << 9, true)
	var pin := deck.pins[9]
	var gutter := Vector3(0.69, deck.deck_y - 0.037, deck.pit_edge_z - 0.10)
	var lying := Transform3D(Basis(Vector3.RIGHT, PI / 2.0), gutter)
	pin.release_at(lying.translated(Vector3.BACK * 0.20))
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK, "deadwood still in front of the pit")
	pin.release_at(lying)
	pin.linear_velocity = Vector3.BACK
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK, "a bouncing pin can still return")
	pin.linear_velocity = Vector3.ZERO
	hall.controls.set_stop_run(false)
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK, "a stopped band cannot take the pin")
	hall.controls.set_stop_run(true)
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK, "the band waits for a key press")
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	# SET starts the one motor that drives both the band and the lift (DRIVE_CONDITIONS.md).
	lane.clock_running = true
	deck._collect_pit_pins()
	if deck._pickup != null:
		assert_eq(pin.state, Pin.State.PIT)
		assert_false(pin.freeze)
		assert_eq(pin.global_transform, lying, "belt contact cannot project a pin across the pit")
		assert_false(deck._on_path.has(pin))
		assert_true(await wait_until(func() -> bool:
			return pin.to_global(MID).z < deck._band_slot(1).z + PinDeck.PIN_RADIUS_M,
			4.0, "gutter pin travelled down the band"))
		assert_true(await wait_until(func() -> bool: return deck._on_path.get(pin, {}).has("lift_s"),
			6.0, "the gutter pin rode a real shovel"))
	assert_eq(pin.state, Pin.State.PATH, "a stationary pin hanging past the end enters the pit")
	assert_true(deck._on_path.has(pin), "the same body reached the elevator")
