extends GutTest
## The pin table between the shark and the pinholders (OSM 47-902735-000 pp. 1-13 to 1-16). A test
## chooses where a pin starts and when the table asks for the rack. The belts, the flap and bow of
## a slot and gravity do the rest.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(4)
	# Ten pins stand on the lane and ten lie in the slots. The table waits below them, empty.
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


## The number of the belt run (Layout.ends) that this body belongs to, 0 for anything else.
func _run_of(body: Node) -> int:
	return int(String(body.name).trim_prefix("CordRun")) if body.name.begins_with("CordRun") else 0


func test_the_parts_of_a_slot_only_swing_on_their_hinges() -> void:
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var hinged: Array[Node] = []
		for bow: RefCounted in deck.transfers._stations._bows:
			hinged.append_array([bow.leaves[0], bow.feeler])
		assert_eq(hinged.size(), 20)
		for part: RigidBody3D in hinged:
			assert_true(part.axis_lock_linear_x and part.axis_lock_linear_y and part.axis_lock_linear_z, "%s stays at its place" % part.name)
			assert_false(deck.belts.motor.runs.has(part.get_rid()), "%s does not drive a pin" % part.name)
		# Nothing else at the pin table can move, so nothing can shut a lane or push a pin along.
		for part: Node in deck.find_children("*", "PhysicsBody3D", true, false):
			if (part is RigidBody3D or part is AnimatableBody3D) and not part is Pin \
					and String(ComponentRegistry.component_of(part)).begins_with("distributor."):
				assert_true(part in hinged, "%s moves" % part.name)


## The two short pairs of cords at the front run slantwise, so their shafts are turned from the
## place where the model has them. Each has to lie level and square to its cords.
func test_the_shafts_of_the_short_pairs_lie_square_to_their_cords() -> void:
	for view: PinsetterView in hall.views:
		for run: int in [5, 6]:
			var ends := Layout.ends(run)
			var across := ends[0].direction_to(ends[1]).cross(Vector3.UP)
			for k: int in 2:
				var shaft := view.deck._part(StringName("distributor.crossover_shaft.%02d" % (2 * run - 9 + k))) as MeshInstance3D
				var steel := shaft.mesh.get_faces()
				# The direction in which the steel reaches furthest from its middle.
				var axis := Vector3.ONE
				for pass_nr: int in 60:
					var sum := Vector3.ZERO
					for point: Vector3 in steel:
						sum += point * point.dot(axis)
					axis = sum.normalized()
				var skew := (shaft.global_basis * axis).normalized().cross(across).length()
				assert_lt(rad_to_deg(asin(minf(skew, 1.0))), 0.5, "lane %d, %s" % [view.number, shaft.name])


