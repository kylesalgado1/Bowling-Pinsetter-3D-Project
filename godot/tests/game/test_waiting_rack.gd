extends GutTest
## The next ten wait in the distributor's slots. They drop into the table only when its next stroke
## sets them, so a detection or a respot carries none of them (gameplay_assumption, PinDeck.loads_early).

const FULL := PinsetterCycle.FULL_RACK
const TABLE := NexgenCycle.TABLE
var hall: BowlingCenter
var floor_rig: BowlingLane
var lane: LaneController


func before_each() -> void:
	PinDeck.loads_early = false
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	floor_rig = hall.lane
	lane = floor_rig.controller


func after_each() -> void:
	PinDeck.loads_early = false
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _parked(deck: PinDeck) -> int:
	var mask := 0
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0:
			mask |= 1 << (pin.spot - 1)
	return mask


## Height above its own slot of the lowest pin that belongs to the waiting or the loaded rack.
func _lowest_waiting(deck: PinDeck) -> float:
	var lowest := INF
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.HOLDER or (pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0):
			lowest = minf(lowest, pin.global_position.y - deck.transfers.rest_pose(pin.spot).origin.y)
	return lowest


func test_a_new_lane_starts_with_an_empty_table_and_ten_pins_above_it() -> void:
	for cycle: PinsetterCycle in floor_rig.cycles:
		assert_eq(cycle.deck.loaded_mask(), 0)
		assert_eq(_parked(cycle.deck), FULL)
		assert_true(cycle.deck.rack_ready())
		assert_eq(cycle.deck.pins.size(), PinDeck.PIN_COUNT)
	await wait_physics_frames(240)
	for cycle: PinsetterCycle in floor_rig.cycles:
		assert_eq(cycle.deck.loaded_mask(), 0, "nothing drops into a table that is only waiting")
		assert_eq(_parked(cycle.deck), FULL)


## A staged fault takes its pins from the pit first, and lays the pin of a jammed slot back there. The
## other slots stay full, and no two pins start in the same place.
func test_a_staged_fault_leaves_the_waiting_rack_whole_and_gives_every_pin_its_own_place(code: Variant = use_parameters(["EL", "EJ", "01", "04", "07", "10"])) -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, code), "")
	var deck := floor_rig.deck
	var jammed := 0 if code in ["EL", "EJ"] else int(code)
	assert_eq(_parked(deck), FULL if jammed == 0 else FULL & ~(1 << (jammed - 1)))
	var middle := Vector3.UP * Pin.HEIGHT_M * 0.5
	for i: int in deck.pins.size():
		for j: int in i:
			var gap := deck.pins[i].to_global(middle).distance_to(deck.pins[j].to_global(middle))
			assert_gt(gap, 0.10, "pins %d and %d" % [j + 1, i + 1])


func test_the_waiting_ten_stay_up_through_detection_and_respot_then_drop_for_their_own_set() -> void:
	# A first ball in the gutter: ten pins are found, lifted and put back.
	for cycle: PinsetterCycle in floor_rig.cycles:
		cycle.run_cycle(FULL, true, true)
	var lowest := INF
	var strokes := {}
	var loaded_early := false
	for tick: int in 120 * 25:
		await wait_physics_frames(1)
		var busy := false
		for cycle: PinsetterCycle in floor_rig.cycles:
			busy = busy or cycle.running
			for action: StringName in [&"lower_to_detect", &"respot"]:
				if cycle.view.driver.is_active(TABLE, action):
					strokes["%d %s" % [cycle.view.number, action]] = true
					lowest = minf(lowest, _lowest_waiting(cycle.deck))
					loaded_early = loaded_early or cycle.deck.loaded_mask() != 0
		if not busy:
			break
	assert_eq(strokes.size(), 8, "each machine detected and respotted")
	assert_gt(lowest, -0.02, "no waiting pin left its slot while the table was away")
	assert_false(loaded_early)
	for cycle: PinsetterCycle in floor_rig.cycles:
		assert_eq(cycle.last_kind, "respot")
		assert_eq(cycle.deck.standing_mask(), FULL)
		assert_true(await wait_until(func() -> bool: return cycle.deck.loaded_mask() == FULL, 4.0),
			"the table is home and its next stroke sets this rack")
	# The second ball clears the deck. That rack goes down and nothing above it follows.
	for cycle: PinsetterCycle in floor_rig.cycles:
		cycle.run_cycle(FULL)
	lowest = INF
	for tick: int in 120 * 15:
		await wait_physics_frames(1)
		var busy := false
		for cycle: PinsetterCycle in floor_rig.cycles:
			busy = busy or cycle.running
			if cycle.view.driver.is_active(TABLE, &"lower_to_set"):
				for pin: Pin in cycle.deck.pins:
					if pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0:
						lowest = minf(lowest, pin.global_position.y - cycle.deck.transfers.rest_pose(pin.spot).origin.y)
		if not busy:
			break
	assert_gt(lowest, -0.02)
	for cycle: PinsetterCycle in floor_rig.cycles:
		assert_eq(cycle.last_kind, "new_rack")
		assert_eq(cycle.deck.standing_mask(), FULL)
		assert_eq(cycle.deck.loaded_mask(), 0, "the rack after this one stays above the table")


