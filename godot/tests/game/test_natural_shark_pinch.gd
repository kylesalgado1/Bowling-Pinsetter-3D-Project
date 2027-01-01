extends GutTest
## No injected incident, staged load or jam command. The two pin bodies
## must come from the delivery and stay identifiable through repair.
## On a sound lane the pins leave the shovels straight and do not pinch.
## So something is stuck on the distributor here, the case that the
## operation and service manual (47-902735-000, safety section p. 15)
## has a procedure for. The pins behind it back up to the guide.
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous: StringName


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()


func after_each() -> void:
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func test_a_real_delivery_can_pinch_two_rack_pins_and_recover_after_both_are_removed() -> void:
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	# Only the pins of this delivery are to come up.
	TestPhysicsWorld.clear_band(hall)
	var deck := hall.deck
	if not deck.transfers.enabled():
		return
	var lane := hall.controller
	var original := deck.pins.duplicate()
	var rack := deck.pins.slice(0, 10)
	var lifted := {}
	var last := {}
	var pair: Array[Pin] = []
	# The obstacle lies across the left run, 40 cm behind the guide. Its
	# place and the throw were found by trial.
	var stuck := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.15, 0.10, 0.012)
	shape.shape = box
	stuck.add_child(shape)
	stuck.collision_layer = PhysicsLayers.LOOSE
	stuck.collision_mask = 0
	hall.add_child(stuck)
	stuck.global_position = deck._path_points[deck._shark_index] + Vector3(-0.05, 0.0, 0.40)
	lane.clock_running = true
	hall.bowler.set_stance(0.020, 4.4)
	hall.bowler.set_aim(0.0)
	hall.bowler.set_spin(0.0)
	assert_true(hall.bowler.select_weight(16))
	assert_true(hall.bowler.throw_ball(0.945))
	for tick: int in 6500:
		await get_tree().physics_frame
		if pair.is_empty():
			pair = deck.shark_pins()
			if not pair.is_empty():
				for pin: Pin in pair:
					if last.has(pin):
						assert_lt(pin.to_global(MID).distance_to(last[pin]), 0.03)
			for pin: Pin in deck._on_path:
				if pin in rack:
					var entry: Dictionary = deck._on_path[pin]
					if entry.tray > 0 and entry.has("lift_s"):
						lifted[pin] = true
					if entry.tray < 0:
						last[pin] = pin.to_global(MID)
		if not lane.displayed_code().is_empty():
			break
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(pair.size(), 2)
	if pair.size() != 2:
		return
	assert_eq(deck.shark_pins(), pair)
	assert_true(hall.view.shark.linkage_held())
	var gate := deck._path_points[deck._shark_index]
	var crown := pair[0].to_global(Vector3.UP * Pin.HEIGHT_M)
	assert_lt(crown.z, gate.z - PinDeck.FEED_STEP_M, "the leading crown sticks back through the entrance")
	assert_lt(crown.y, gate.y + PinDeck.PIN_RADIUS_M, "the crown is low in the feed")
	assert_lt(pair[1].to_global(MID).z, gate.z)
	assert_true(pair[1].contacts_at(pair[1].global_transform, PhysicsLayers.PINS, 0.006).any(
		func(hit: Dictionary) -> bool: return hit.collider == pair[0]))
	assert_true(deck.count_rod.pressed)
	assert_true(deck.count_rod.get_colliding_bodies().has(pair[1]), "the blocked pin holds the switch")
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed")
	for pin: Pin in pair:
		assert_true(lifted.has(pin) and last.has(pin))
		assert_false(deck._on_path.has(pin))
		assert_true(hall.view.shark.owns_pin(SharkDrive.PIN_GUIDE, pin))
	lane.machine_input(1, &"stop_run_changed", {"run": false})
	var hand := HandGrab.new()
	hall.get_viewport().add_child(hand)
	for i: int in [1, 0]:
		var pin := pair[i]
		var pull := hall.view.shark.take_pin(pin, &"", hand)
		assert_true(pull.allowed, pull.reason)
		assert_eq(pull.validated, i == 0)
		assert_same(hand.held, pin)
		assert_eq(deck.shark_pins().size(), i)
		hand.leave_pin()
		pin.release_at(Transform3D(Basis.IDENTITY, Vector3(i * 0.4, 0.4, -21.7)))
	assert_false(hall.view.shark.linkage_held())
	stuck.queue_free()
	# The next loaded shovel should wait at the lip without pinning the rod.
	await wait_physics_frames(40)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "open")
	assert_false(deck._on_path.is_empty())
	var waiting := deck._on_path.keys()
	var passed := hall.view.shark.pins_passed
	var parked := deck.waiting_count()
	lane.machine_input(1, &"stop_run_changed", {"run": true})
	assert_true(lane.request_restart(1))
	# Let the waiting pins through, and those that come up behind them.
	# A second stuck body would trigger EL again. A pin that lies askew in its shovel drags along the
	# guides, and the lift then takes twice as long.
	var due := {}
	for tick: int in 3000:
		for pin: Pin in deck._on_path:
			if not deck._on_path[pin].get("pulsed_shark", false):
				due[pin] = true
		await get_tree().physics_frame
		if deck._on_path.is_empty() or not lane.displayed_code().is_empty():
			break
	assert_true(deck._on_path.is_empty())
	assert_eq(hall.view.shark.pins_passed, passed + due.size(), "every pin is counted once")
	for pin: Pin in waiting:
		assert_true(lifted.has(pin), "waiting load came from this delivery")
		assert_true(pin.state in [Pin.State.DISTRIBUTOR, Pin.State.HOLDER],
			"%s reached %s at %s" % [pin.name, Pin.State.keys()[pin.state], pin.to_global(MID)])
	# The strike used the rack from the holders. The next one waits above
	# the empty table (ADR 0007), so these loads come to rest in the slots.
	assert_eq(lane.deliveries[0].after, 0)
	assert_true(await wait_until(func() -> bool: return deck.waiting_count() > parked, 3.0))
	assert_eq(deck.loaded_count(), 0)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "open")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.displayed_code(), "")
	assert_eq(deck.pins, original)
