extends GutTest
## Use mounted parts and the same command path as the Field Service menu.
const Station := preload("res://scripts/interaction/field_station.gd")
const Circuit := Station.Circuit
const Meter := Station.Meter
var hall: BowlingCenter
var lane: LaneController
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"expert", 449), "")
	TestPhysicsWorld.load_tables(hall.lane)
	lane = hall.lane.controller
	lane.clock_running = false
	lane.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 449)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _apply(n: int, id: StringName, action: String) -> void:
	lane.machine_input(n, Circuit.EVENT, {"id": String(id), "action": action})
	assert_eq(lane.machine(n).last_event_error, "", action)


func _take(number: int, spot: int) -> Pin:
	var deck := lane.machine_view(number).deck
	var pin := deck.holder_pin(spot)
	deck.take_carried_pin(pin)
	pin.global_position += Vector3.UP * 3.0
	return pin


func _control(n: int, action: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(action, n)), "")


func test_local_service_switch_and_coil_have_distinct_meters_and_live_interlocks() -> void:
	var hands := InteractionSystem.find(get_tree())
	var player := PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var contact := NexgenCycle.holder(6)
	var coil: StringName = Circuit.HOLDER_COILS[5]
	var view := lane.machine_view(4)
	var mounted := view.part_id(coil)
	assert_true(hands.select(mounted))
	player.global_position += ComponentRegistry.world_aabb(mounted).get_center() - player.eye.global_position + Vector3.BACK * 0.25
	var station := Station.new(hands, mounted)
	assert_eq(station.number, 4)
	assert_eq(station.id, coil)
	assert_eq(station.access(), "")
	assert_ne(station.apply("unplug"), "", "isolate this lane first")
	_control(4, OperatorControls.STOP_RUN)
	var meter := station.meter
	meter.sample(lane, 4, coil)
	assert_eq(meter.fuse, "CPU F2")
	assert_eq(meter.reading(Meter.OHMS, Meter.DEVICE, Meter.COMMON), "26.00 Ω")
	meter.sample(lane, 4, contact)
	assert_eq(meter.reading(Meter.CONTINUITY, Meter.DEVICE, Meter.COMMON), "CLOSED")
	assert_eq(station.apply("unplug"), "")
	assert_true(view.code_visuals.connector(coil).detached)
	assert_false(view.code_visuals.connector(contact).detached)
	assert_false(lane.machine_view(3).code_visuals.connector(coil).detached)
	meter.sample(lane, 4, coil)
	assert_eq(meter.reading(Meter.CONTINUITY, Meter.LEAD, Meter.DEVICE), "OL")
	assert_eq(station.apply("connect"), "")
	assert_false(view.code_visuals.connector(coil).detached)
	assert_true(view.code_visuals.connector(coil).plug.is_visible_in_tree())
	assert_eq(lane.machine_state(3), &"running")


func test_two_load_failures_produce_the_same_watchdog_with_different_physical_evidence() -> void:
	var contact := NexgenCycle.holder(7)
	var coil: StringName = Circuit.HOLDER_COILS[6]
	_apply(1, contact, "damage")
	_apply(2, coil, "open_coil")
	for n: int in [1, 2]:
		# Each bow keeps its pin until the holder below it is ready (OSM 1-15).
		var deck := lane.machine_view(n).deck
		deck._park_in_distributor(deck.free_distributor_pin(), 7)
		_take(n, 7)
	assert_true(await wait_until(func() -> bool: return lane.machine_view(1).deck.holder_pin(7) != null,
		3.0, "mechanical seating despite a broken contact lead"))
	assert_not_null(lane.machine_view(1).deck.holder_pin(7))
	assert_null(lane.machine_view(2).deck.holder_pin(7))
	var meter := Meter.new()
	meter.sample(lane, 2, coil)
	assert_eq(meter.reading(Meter.VOLTS, Meter.DEVICE, Meter.COMMON), "26.00 V DC")
	for n: int in [1, 2]:
		assert_eq(lane.sensor_reading(contact, n), "open")
		assert_true(lane.machine(n).monitors.load_requested(7))
		assert_eq(lane.machine(n).sensors.bare_contact(contact), n == 1)
	for step: int in 8:
		lane.pair.advance_time_ms(5000)
		for n: int in [1, 2]:
			lane.machine_input(n, &"elevator_pulsed")
	assert_eq(lane.displayed_code(1), "07")
	assert_eq(lane.displayed_code(2), "07")
	assert_eq(lane.displayed_code(3), "")
	_control(1, OperatorControls.STOP_RUN)
	for action: String in ["unplug", "new_wire", "connect"]:
		_apply(1, contact, action)
	assert_eq(lane.sensor_reading(contact, 1), "closed")
	assert_eq(lane.sensor_reading(contact, 2), "open")
	_control(2, OperatorControls.STOP_RUN)
	_apply(2, coil, "new_fuse")
	meter.sample(lane, 2, coil)
	assert_eq(meter.reading(Meter.OHMS, Meter.DEVICE, Meter.COMMON), "OL")
	for action: String in ["unplug", "remove", "replace", "connect"]:
		_apply(2, coil, action)
	_control(2, OperatorControls.STOP_RUN)
	_control(2, OperatorControls.RESET)
	assert_true(await wait_until(func() -> bool: return lane.machine_view(2).deck.holder_pin(7) != null,
		3.0, "repaired coil admits a physical pin"))
	assert_not_null(lane.machine_view(2).deck.holder_pin(7))
	assert_eq(lane.sensor_reading(contact, 2), "closed")
	assert_eq(lane.verification_status(2), &"passed")