func test_a_new_rack_drops_during_the_sweep_and_takes_no_extra_time() -> void:
	var ticks := {}
	# The new order first: its cycle leaves the holders empty for the second run.
	for early: bool in [false, true]:
		PinDeck.loads_early = early
		for cycle: PinsetterCycle in floor_rig.cycles:
			cycle.deck.reset_all()
		var table := FULL if early else 0
		assert_true(await wait_until(func() -> bool: return floor_rig.cycles.all(
			func(c: PinsetterCycle) -> bool: return c.deck.loaded_mask() == table), 20.0))
		for cycle: PinsetterCycle in floor_rig.cycles:
			_strike(cycle.deck)
			cycle.run_cycle(FULL)
		var count := 0
		var waited := false
		while count < 120 * 12 and floor_rig.cycles.any(func(c: PinsetterCycle) -> bool: return c.running):
			await wait_physics_frames(1)
			count += 1
			waited = waited or floor_rig.cycles.any(func(c: PinsetterCycle) -> bool: return c.waiting_for_pins())
		assert_false(waited, "the ten are in the table before it is asked to go down")
		ticks[early] = count
		for cycle: PinsetterCycle in floor_rig.cycles:
			assert_eq(cycle.deck.standing_mask(), FULL)
	assert_almost_eq(ticks[false], ticks[true], 2, "the machine cycle keeps its length")


## The ball has knocked all ten into the pit. The sweep can throw a pin of a standing rack back over
## its board (13 of 480 racks), and the new ones then come down on it.
func _strike(deck: PinDeck) -> void:
	var slot := 0
	for pin: Pin in deck.pins:
		if pin.state != Pin.State.DECK:
			continue
		var axis := Basis(Vector3.BACK, PI / 2.0)
		pin.release_at(Transform3D(axis, deck._band_slot(slot) - axis.y * (Pin.HEIGHT_M * 0.5)), Pin.State.PIT)
		slot += 1
	assert_eq(slot, 10)


func test_a_partial_set_takes_down_only_its_own_pins_and_then_makes_room_for_the_rest() -> void:
	var cycle := floor_rig.cycles[2]
	var deck := cycle.deck
	var wanted := (1 << 6) | (1 << 9)
	cycle.set_pattern(wanted)
	var down := 0
	while cycle.running:
		await wait_physics_frames(1)
		if cycle.view.driver.is_active(TABLE, &"lower_to_set"):
			down |= deck.loaded_mask()
			assert_eq(_parked(deck) & ~wanted, FULL & ~wanted, "the other eight are in their slots")
	assert_eq(down, wanted)
	assert_eq(deck.standing_mask(), wanted)
	# Twenty pins are in the machine now. Ten go into the table and ten wait above it.
	assert_true(await wait_until(func() -> bool: return deck.loaded_mask() == FULL and _parked(deck) == FULL, 60.0),
		"every returning pin finds a place: %d in the table, %d above, %d on the way" % [deck.loaded_count(), _count(_parked(deck)), deck.pins_on_path()])
	assert_eq(lane.displayed_code(3), "")