## The first fall is from the belts into the slot, the second from the slot into the table.
func test_every_slot_takes_a_pin_off_the_belts_and_drops_it_into_its_holder(slots: Variant = use_parameters([[1, 2, 3, 4], [5, 6, 7, 10], [8, 9]])) -> void:
	await wait_physics_frames(30)
	var taken: Array[Pin] = []
	for i: int in slots.size():
		taken.append(TestPhysicsWorld.open_slot(hall.views[i].deck, slots[i]))
	# An open slot lifts its flap between the belts.
	await wait_physics_frames(60)
	var feeds: Array[Dictionary] = []
	for i: int in slots.size():
		var deck := hall.views[i].deck
		var spot: int = slots[i]
		var pin := taken[i]
		var others: Dictionary[Pin, Vector3] = {}
		for other: int in range(1, 11):
			if other != spot:
				others[deck.next_pin(other)] = deck.next_pin(other).to_global(MID)
		var at := TestPhysicsWorld.ride(deck, pin, -1 if spot in Layout.LEFT else 1)
		feeds.append({"deck": deck, "pin": pin, "spot": spot, "at": at, "others": others, "frozen": false, "runs": {},
			"pushed": false, "caught": false, "max_step": 0.0, "stirred": 0.0, "fall": 0.0})
	for tick: int in 900:
		await get_tree().physics_frame
		if tick == 720:
			for feed: Dictionary in feeds:
				var deck: PinDeck = feed.deck
				var pin: Pin = feed.pin
				assert_eq(pin.spot, feed.spot, "the pin lies in slot %02d" % feed.spot)
				assert_true(pin.is_still())
				assert_eq(deck.loaded_count(), 0, "and waits there until the table asks (docs/adr/0007)")
				for other: Pin in feed.others:
					feed.stirred = maxf(feed.stirred, other.to_global(MID).distance_to(feed.others[other]))
				deck.receive_rack()
		for feed: Dictionary in feeds:
			var deck: PinDeck = feed.deck
			var pin: Pin = feed.pin
			var bow: RefCounted = deck.transfers._stations._bows[feed.spot - 1]
			var at := pin.to_global(MID)
			feed.max_step = maxf(feed.max_step, at.distance_to(feed.at))
			feed.at = at
			if pin.state == Pin.State.HOLDER:
				continue
			feed.frozen = feed.frozen or pin.freeze
			feed.fall = maxf(feed.fall, -pin.linear_velocity.y)
			for body: Node in pin.get_colliding_bodies():
				var run := _run_of(body)
				if run > 0 and absf(deck.belts.motor.runs[(body as PhysicsBody3D).get_rid()].speed) > 0.05:
					feed.runs[run] = true
			feed.pushed = feed.pushed or bow.feeler in pin.get_colliding_bodies()
			feed.caught = feed.caught or bow.supported(pin)
	for feed: Dictionary in feeds:
		var deck: PinDeck = feed.deck
		var label := "slot %02d" % feed.spot
		assert_false(feed.frozen, label)
		var ridden: Array = [1, 5, 3] if feed.spot in Layout.LEFT else [2, 6, 4]
		assert_eq(feed.runs.keys(), ridden if Layout.head_first(feed.spot) else ridden.slice(0, 1), label + ": the belts it rode")
		assert_true(feed.pushed, label + ": its flap pushes the pin off the belts")
		assert_true(feed.caught, label + ": its bow catches the pin")
		assert_lt(feed.stirred, 0.01, label + ": the other nine stay in their slots as it rides past")
		assert_gt(feed.fall, 1.2, label + ": it falls into the table")
		assert_lt(feed.max_step, 0.025, label + ": no jump on the whole way")
		assert_same(deck.holder_pin(feed.spot), feed.pin, label)
		assert_true(deck.jaws.jaw(feed.spot).gripped(), label)
		assert_eq(deck.loaded_count(), 10, label + ": the rack drops together")


## Now and then the belly lies in the slot while the head still leans on a cord. The slot counts that
## pin all the same: its flap goes down, and the pin drops with the rest of the rack.
func test_a_pin_whose_head_leans_on_a_cord_closes_its_slot() -> void:
	await wait_physics_frames(30)
	var spots: Array[int] = [4, 7, 10, 7]
	for i: int in spots.size():
		var deck := hall.views[i].deck
		var pin := deck.next_pin(spots[i])
		var hand: int = Layout.SLOT_HAND[spots[i]]
		var yaw := -0.24 * hand
		var pitch := 0.18
		var axis := Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
		var side := axis.cross(Vector3.UP).normalized()
		var center: Vector3 = deck.transfers._stations._bows[spots[i] - 1].center
		var belly := Vector3(center.x - hand * 0.009, 0.992, center.z + 0.0515)
		deck.take_carried_pin(pin)
		pin.release_at(Transform3D(Basis(side, axis, side.cross(axis)), belly - axis * 0.1143), Pin.State.DISTRIBUTOR)
	await wait_physics_frames(120)
	for i: int in spots.size():
		var deck := hall.views[i].deck
		var pin := deck.next_pin(spots[i])
		assert_not_null(pin, "slot %d counts it" % spots[i])
		if pin == null:
			continue
		assert_gt(pin.to_global(Vector3.UP * Pin.HEAD_HEIGHT_M).y, 1.02, "its head is still up on the cord")
		assert_almost_eq(rad_to_deg(deck.transfers._stations._bows[spots[i] - 1].feeler.rotation.x), 0.0, 2.0, "the flap is down")
		deck.receive_rack()
	await wait_physics_frames(180)
	for i: int in spots.size():
		assert_eq(hall.views[i].deck.loaded_mask(), PinDeck.FULL_RACK, "lane %d" % (i + 1))


