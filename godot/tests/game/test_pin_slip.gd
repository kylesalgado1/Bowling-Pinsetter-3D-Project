extends GutTest
## A free deck pin can follow a ball through the automatic gate. Keep the
## real hinges, kickback, rollers, pit belt and Jolt contacts in the test.

const STRIKE := {"before": LaneController.FULL_RACK, "after": 0, "foul": false}
const HEAD_PIN_LEFT := {"before": LaneController.FULL_RACK, "after": 1, "foul": false}
const Circuit := LaneSimulation.ServiceCircuit

var hall: BowlingLane
var lane: LaneController
var mode: StringName


func before_each() -> void:
	# These scatters are tuned to a rack that is in the holders before the delivery.
	PinDeck.loads_early = true
	# Start every rack on a physics boundary. Otherwise GUT's first test
	# can give the feet one more contact solve than subsequent tests.
	await get_tree().physics_frame
	mode = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	lane = hall.controller
	lane.clock_running = false


func after_each() -> void:
	PinDeck.loads_early = false
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(mode)


func _throw_at_ten(power: float, stance: float = 0.045) -> void:
	lane.clock_running = true
	hall.bowler.set_stance(stance, 4.4)
	hall.bowler.set_aim(0.0)
	hall.bowler.set_spin(0.0)
	assert_true(hall.bowler.select_weight(16))
	assert_true(hall.bowler.throw_ball(power))


func _expect_clear_return() -> void:
	assert_true(await wait_until(func() -> bool: return lane.deliveries.size() == 1 and hall.ball_return.on_rack, 30.0))
	assert_null(lane.accelerator.jammed_pin())
	assert_false(lane.pair.link.blocked())
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))


## The coil of the door lock is open. This ball from the right throws the ten pin against the
## button of the door, and nothing holds the bolt down (OSM 1-9). The panel opens and the ball
## takes the pin along. Only the coil and the bowler controls are inputs to this test. The throw
## was found by trial.
func test_a_live_ball_can_drive_the_ten_pin_through_the_gate() -> void:
	var channel := hall.ball_return.channels[0]
	var pin := hall.deck.pins[9]
	var ball := hall.ball
	var service := lane.accelerator
	assert_eq(pin.spot, 10)
	assert_eq(lane.machine(1).service.apply(Circuit.DOOR, "open_coil"), "")
	_throw_at_ten(0.805, 0.300)
	if channel.solver == null:
		# The script-only contact model scatters this rack differently.
		# The same controls must not force a jam when the pin misses.
		await _expect_clear_return()
		return
	var crossed := false
	var pressed := false
	var hit := false
	var touching := false
	for tick: int in 12 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		hit = hit or pin.linear_velocity.length() > 0.3
		touching = touching or pin.get_colliding_bodies().has(ball)
		var at := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if service.in_pin_channel(at) and not crossed:
			assert_true(hit)
			assert_true(touching, "the delivery struck the ten pin before entry")
			assert_eq(channel.active_side, 0)
			assert_true(channel.admitting(ball))
			assert_false(pin.freeze)
			assert_false(lane.pair.link.blocked())
			crossed = true
		if lane.pair.link.blocked():
			pressed = true
			break
	assert_true(crossed)
	assert_true(pressed)
	if not pressed:
		return
	assert_same(service._wedged, pin)
	assert_same(service.pin_contact(), ball)
	assert_false(pin.freeze)
	assert_true(pin.get_colliding_bodies().has(ball))
	# The analytic circular profile differs slightly from the faceted
	# Jolt hull, which also allows 1 mm of contact penetration.
	assert_lt(absf(service.pin_clearance(ball.global_position)), 0.002)
	assert_false(hall.ball_return.transport_moving(1))
	assert_eq(lane.displayed_code(1), "")
	# The ball stops on top of the pin and rolls off sideways, by 18 mm in 0.6 s. Then it lies
	# still until the motor is too hot.
	await wait_physics_frames(90)
	var stop := ball.global_position
	await wait_physics_frames(60)
	assert_lt(ball.global_position.distance_to(stop), 0.002, "the loaded ball stays against the pin")
	assert_eq(lane.displayed_code(1), "")
	stop = ball.global_position
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(1) == "BA", 2.95))
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_same(service._wedged, pin)
	assert_false(pin.freeze)
	assert_true(pin.get_colliding_bodies().has(ball))
	assert_lt(ball.global_position.distance_to(stop), 0.002)
	# A thermal trip can precede scoring while other pins roll on the belt.
	assert_true(await wait_until(func() -> bool: return not lane.deliveries.is_empty(), 2.0))
	assert_eq(lane.deliveries, [HEAD_PIN_LEFT])
	assert_eq(hall.deck.pins.size(), PinDeck.PIN_COUNT)


