extends GutTest
## Only the initial release and the open switch vary. A pin must hit
## the driven rubber and the receiving bow before closing the switch.
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(4)
	hall.controller.clock_running = true


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func _clear(deck: PinDeck, pin: Pin) -> void:
	deck.take_carried_pin(pin)
	pin.global_position += Vector3.UP * 2.0


func test_no_travelling_distributor_cage() -> void:
	for view: PinsetterView in hall.views:
		var deck := view.deck
		for part: String in ["EjectorLeft", "EjectorRight", "FollowerLeft", "FollowerRight"]:
			assert_null(deck.find_child(part, true, false), "no moving fence or pusher")
		var drives: Dictionary = deck.transfers.belt.runs
		for bow: RefCounted in deck.transfers._stations._bows:
			for arm: RigidBody3D in bow.leaves:
				assert_true(drives.has(arm.get_rid()), "station belt runs over the hinge")
				assert_true(arm.axis_lock_linear_x and arm.axis_lock_linear_z)
				assert_false(arm.freeze)


func test_all_ten_station_routes_use_physical_contacts_through_capture() -> void:
	for batch: Array in [[1, 2, 3, 4], [5, 6, 7, 10], [8, 9]]:
		var feeds: Array[Dictionary] = []
		for i: int in batch.size():
			var deck := hall.views[i].deck
			var spot: int = batch[i]
			deck.reset_all(PinDeck.FULL_RACK, true)
			for spare: Pin in deck.pins.slice(20):
				_clear(deck, spare)
			_clear(deck, deck.holder_pin(spot))
		await wait_physics_frames(10)
		for i: int in batch.size():
			var deck := hall.views[i].deck
			var spot: int = batch[i]
			var right := spot in [3, 6, 9, 10]
			var pin := deck.pins[0]
			var axis := Basis(Vector3.RIGHT, -PI / 2)
			var p := deck._station_points[8 if right else 7]
			p.y = 1.073
			p.z = -19.42
			pin.spot = 0
			pin.release_at(Transform3D(axis, p - axis * MID), Pin.State.DISTRIBUTOR)
			pin.linear_velocity = Vector3.BACK * 1.1
			feeds.append({"deck": deck, "pin": pin, "spot": spot, "previous": p, "frozen": false,
				"driven": false, "first": p, "crossed": false,
				"supported": false, "max_step": 0.0, "feeler": 0.0})
		for tick: int in 420:
			await get_tree().physics_frame
			for feed: Dictionary in feeds:
				var deck: PinDeck = feed.deck
				var pin: Pin = feed.pin
				var bow := deck.transfers._stations._bows[feed.spot - 1]
				var p := pin.to_global(MID)
				feed.max_step = maxf(feed.max_step, p.distance_to(feed.previous))
				feed.previous = p
				feed.frozen = feed.frozen or pin.freeze
				for contact: Node in pin.get_colliding_bodies():
					if contact is PhysicsBody3D and deck.transfers.belt.runs.has(contact.get_rid()):
						var run: RefCounted = deck.transfers.belt.runs[contact.get_rid()]
						feed.driven = feed.driven or absf(run.speed) > 0.05
						feed.crossed = feed.crossed or absf(run.lateral) > 0.05
				feed.supported = feed.supported or bow.supported(pin)
				feed.feeler = maxf(feed.feeler, bow.feeler.rotation_degrees.x)
		for feed: Dictionary in feeds:
			var deck: PinDeck = feed.deck
			var label := "station %02d" % feed.spot
			assert_false(feed.frozen, label)
			assert_true(feed.driven, label + " has a real moving belt contact")
			if absf(feed.first.x - deck._station_points[feed.spot - 1].x) > 0.1:
				assert_true(feed.crossed, label + " rode the crossover rollers")
			assert_true(feed.supported, label)
			assert_gt(feed.feeler, 4.0, label)
			assert_lt(feed.max_step, 0.04, label)
			assert_same(deck.holder_pin(feed.spot), feed.pin, label)
			assert_true(deck.jaws.jaw(feed.spot).gripped(), label)