## A pin that falls into its slot can come to rest against the side of the flap of the slot ahead. When
## a mechanic then takes only the pin of that slot, the flap rises past it and the slot fills again.
func test_a_pin_that_leans_on_the_flap_ahead_does_not_hold_it_down(pair: Variant = use_parameters([[1, 2], [6, 9], [2, 5]])) -> void:
	await wait_physics_frames(30)
	var ahead: int = pair[0]
	var behind: int = pair[1]
	var fed: Array[Pin] = []
	for view: PinsetterView in hall.views:
		fed.append(TestPhysicsWorld.open_slot(view.deck, behind))
	await wait_physics_frames(60)
	for i: int in fed.size():
		var at := TestPhysicsWorld.ride(hall.views[i].deck, fed[i], -1 if behind in Layout.LEFT else 1, -19.42 + 0.01 * i, 0.90 + 0.07 * i)
		assert_gt(at.y, 1.0)
		fed[i].global_position.x += 0.004 * (i - 2)
	await wait_physics_frames(540)
	var leaning := 0
	for view: PinsetterView in hall.views:
		var pin := view.deck.next_pin(behind)
		assert_not_null(pin, "lane %d: slot %d is full again" % [view.number, behind])
		if pin == null:
			continue
		var flap: RigidBody3D = view.deck.transfers._stations._bows[ahead - 1].feeler
		if absf(pin.to_global(Vector3.UP * 0.1143).x - flap.global_position.x) < 0.0999:
			leaning += 1
		TestPhysicsWorld.open_slot(view.deck, ahead)
	assert_gt(leaning, 0, "at least one pin lies against the flap")
	await wait_physics_frames(60)
	for view: PinsetterView in hall.views:
		var bow: RefCounted = view.deck.transfers._stations._bows[ahead - 1]
		assert_almost_eq(bow.feeler.rotation.x, bow._lift, 0.01, "lane %d: the flap of slot %d is up" % [view.number, ahead])


func test_belts_that_stand_still_carry_no_pin_and_the_same_pin_goes_on_when_they_run() -> void:
	var deck := hall.deck
	var pin := TestPhysicsWorld.open_slot(deck, 2)
	deck.driver.paused = true
	await wait_physics_frames(32)
	TestPhysicsWorld.ride(deck, pin, -1, -19.25, 0.0)
	await wait_physics_frames(60)
	var from := pin.to_global(MID)
	await wait_physics_frames(60)
	assert_lt(pin.to_global(MID).distance_to(from), 0.006)
	assert_false(pin.freeze)
	assert_eq(pin.spot, 0)
	deck.driver.paused = false
	assert_true(await wait_until(func() -> bool: return deck.next_pin(2) == pin, 4.0, "the same pin reaches slot 2"))
	assert_false(pin.freeze)


func test_the_belts_carry_a_pin_of_another_lane_by_contact_alone() -> void:
	var deck := hall.deck
	var other := hall.views[1].deck
	var pin := other.pins[0]
	var from := TestPhysicsWorld.ride(deck, pin, -1, -19.25, 0.0)
	pin.state = Pin.State.PIT
	var driven := 0
	for tick: int in 80:
		await get_tree().physics_frame
		for body: Node in pin.get_colliding_bodies():
			if _run_of(body) == 1:
				driven += 1
	assert_gt(driven, 20, "it lies on the cords")
	assert_gt(pin.to_global(MID).z - from.z, 0.3)
	assert_false(pin.freeze)
	assert_false(deck.transfers.contains(pin))
	assert_same(pin.get_parent(), other)


func test_a_real_obstruction_stops_the_pin_and_its_removal_lets_it_go_on() -> void:
	var deck := hall.deck
	var pin := TestPhysicsWorld.open_slot(deck, 2)
	var from := TestPhysicsWorld.ride(deck, pin, -1)
	var stop := StaticBody3D.new()
	stop.collision_layer = PhysicsLayers.PIN_CONTACT
	stop.collision_mask = PhysicsLayers.PINS
	var block := CollisionShape3D.new()
	var steel := BoxShape3D.new()
	steel.size = Vector3(0.13, 0.110, 0.012)
	block.shape = steel
	stop.add_child(block)
	hall.add_child(stop)
	stop.global_position = from + Vector3.BACK * 0.45
	var contact := false
	for tick: int in 300:
		await get_tree().physics_frame
		contact = contact or pin.get_colliding_bodies().has(stop)
	assert_true(contact)
	assert_false(pin.freeze)
	assert_lt(pin.to_global(MID).z, stop.global_position.z - 0.17)
	assert_same(deck.transfers.stalled_pin(), pin, "the running belts slip under it")
	assert_null(deck.next_pin(2))
	stop.queue_free()
	assert_true(await wait_until(func() -> bool: return deck.next_pin(2) == pin, 4.0, "the same pin reaches slot 2"))
	assert_null(deck.transfers.stalled_pin())