## The same throw with a sound lock. The pin hits the button in the seconds after the ball, when
## the solenoid holds the bolt down.
func test_the_door_lock_keeps_that_ten_pin_out_of_the_return() -> void:
	var channel := hall.ball_return.channels[0]
	_throw_at_ten(0.805, 0.300)
	var struck := false
	for tick: int in 6 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		if channel.lock_demand(0) and channel._pin_on_button(0):
			struck = true
			assert_eq(channel.active_side, -1, "the bolt holds")
	if channel.solver != null:
		assert_true(struck, "the original ten pin hits the button")
	await _expect_clear_return()
	if channel.solver != null:
		assert_eq(lane.deliveries, [HEAD_PIN_LEFT])


func test_a_glancing_ten_pin_that_misses_the_gate_leaves_the_return_clear() -> void:
	# With slightly more power the pin reaches the jamb at an angle.
	var channel := hall.ball_return.channels[0]
	var pin := hall.deck.pins[9]
	_throw_at_ten(0.868)
	if channel.solver != null:
		assert_true(await wait_until(func() -> bool:
			var at := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
			return at.distance_to(channel.door_entry(0)) < PairReturn.OPENING_RADIUS_M,
			6.0, "the original ten pin passes close to the gate"))
	await _expect_clear_return()
	if channel.solver != null:
		assert_eq(lane.deliveries, [STRIKE])


func _open(channel: PairReturn, side: int) -> void:
	assert_false(channel.admit(side), "opening takes a physical hinge stroke")
	assert_true(await wait_until(func() -> bool: return channel.admit(side), 1.0))
	assert_false(channel.manual)


## Start just outside the closed leaf at belt height. The belly and neck
## support a nearly horizontal pin with the head slightly below its base.
## A single inward velocity represents a glancing hit in the pit.
func _send(number: int, channel: PairReturn, side: int, speed: float, along: float) -> Pin:
	var pin := hall.views[number - 1].deck.pins[0]
	var band := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"ball_return.transport_band", number))
	var inward := Vector3.RIGHT if side == 0 else Vector3.LEFT
	var axis := (inward * 0.9925 + Vector3.DOWN * 0.122).normalized()
	var at := channel.door_entry(side) - inward * 0.035
	at.y = band.end.y + 0.053
	var pose := Transform3D(Basis(Quaternion(Vector3.UP, axis)), at - axis * (Pin.HEIGHT_M * 0.5))
	pin.release_at(pose)
	pin.linear_velocity = inward * speed + Vector3.BACK * along
	return pin


func test_free_pin_enters_before_the_next_ball_loads_the_drive(number: Variant = use_parameters([1, 4])) -> void:
	var service := lane.service_for(number)
	var first := service.first
	var side := int(number) - first
	var channel := hall.ball_return.channels[(first - 1) / 2]
	var pair := lane.machine_pair(first)
	await _open(channel, side)
	var pin := _send(number, channel, side, 4.100, 0.850)
	var center := Vector3.UP * (Pin.HEIGHT_M * 0.5)
	var previous := pin.to_global(center)
	var longest_step := 0.0
	var crossed := false
	assert_false(service.in_pin_channel(previous))
	for tick: int in Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		var at := pin.to_global(center)
		longest_step = maxf(longest_step, previous.distance_to(at))
		previous = at
		if service.in_pin_channel(at):
			crossed = true
			break
	assert_true(crossed, "lane %d pin never cleared its own door" % number)
	if not crossed:
		return
	assert_lt(longest_step, 5.0 / Engine.physics_ticks_per_second, "no jump into the return")
	assert_false(pin.freeze, "the live pin must cross before it can become a service target")
	assert_true(await wait_until(func() -> bool: return service.jammed_pin() != null, 2.0))
	assert_same(service._wedged, pin)
	assert_false(pin.freeze, "a real jam keeps the original pin live")
	assert_ne(pin.collision_layer & PhysicsLayers.PINS, 0)
	channel.release()
	await wait_physics_frames(40)
	lane.advance_clock(5.0)
	assert_false(pair.link.blocked())
	assert_false(pair.link.thermal_open())
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))

	# Send a real loose ball down the partner's pit. The shared return
	# must stop that same body against the pin before a thermal trip.
	var ball := BowlingBall.create(12)
	hall.add_child(ball)
	var partner := first + (1 - side)
	var partner_x := MachinePairAssembly.center(partner - 1)
	ball.launch(Vector3(partner_x, -0.08, channel.head_z - 1.23), Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return service.pin_contact() == ball, 6.0))
	assert_same(service._wedged, pin)
	assert_false(pin.freeze)
	var state := PhysicsServer3D.body_get_direct_state(ball.get_rid())
	var hit := false
	for i: int in state.get_contact_count():
		hit = hit or state.get_contact_collider_object(i) == pin
	assert_true(hit, "the ball loads the original rigid pin")
	assert_true(service.stuck_pin() != null and not service.stuck_pin().has_node("WedgedPin"), "no duplicate collision proxy")
	assert_almost_eq(service.pin_clearance(ball.global_position), 0.0, 0.002)
	assert_true(pair.link.blocked())
	assert_false(pair.link.thermal_open())
	lane.advance_clock(4.0)
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_false(lane.machine_pair(3 if first == 1 else 1).link.blocked())