func test_braked_rollers_cannot_carry_a_pin_and_the_same_pin_restarts() -> void:
	var deck := hall.deck
	for spare: Pin in deck.pins.slice(20):
		_clear(deck, spare)
	_clear(deck, deck.holder_pin(2))
	deck.driver.paused = true
	await wait_physics_frames(32)
	var pin := deck.pins[0]
	var axis := Basis(Vector3.RIGHT, -PI / 2)
	var start := deck._station_points[7]
	start.y = PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M + 0.009
	pin.spot = 0
	pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.DISTRIBUTOR)
	await wait_physics_frames(60)
	var from := pin.to_global(MID)
	await wait_physics_frames(60)
	assert_true(deck.transfers._stations._bows[7].supported(pin))
	assert_lt(pin.to_global(MID).distance_to(from), 0.006)
	assert_false(pin.freeze)
	assert_null(deck.holder_pin(2))
	deck.driver.paused = false
	var advanced := false
	for i: int in 420:
		await get_tree().physics_frame
		if pin.to_global(MID).z > from.z + 0.10 and not pin.freeze:
			advanced = true
		if deck.holder_pin(2) == pin:
			break
	assert_true(advanced, "the belt moved an initially stationary pin")
	assert_same(deck.holder_pin(2), pin)


func test_belt_transmits_force_to_a_loose_pin_from_another_lane() -> void:
	var deck := hall.deck
	for spare: Pin in deck.pins.slice(20):
		_clear(deck, spare)
	var other := hall.views[1].deck
	var pin := other.pins[0]
	var start := deck._station_points[7]
	start.y = PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M + 0.009
	start.z -= 0.12
	var axis := Basis(Vector3.RIGHT, -PI / 2)
	pin.spot = 0
	pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.PIT)
	var bow := deck.transfers._stations._bows[7]
	var impulse := 0.0
	var travel := 0.0
	for tick: int in 80:
		await get_tree().physics_frame
		if bow.supported(pin):
			for arm: RigidBody3D in bow.leaves:
				var run: RefCounted = deck.transfers.belt.runs[arm.get_rid()]
				impulse += maxf(0.0, run.pull) * get_physics_process_delta_time()
		travel = maxf(travel, pin.to_global(MID).z - start.z)
	assert_gt(impulse, 0.05, "rubber transmits a forward impulse through actual contact")
	assert_gt(travel, 0.07)
	assert_false(pin.freeze)
	assert_false(deck.transfers.contains(pin))
	assert_same(pin.get_parent(), other)


func test_a_real_obstruction_stalls_the_belt_and_removal_restarts_the_transfer() -> void:
	var deck := hall.deck
	for spare: Pin in deck.pins.slice(20):
		_clear(deck, spare)
	_clear(deck, deck.holder_pin(2))
	var stop := StaticBody3D.new()
	stop.collision_layer = PhysicsLayers.PIN_CONTACT
	stop.collision_mask = PhysicsLayers.PINS
	var block := CollisionShape3D.new()
	var steel := BoxShape3D.new()
	steel.size = Vector3(0.13, 0.110, 0.012)
	block.shape = steel
	stop.add_child(block)
	hall.add_child(stop)
	var start := deck._station_points[7]
	start.y = PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M + 0.009
	stop.global_position = start + Vector3.BACK * 0.367
	var pin := deck.pins[0]
	var axis := Basis(Vector3.RIGHT, -PI / 2)
	pin.spot = 0
	pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.DISTRIBUTOR)
	var contact := false
	var rails := {}
	for body: Node in deck.get_children():
		if not body is PhysicsBody3D or not body.has_meta(ComponentRegistry.META_COMPONENT):
			continue
		if ComponentRegistry.base_id(ComponentRegistry.component_of(body)) in [&"distributor.guide_tab", &"distributor.belt_rail"]:
			rails[body] = body.global_position
	assert_false(rails.is_empty())
	var travel := 0.0
	for tick: int in 300:
		await get_tree().physics_frame
		contact = contact or pin.get_colliding_bodies().has(stop)
		for rail: PhysicsBody3D in rails:
			var movement: Vector3 = rail.global_position - rails[rail]
			travel = maxf(travel, movement.slide(Vector3.UP).length())
	assert_true(contact)
	assert_lt(travel, 0.00001, "no rail follows the load across the deck")
	assert_false(pin.freeze)
	assert_lt(pin.to_global(MID).z, stop.global_position.z - 0.17)
	assert_null(deck.holder_pin(2))
	stop.queue_free()
	for tick: int in 360:
		await get_tree().physics_frame
		if deck.holder_pin(2) == pin:
			break
	assert_same(deck.holder_pin(2), pin)