func _count(mask: int) -> int:
	return range(1, 11).filter(func(spot: int) -> bool: return (mask & (1 << (spot - 1))) != 0).size()


func test_the_table_waits_for_a_pin_that_is_still_falling_even_if_the_set_leaves_it_out() -> void:
	# All ten slots let go. This set needs nine of the pins, and a board holds up the tenth below its slot.
	var cycle := floor_rig.cycles[1]
	var deck := cycle.deck
	var wanted := FULL & ~(1 << 7)
	var late := deck.next_pin(8)
	var board := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.10, 0.02, 0.30)
	shape.shape = box
	board.add_child(shape)
	board.collision_layer = PhysicsLayers.PIN_CONTACT
	board.collision_mask = PhysicsLayers.PINS
	floor_rig.add_child(board)
	board.global_position = late.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5) + Vector3.DOWN * 0.13
	_strike(deck)
	deck.receive_rack()
	cycle.set_pattern(wanted)
	var left_early := false
	for tick: int in 120 * 8:
		await wait_physics_frames(1)
		left_early = left_early or cycle.view.driver.is_active(TABLE, &"lower_to_set")
	assert_eq(deck.loaded_mask(), wanted, "nine are in the table")
	assert_false(left_early, "the tenth is still on its way")
	board.free()
	assert_true(await wait_until(cycle.is_ready, 10.0))
	assert_eq(deck.standing_mask(), wanted)
	assert_same(deck.holder_pin(8), late, "it rode down and up again in its holder")
	assert_eq(lane.displayed_code(2), "")


func test_manual_timing_starts_the_load_deadline_when_the_table_asks_for_the_rack() -> void:
	var cycle := floor_rig.cycles[1]
	var machine := lane.machine(2)
	machine.monitors.manual_timing = true
	cycle.run_cycle(FULL)
	var asked := false
	var asked_before_sweep := false
	while cycle.running:
		await wait_physics_frames(1)
		var requested := range(1, 11).any(func(spot: int) -> bool: return machine.monitors.load_requested(spot))
		asked = asked or requested
		if cycle.view.driver.is_active(NexgenCycle.SWEEP, &"lower_guard"):
			asked_before_sweep = asked_before_sweep or requested
	assert_true(asked)
	assert_false(asked_before_sweep)
	assert_eq(cycle.deck.standing_mask(), FULL)
	assert_eq(machine.displayed_code(), "")
	for spot: int in range(1, 11):
		assert_false(machine.monitors.load_requested(spot), "an emptied holder starts no deadline while its next pin waits")
		assert_false(machine.sensors.position_closed(NexgenCycle.holder(spot)))


func test_a_waiting_pin_taken_by_hand_is_replaced_by_the_next_pin_that_comes_round() -> void:
	var cycle := floor_rig.cycles[3]
	var deck := cycle.deck
	var taken: Pin = null
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot == 6:
			taken = pin
	assert_not_null(taken)
	deck.take_carried_pin(taken)
	taken.global_position += Vector3.UP * 3.0
	await wait_physics_frames(2)
	assert_eq(_parked(deck), FULL & ~(1 << 5))
	assert_eq(deck.loaded_mask(), 0)
	assert_false(deck.rack_ready(), "no pin stands by, the spares go round")
	cycle.run_cycle(FULL)
	var dropped_early := false
	var ticks := 0
	while cycle.running and ticks < 120 * 38:
		await wait_physics_frames(1)
		ticks += 1
		dropped_early = dropped_early or (deck.loaded_mask() != 0 and deck.next_pin(6) == null)
	assert_true(cycle.is_ready(), "a pin reaches slot 06 before the load deadline")
	assert_false(dropped_early, "the other nine wait for it, and the ten drop together")
	assert_eq(deck.standing_mask(), FULL)
	assert_eq(lane.displayed_code(4), "")


