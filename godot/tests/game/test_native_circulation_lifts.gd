extends GutTest
## Run the four machines and real STOP/RUN controls in a fresh physics
## space, like benchmark_pit. A recycled Jolt body order can produce a
## different sweep scatter and a two-pin jam before we test the restart.
## test_natural_shark_pinch covers that contact and its recovery.
var previous: Array


func before_each() -> void:
	previous = [Config.game_mode, Config.rng_seed]
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.rng_seed = 779
	ComponentRegistry.clear()


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous[0])
	Config.rng_seed = previous[1]


func test_four_driven_lifts_exchange_racks_and_resume_the_same_loads() -> void:
	var controls := OperatorControls.new()
	add_child_autofree(controls)
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	var lanes := hall.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 779)
	await wait_physics_frames(3)
	lanes.clock_running = true
	for number: int in range(1, 5):
		assert_eq(hall.request_set(number), "")
	var hold := lanes.machine_view(3).elevator
	var moving := lanes.machine_view(4).elevator
	var deck := lanes.machine_view(3).deck
	var loaded: Pin
	var tray := 0
	# Stop on a loaded upward flight. A missed scoop can delay that
	# contact by several pitches, even with the same rack and drive.
	var revolution := ceili(hold._shovels.size() * ElevatorDrive.PULSE_INTERVAL_S * Engine.physics_ticks_per_second)
	for tick: int in revolution:
		await get_tree().physics_frame
		for pin: Pin in deck._on_path:
			var entry: Dictionary = deck._on_path[pin]
			if entry.get("tray", 0) > 0 and entry.get("lift_s", 0.0) > 0.24 and deck.intake._support(pin) == entry.tray:
				loaded = pin
				tray = entry.tray
				break
		if loaded != null:
			break
	assert_not_null(loaded, "the stopped flight must carry a real load")
	if loaded == null:
		return
	assert_eq(controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 3)), "")
	var before_stop := hold.advance
	var before_other := moving.advance
	await wait_physics_frames(135)
	assert_eq(hold.advance, before_stop)
	assert_false(loaded.freeze)
	assert_eq(deck.intake._support(loaded), tray, "the same pan still bears the original pin")
	assert_gt(moving.advance, before_other)
	assert_eq(controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, 3)), "")
	assert_true(lanes.request_restart(3))
	for tick: int in 4 * revolution:
		await get_tree().physics_frame
		if tick % 12:
			continue
		var complete := true
		for view: PinsetterView in hall.views:
			if not _next_rack_complete(view.deck) or view.shark.pins_passed < 8 or view.elevator.pulses_sent <= 14:
				complete = false
		if complete:
			break
	assert_true(deck.pins.has(loaded))
	assert_false(loaded.freeze)
	for number: int in range(1, 5):
		var view := lanes.machine_view(number)
		assert_eq(lanes.displayed_code(number), "", "lane %d" % number)
		assert_gt(view.elevator.pulses_sent, 14, "more than one elevator revolution")
		assert_gte(view.shark.pins_passed, 8, "replenish at least eight bows after two parked spares")
		assert_true(_next_rack_complete(view.deck), "ten pins wait above lane %d" % number)
		assert_eq(view.deck.standing_mask(), 1023)
		assert_eq(view.deck.pins.size(), 22)


func _next_rack_complete(deck: PinDeck) -> bool:
	return range(1, 11).all(func(spot: int) -> bool: return deck.next_pin(spot) != null)