func test_a_settled_pin_can_be_pulled_back_out_of_the_open_leaf() -> void:
	var channel := hall.ball_return.channels[0]
	var service := lane.accelerator
	await _open(channel, 0)
	var pin := _send(1, channel, 0, 3.5, 0.65)
	var original := pin.physics_material_override
	assert_true(await wait_until(func() -> bool: return service._wedged == pin, 2.0))
	assert_false(pin.freeze)
	# Pull back and up toward the opening, below the grip force limit.
	var pull := Vector3(-1, 0.375, -1).normalized() * 120.0
	for tick: int in Engine.physics_ticks_per_second:
		pin.apply_central_force(pull)
		await get_tree().physics_frame
		if service.jammed_pin() == null:
			break
	assert_null(service.jammed_pin())
	assert_same(pin.physics_material_override, original)
	assert_false(service.in_pin_channel(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)))
	assert_false(pin.freeze)
	assert_false(lane.pair.link.blocked())


func test_a_pin_across_the_jamb_stays_on_the_transport_band() -> void:
	var channel := hall.ball_return.channels[0]
	channel.detect(0)
	var pin := hall.deck.pins[0]
	var axis := Vector3(0.91, 0.0, 0.41).normalized()
	var nose := channel.door_entry(0)
	nose.x = channel.doors[0].global_position.x - 0.05
	nose.y -= 0.06
	pin.release_at(Transform3D(Basis(Quaternion(Vector3.UP, axis)), nose - axis * Pin.HEIGHT_M))
	assert_false(channel.on_door_lip(pin, 0), "the head fits but the base is outside the opening")
	assert_null(channel.pin_at_door(0))


func test_a_parallel_pin_must_clear_the_jamb_at_its_belly_before_the_sill_can_pull_it_in() -> void:
	var channel := hall.ball_return.channels[0]
	channel.detect(0)
	var pin := hall.deck.pins[0]
	var at := channel.door_entry(0)
	at.x = channel.doors[0].global_position.x - 0.05
	at.y -= 0.06
	at.z += 0.075
	var axis := Basis(Vector3.BACK, PI * 0.5)
	if channel.solver != null:
		# Only the native model checks the entire belly profile.
		pin.release_at(Transform3D(axis, at))
		assert_false(channel.on_door_lip(pin, 0))
		assert_null(channel.pin_at_door(0))
	at.z -= 0.04
	pin.release_at(Transform3D(axis, at))
	assert_true(channel.on_door_lip(pin, 0))
	assert_same(channel.pin_at_door(0), pin)


func test_closed_leaf_keeps_the_pin_out_even_if_the_other_side_opens(other_open: Variant = use_parameters([false, true])) -> void:
	var channel := hall.ball_return.channels[0]
	var service := lane.service_for(1)
	if other_open:
		await _open(channel, 1)
	var pin := _send(1, channel, 0, 4.25, 0.65)
	var center := Vector3.UP * (Pin.HEIGHT_M * 0.5)
	var crossed := false
	for tick: int in Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		crossed = crossed or service.in_pin_channel(pin.to_global(center))
	assert_false(crossed)
	assert_null(service.jammed_pin())
	assert_false(lane.pair.link.blocked())