func test_a_pin_on_its_way_keeps_the_side_its_own_strike_chose() -> void:
	var deck := floor_rig.deck
	var pin := deck.pins.back() as Pin
	for spot: int in [8, 9]:
		TestPhysicsWorld.open_slot(deck, spot)
	await wait_physics_frames(60)
	TestPhysicsWorld.roll_off(deck, pin)
	assert_true(await wait_until(func() -> bool: return deck._on_path.get(pin, {}).get("pulsed_shark", false), 2.0))
	var side := deck.transfers.next_side
	for ready: int in [side, -side]:
		# The next strike turns the guide for the pin behind this one.
		deck.transfers.next_side = ready
		assert_eq(deck.transfers.room(side), 0, "this pin takes the open slot on its side")
		assert_eq(deck.transfers.room(-side), 1)
	var spot := 8 if side < 0 else 9
	assert_true(await wait_until(func() -> bool: return deck.next_pin(spot) == pin, 4.0))


func test_the_guide_sends_the_last_returning_pin_to_the_side_with_room() -> void:
	# One slot is open. Whatever the guide had ready, the next pin belongs on that side.
	for i: int in 4:
		var cycle := floor_rig.cycles[i]
		TestPhysicsWorld.open_slot(cycle.deck, 4 if i < 2 else 10)
		cycle.view.shark._right = i < 2
	await wait_physics_frames(90)
	for i: int in 4:
		var guide := floor_rig.cycles[i].view.shark
		assert_eq(guide._right, i >= 2, "lane %02d" % (i + 1))
		assert_almost_eq(guide.fin_angle_deg(), 24.0 if i >= 2 else 0.0, 1.0, "the blade has turned there")


func test_the_guide_serves_the_side_of_an_empty_holder_first() -> void:
	# Both sides have an open slot. The load deadline runs for the left holder on two lanes and for
	# the right one on the others, and the pattern has the same side ready on all four.
	var riders: Array[Pin] = []
	for cycle: PinsetterCycle in floor_rig.cycles:
		for spot: int in [8, 9]:
			TestPhysicsWorld.open_slot(cycle.deck, spot)
		riders.append(cycle.deck.pins.back())
	await wait_physics_frames(60)
	for i: int in 4:
		var deck := floor_rig.cycles[i].deck
		deck.request_load(8 if i < 2 else 9)
		assert_eq(deck.transfers.wanted(-1), i < 2)
		assert_eq(deck.transfers.wanted(1), i >= 2)
		TestPhysicsWorld.roll_off(deck, riders[i])
	for i: int in 4:
		var deck := floor_rig.cycles[i].deck
		var spot := 8 if i < 2 else 9
		assert_true(await wait_until(func() -> bool: return deck.holder_pin(spot) == riders[i], 6.0), "lane %02d" % (i + 1))
		assert_false(deck.transfers.wanted(-1) or deck.transfers.wanted(1))


func test_a_jammed_side_does_not_draw_all_the_extra_pins() -> void:
	# The machine waits for slot 7. A pin on that side is bound for it, or stuck before it, and every
	# other slot is taken. The pins behind it find no slot, so the pattern shares them.
	var cycle := floor_rig.cycles[1]
	var deck := cycle.deck
	var pin := deck.pins.back() as Pin
	TestPhysicsWorld.open_slot(deck, 7)
	await wait_physics_frames(60)
	deck.request_load(7)
	TestPhysicsWorld.ride(deck, pin, -1)
	await wait_physics_frames(2)
	assert_true(deck.transfers.wanted(-1))
	assert_eq([deck.transfers.room(-1), deck.transfers.room(1)], [0, 0])
	var sim := lane.machine(2)
	var to_the_right := 0
	for i: int in 5:
		var right := cycle.view.shark._choose(sim)
		assert_eq(right, sim.shark_right())
		to_the_right += int(right)
		lane.machine_input(2, &"pin_count_pulsed")
	assert_eq(to_the_right, 2, "L R L L R (OSM 1-14)")
