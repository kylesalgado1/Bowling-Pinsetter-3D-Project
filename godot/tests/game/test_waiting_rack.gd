extends GutTest
## The next ten wait on the distributor's bows. They drop into the table only when its next stroke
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


## Lowest height of any pin that belongs to a waiting or loaded rack, while the table is moving.
func _lowest_waiting(deck: PinDeck) -> float:
	var lowest := INF
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.HOLDER or (pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0):
			lowest = minf(lowest, pin.global_position.y)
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
	assert_gt(lowest, PinDeck.BELT_TOP - 0.02, "no waiting pin left its bow while the table was away")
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
						lowest = minf(lowest, pin.global_position.y)
		if not busy:
			break
	assert_gt(lowest, PinDeck.BELT_TOP - 0.02)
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
			assert_eq(_parked(deck) & ~wanted, FULL & ~wanted, "the other eight are on their bows")
	assert_eq(down, wanted)
	assert_eq(deck.standing_mask(), wanted)
	# Twenty pins are in the machine now. Ten go into the table and ten wait above it.
	assert_true(await wait_until(func() -> bool: return deck.loaded_mask() == FULL and _parked(deck) == FULL, 60.0),
		"every returning pin finds a place: %d in the table, %d above, %d on the way" % [deck.loaded_count(), _count(_parked(deck)), deck.pins_on_path()])
	assert_eq(lane.displayed_code(3), "")


func _count(mask: int) -> int:
	return range(1, 11).filter(func(spot: int) -> bool: return (mask & (1 << (spot - 1))) != 0).size()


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


func test_a_waiting_pin_taken_by_hand_is_replaced_during_the_next_sweep() -> void:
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
	assert_true(deck.rack_ready(), "the spare on that side stands by for the open bow")
	cycle.run_cycle(FULL)
	assert_true(await wait_until(cycle.is_ready, 12.0), "the spare reaches bow 06 in time for the set")
	assert_eq(deck.standing_mask(), FULL)
	assert_eq(lane.displayed_code(4), "")


func test_the_guide_sends_the_last_returning_pin_to_the_side_with_room() -> void:
	# One spare is missing. Whatever the guide had ready, the next pin belongs on that side.
	for i: int in 4:
		var cycle := floor_rig.cycles[i]
		var deck := cycle.deck
		var side := -1 if i < 2 else 1
		var spare: Pin = deck.pins.filter(func(pin: Pin) -> bool:
			return deck.transfers.branches[0 if side < 0 else 1].waits(pin))[0]
		deck.take_carried_pin(spare)
		spare.global_position += Vector3.UP * 3.0
		cycle.view.shark._right = side < 0
	await wait_physics_frames(90)
	for i: int in 4:
		var guide := floor_rig.cycles[i].view.shark
		assert_eq(guide._right, i >= 2, "lane %02d" % (i + 1))
		assert_almost_eq(guide.fin_angle_deg(), 24.0 if i >= 2 else 0.0, 1.0, "the blade has turned there")