func test_shorted_coil_needs_a_physical_command_then_trips_its_own_lane_group() -> void:
	var id: StringName = Circuit.HOLDER_COILS[1]
	_apply(3, id, "short_coil")
	var circuit := lane.machine(3).service
	assert_false(circuit.fuse_open(id))
	_take(3, 2)
	await wait_physics_frames(3)
	assert_true(circuit.fuse_open(Circuit.TONG))
	assert_true(circuit.fuse_open(Circuit.HOLDER_COILS[0]))
	assert_false(circuit.fuse_open(Circuit.HOLDER_COILS[3]))
	assert_false(lane.machine(4).service.fuse_open(Circuit.TONG))
	assert_null(lane.machine_view(3).deck.holder_pin(2))
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	assert_true(lane.machine(3).service.fuse_open(id))
	assert_null(lane.machine_view(3).deck.holder_pin(2))
	_control(3, OperatorControls.STOP_RUN)
	_apply(3, Circuit.TONG, "new_fuse")
	assert_false(lane.machine(3).service.fuse_open(id))
	assert_true(lane.machine(3).service.has_defect(id, "short_coil"))
	_apply(4, Circuit.SHARK, "blow")
	assert_true(lane.machine(4).service.fuse_open(Circuit.HOLDER_COILS[9]))
	assert_false(lane.machine(3).service.fuse_open(Circuit.HOLDER_COILS[9]))


func test_failed_release_returns_the_same_pin_to_the_holder() -> void:
	var coil: StringName = Circuit.HOLDER_COILS[7]
	var deck := lane.machine_view(1).deck
	var retained := deck.holder_pin(8)
	_apply(1, coil, "open_coil")
	assert_eq(hall.lane.request_set(1, true), "")
	assert_true(await wait_until(hall.lane.cycle.is_ready, 16.0))
	assert_same(deck.holder_pin(8), retained)
	assert_eq(retained.state, Pin.State.HOLDER)
	assert_eq(deck.standing_mask(), 1023 & ~(1 << 7))
	assert_eq(lane.sensor_reading(NexgenCycle.holder(8), 1), "closed")
	assert_false(deck.is_setting())
	assert_eq(deck.pins.size(), 22)


func test_stop_on_the_way_down_leaves_every_pin_hanging_in_its_holder() -> void:
	var deck := lane.machine_view(1).deck
	var rack: Array[Pin] = []
	for spot: int in range(1, 11):
		rack.append(deck.holder_pin(spot))
	assert_eq(hall.lane.request_set(1, true), "")
	# The holders are plumb from about 0.8 s, the soles land at 1 s.
	assert_true(await wait_until(func() -> bool: return deck.set_stroke_time() >= 0.84, 16.0))
	_control(1, OperatorControls.STOP_RUN)
	await wait_physics_frames(240)
	for spot: int in range(1, 11):
		assert_same(deck.holder_pin(spot), rack[spot - 1])
		assert_gt(rack[spot - 1].global_position.y, deck.deck_y + 0.01, "nothing but the pads carries it")
		# The arm pivots stand 299.5 mm above the sole, the pads a little lower. The widest ring of
		# the head must not reach them (pin_contour in assets/dimensions.json).
		assert_lt(0.2995 + rack[spot - 1].holder_slip(), Pin.HEAD_HEIGHT_M)
