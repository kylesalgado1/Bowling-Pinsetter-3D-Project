extends GutTest
## End-to-end checks use the real shovels, controller clock, and pin contacts.
const LIFT := &"elevator.assembly"
const BRACKET := &"elevator.top_bracket"
const LID := &"elevator.rear_guard"
const GUIDE := &"shark.pin_count_switch"
const SCENE := "res://scenes/bowling_center/main.tscn"
var hall: BowlingCenter
var lane: LaneController
var deck: PinDeck
var rig: PinsetterView
var lift: ElevatorDrive


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	TestPhysicsWorld.renew(self)
	hall = (load(SCENE) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	rig = hall.lane.view
	deck = rig.deck
	lift = rig.elevator
	lane.clock_running = false


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_an_elevator_exercise_uses_one_responsive_pin_from_inventory(top: Variant = use_parameters([false, true])) -> void:
	var id := BRACKET if top else LIFT
	assert_true(lane.inject_variant("EJ", "pin_at_top_bracket" if top else "pin_at_bottom"))
	var caught := rig.stuck_object(id) as Pin
	assert_not_null(caught, "one of the circulating pins should resist the drive")
	if caught == null:
		return
	assert_true(deck.pins.has(caught))
	assert_false(caught.freeze)
	assert_eq(deck.loaded_count(), 10)
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.pins.size(), 22)
	assert_true(deck.shark_pins().is_empty())
	assert_eq(lane.sensor_reading(GUIDE), "open")
	await wait_physics_frames(100)
	var at := caught.global_transform * caught.center_of_mass
	if not top:
		# A shovel clamps the lower pin. A nudge is not enough to shift it.
		caught.apply_central_impulse(Vector3.RIGHT * 0.36)
		await wait_physics_frames(4)
		assert_lt((caught.global_transform * caught.center_of_mass).distance_to(at), 0.0005)
	caught.apply_central_impulse(Vector3.RIGHT * (0.36 if top else 1.5))
	await wait_physics_frames(4)
	var deflected := caught.global_transform * caught.center_of_mass
	assert_gt(deflected.x - at.x, 0.0005, "a real impulse moves a constrained pin")
	await wait_physics_frames(150)
	assert_lt((caught.global_transform * caught.center_of_mass).distance_to(at), 0.02)
	assert_false(lift.is_turning())
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	assert_same(rig.stuck_object(id), caught)
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	await wait_physics_frames(4)
	var restored := rig.stuck_object(id) as Pin
	assert_not_null(restored)
	if restored != null:
		assert_false(restored.freeze)
		assert_true(deck.pins.has(restored))
		assert_eq(deck.pins.size(), 22)
		assert_eq(lane.displayed_code(), "EJ")


## A fixture restrains a second pin across the lifting run. No injected
## condition, probability draw, scripted timeout or controller mutation.
func _load_against_cross_pin(foreign: bool = false) -> Pin:
	var at := lift.pin_center(lift.shovel_s(3))
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var pose := Transform3D(axis, at - axis.y * 0.1905)
	var load := deck.pins[0]
	var cross_pin := lane.machine_view(2).deck.free_distributor_pin() if foreign else deck.pins[1]
	cross_pin.release_at(pose.translated(Vector3.UP * 0.18))
	cross_pin.freeze = true
	load.release_at(pose, Pin.State.PATH)
	load.ride_shovel()
	deck._queue_pin(load)
	deck._on_path[load].tray = 3
	deck._on_path[load].lift_s = lift.shovel_s(3)
	await wait_physics_frames(2)
	lane.clock_running = true
	await wait_physics_frames(104)
	lane.clock_running = false
	lane.flush_clock()
	assert_false(load.freeze, "the trapped rider stays in Jolt")
	return cross_pin


func test_an_actual_blocked_shovel_stops_ec_and_recovers_after_release() -> void:
	var blocker := await _load_against_cross_pin()
	assert_false(lift.is_turning(), "an obstructed shovel cannot keep pulsing EC")
	assert_same(rig.stuck_object(LIFT), blocker)
	var start := lift.advance
	var deadline := 6000 - lane.sim.monitors.elapsed_ms("EJ")
	lane.advance_clock((deadline - 1) / 1000.0)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.sensor_reading(GUIDE), "open")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(lift.advance, start)
	assert_eq(lane.machine_state(2), &"running")
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ", "restart cannot remove a trapped body")
	blocker.release_at(deck.spots[2])
	await wait_physics_frames(3)
	assert_null(rig.stuck_object(LIFT))
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	lane.advance_clock(7.0)
	assert_gt(lift.advance, start)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"passed")


func test_transient_resistance_releases_before_the_ec_deadline() -> void:
	var blocker := await _load_against_cross_pin()
	assert_false(lift.is_turning())
	blocker.release_at(deck.spots[2])
	await wait_physics_frames(3)
	assert_true(lift.is_turning())
	lane.advance_clock(7.0)
	assert_eq(lane.displayed_code(), "")
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	assert_true(lift.is_turning())
	assert_null(rig.stuck_object(LIFT))


func test_a_pin_in_the_band_corner_does_not_stop_empty_shovels(held: Variant = use_parameters([true, false])) -> void:
	var mid := Vector3.UP * (Pin.HEIGHT_M * 0.5)
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var slot := deck._band_slot(0)
	var hand := HandGrab.find(get_tree())
	hand.set_physics_process(false)
	var blocker := deck.free_distributor_pin()
	# In the middle of the opening, clear of the low flares at the sides.
	var grip := Transform3D(axis, slot + Vector3(deck._center_x - slot.x, 0.012, -0.136))
	# The hand blocks the approach. A restrained loose pin in the
	# opposite corner leaves the approach open but blocks centering.
	if held:
		hand.take_pin(blocker)
		TestPhysicsWorld.stage_grip(hand, grip)
	else:
		deck.take_carried_pin(blocker)
		# Crown outwards and in front of the low flare on that side.
		var across := Basis(Vector3.BACK, -PI * 0.5)
		var other := deck._band_slot(1) + Vector3(-0.10, 0.012, -0.10)
		blocker.release_at(Transform3D(across, other - across * mid), Pin.State.PIT)
		blocker.freeze = true
	lift.advance = fposmod(0.002 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	var load := deck.pins[0]
	# Begin inside the straight guide, upstream of the loose intake.
	var approach := slot + Vector3.BACK * PinDeck.BAND_PITCH_M
	load.spot = 0
	load.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	load.place(Transform3D(axis, approach - axis * mid))
	deck._queue_pin(load, 0)
	deck._on_path[load].band_axis = axis
	deck._on_path[load].pickup = true
	assert_true(deck._on_path.has(load))
	lane.clock_running = true
	# Hold this grip against gravity and any contacts for the duration
	# of the obstruction. Moving the command still leaves Jolt in charge.
	var command: Array[Transform3D] = [grip]
	var support := func() -> void: hand._update_grip(command[0])
	if held:
		get_tree().physics_frame.connect(support)
	for tick: int in 60:
		await get_tree().physics_frame
		if load.is_free():
			break
	assert_false(load.freeze, "the compressed pin can roll free of the guide")
	assert_true(blocker.contacts_at(blocker.global_transform, PhysicsLayers.WORLD).is_empty())
	assert_null(deck.elevator_contact.blocking_body())
	# Sample both halves of a seven-second obstruction, past the EC deadline.
	for interval: int in 2:
		var before := lift.pulses_sent
		await wait_physics_frames(420)
		assert_gt(lift.pulses_sent, before)
		assert_true(lift.is_turning())
		assert_eq(lane.displayed_code(), "")
		assert_eq(blocker.state, Pin.State.HELD if held else Pin.State.PIT)
		assert_lt(load.to_global(mid).y, slot.y + 0.05)
	if held:
		assert_same(hand.held, blocker)
		command[0] = Transform3D(axis, slot + Vector3(0.0, 0.60, 0.5))
	else:
		blocker.release_at(deck.spots[1])
	await wait_physics_frames(540)
	if held:
		get_tree().physics_frame.disconnect(support)
	assert_gt(load.to_global(mid).y, slot.y + 0.10)
	assert_true(deck._on_path.get(load, {}).has("lift_s"), "the same pin rides a later shovel")
	assert_eq(lane.displayed_code(), "")


func test_a_real_loose_pin_pinched_at_the_upper_bracket_can_trip_an_empty_lift() -> void:
	# Shovel 07 and the top bracket form a narrow throat. With the chain
	# mounted lower (ElevatorDrive.DROP_M) a pin is pinched only while the
	# shovel still lifts it. Both positions were found by trial.
	lift.advance = 0.069
	lift._pose_chain()
	await wait_physics_frames(2)
	var body := deck.free_distributor_pin()
	var bracket := rig.bounds_of(BRACKET)
	var at := Vector3(bracket.get_center().x, bracket.position.y - 0.062, bracket.position.z + 0.014)
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var pose := Transform3D(axis, at - axis.y * 0.1905)
	body.hold()
	body.shark_return = true
	assert_true(body.contacts_at(pose, Pin.FREE_MASK).is_empty(), "the pin starts clear of the throat")
	body.release_at(pose)
	lane.clock_running = true
	await wait_physics_frames(60)
	lane.clock_running = false
	lane.flush_clock()
	var pulses := lift.pulses_sent
	assert_same(rig.stuck_object(BRACKET), body)
	assert_false(body.freeze)
	assert_true(deck.shark_pins().is_empty())
	assert_false(lift.is_turning())
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	body.release_at(deck.spots[2].translated(Vector3.UP * 0.8))
	await wait_physics_frames(3)
	assert_null(rig.stuck_object(BRACKET))
	assert_eq(hall.controls.operate(OperatorControls.SET_PINS), "")
	lane.advance_clock(7.0)
	assert_gt(lift.pulses_sent, pulses)
	assert_eq(lane.displayed_code(), "")


func test_first_five_seconds_allow_a_practice_pull_without_a_phantom_incident() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 875, "EJ", true), "")
	lane.advance_clock(3.0)
	var pin := rig.stuck_object(LIFT) as Pin
	var hand := HandGrab.find(get_tree())
	var removal := deck.elevator_contact.take_pin(pin, &"", hand)
	assert_same(hand.held, pin)
	assert_true(removal.validated, removal.reason)
	assert_null(rig.stuck_object(LIFT))
	lane.advance_clock(7.0)
	assert_eq(lane.displayed_code(), "")
	assert_true(lift.is_turning())
	assert_true(lane.sim.faults.active_faults.is_empty())


func _remove_lid(level: StringName, take_pin: bool) -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, level, 908, "EJ", true), "")
	lane.clock_running = false
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(hall.controls.operate(OperatorControls.MECHANIC_STOP), "")
	assert_true(lane.interact(LID, &"remove").validated)
	await wait_physics_frames(68)
	if take_pin:
		var body := rig.stuck_object(LIFT) as Pin
		var hand := HandGrab.find(get_tree())
		var removal := deck.elevator_contact.take_pin(body, &"", hand)
		assert_true(removal.validated, removal.reason)
		assert_same(hand.held, body)
		assert_null(rig.stuck_object(LIFT))
		assert_eq(lane.physical_field(LIFT, &"obstruction"), "none")
		assert_eq(lane.physical_field(BRACKET, &"obstruction"), "none")
		# Out through the open back. In the hand alone it still holds the shovel.
		TestPhysicsWorld.stage_grip(hand, Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3(0.19, 0.3, -21.0)))
		await wait_physics_frames(30)
	assert_eq(hall.controls.operate(OperatorControls.MECHANIC_STOP), "")
	assert_false(lift.is_turning())


func test_lid_off_is_not_a_second_ej(key: Variant = use_parameters([OperatorControls.SET_PINS, OperatorControls.RESET])) -> void:
	await _remove_lid(&"intermediate", true)
	var before := lane.safety_skips()
	watch_signals(EventBus)
	assert_eq(hall.controls.operate(key), "")
	assert_eq(lane.displayed_code(), "")
	assert_true(lift.is_turning())
	assert_eq(lane.safety_skips(), before + 1)
	assert_eq(lane.physical_field(LID, &"connection_status"), "disconnected")
	lane.advance_clock(8.0)
	assert_gt(lift.pulses_sent, 1)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_false(lane.is_case_open())
	assert_signal_not_emitted(EventBus, "fault_raised")
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	assert_eq(lane.displayed_code(), "")
	assert_true(lane.interact(LID, &"reinstall").validated, "a guard stays attachable after the original stop closes")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.physical_field(LID, &"connection_status"), "connected")


func test_lid_off_does_not_hide_an_actual_stall() -> void:
	await _remove_lid(&"beginner", false)
	var pin := rig.stuck_object(LIFT) as Pin
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	lane.advance_clock(5.999)
	assert_eq(lane.displayed_code(), "")
	assert_false(lift.is_turning())
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EJ")
	assert_same(rig.stuck_object(LIFT), pin)
	assert_true(lane.interact(LIFT, &"clear_obstruction").validated)
	assert_true(lane.interact(LID, &"reinstall").validated)


func test_same_pin_returns_from_the_ej_grip_to_the_band_after_a_stop() -> void:
	await _remove_lid(&"beginner", true)
	TestPhysicsWorld.clear_band(hall.lane)
	TestPhysicsWorld.open_slot(deck, 1)
	var hand := HandGrab.find(get_tree())
	var pin := hand.held as Pin
	# Put the grip just above the stopped band. From the release onward
	# the ordinary physics loop owns the pin and the EC clock.
	var at := Vector3(-0.03, -0.15, -19.65)
	TestPhysicsWorld.stage_grip(hand, Transform3D(Basis(Vector3.UP, 0.22) * Basis(Vector3.BACK, PI / 2.0), at))
	hand._pulling_pin = true
	assert_true(hand.drop(), hand.last_refusal)
	assert_false(hand.is_holding())
	# The guard goes back on first. Without it the raised shutter can catch the pin.
	assert_true(lane.interact(LID, &"reinstall").validated)
	await wait_physics_frames(90)
	assert_true(pin.is_free())
	assert_false(lift.is_turning())
	assert_true(lane.request_restart(1))
	lane.clock_running = true
	var passed_lift := false
	# Now and then a pin leaves the shark on the other side. That one comes round once more.
	for tick: int in 7200:
		await get_tree().physics_frame
		if pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y > 0.80:
			passed_lift = true
		if pin.spot > 0 or lane.displayed_code() != "":
			break
	assert_true(passed_lift)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 1, "the belts bring it to the only open slot")
	assert_gt(lift.pulses_sent, 1)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)


func test_expert_reports_a_missing_lid_separately() -> void:
	await _remove_lid(&"beginner", true)
	assert_eq(hall.session.set_level(&"expert"), "")
	watch_signals(EventBus)
	assert_string_contains(hall.controls.operate(OperatorControls.SET_PINS), "guard")
	assert_string_contains(MechanicUiText.machine_status(lane, 1), "guard")
	assert_false(lift.is_turning())
	assert_signal_not_emitted(EventBus, "fault_raised")
	assert_ne(lane.verification_status(), &"failed")


func test_no_phantom_jam_when_every_spare_pin_is_elsewhere() -> void:
	for i: int in 2:
		var spare := deck.free_distributor_pin()
		deck.take_carried_pin(spare)
		spare.release_at(Transform3D(Basis.IDENTITY, Vector3(0.1 + 0.3 * i, 0.4, -10.0)))
	assert_null(deck.free_distributor_pin())
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	await wait_physics_frames(4)
	assert_null(rig.stuck_object(LIFT))
	assert_eq(lane.physical_field(LIFT, &"obstruction"), "none")
	lane.advance_clock(8.0)
	assert_gt(lift.pulses_sent, 1)
	assert_eq(lane.displayed_code(), "")
	assert_eq(deck.pins.size(), 22)


func test_a_hand_return_has_no_position_jump_at_either_end_of_the_band() -> void:
	lane.clock_running = true
	var body := deck.free_distributor_pin()
	var axis := Basis(Vector3.UP, 0.22) * Basis(Vector3.BACK, PI * 0.5)
	body.hold()
	body.shark_return = true
	var at := deck._band_slot(0) + Vector3(0.19, 0.11, 0.5)
	var mid := Vector3.UP * 0.1905
	body.release_at(Transform3D(axis, at - axis * mid))
	var start_y := at.y
	var most := 0.0
	var angle := 0.0
	var previous := body.global_basis
	var rolling := false
	# Include the climb out of the lower bend after ramp pickup.
	for tick: int in 830:
		await get_tree().physics_frame
		if tick == 709 and deck._pickup != null:
			assert_true(deck._on_path.get(body, {}).has("lift_s"))
		var next := body.global_transform * mid
		most = maxf(most, at.distance_to(next))
		angle = maxf(angle, body.global_basis.y.angle_to(previous.y))
		if not body.freeze and next.z < -19.59 and body.linear_velocity.z < -0.08:
			rolling = true
		previous = body.global_basis
		at = next
		if at.y > start_y + 0.2:
			break
	assert_true(rolling, "powered traction accelerates a free rigid body")
	assert_lt(most, 0.025, "no jumps on belt intake, alignment or pickup")
	assert_lt(angle, 0.16, "the turn into the queue cannot snap")
	assert_gt(at.y, start_y + 0.2, "this same pin travels up the lift")
	assert_eq(lane.displayed_code(), "")


func test_foreign_pin_stalls_only_the_drive_it_touches_and_keeps_its_owner() -> void:
	var foreign := await _load_against_cross_pin(true)
	assert_false(lift.is_turning())
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(lane.displayed_code(2), "")
	assert_true(lane.machine_view(2).deck.pins.has(foreign))
	assert_false(deck.pins.has(foreign))
	assert_same(rig.stuck_object(LIFT), foreign)
	foreign.release_at(lane.machine_view(2).deck.spots[1].translated(Vector3.UP * 0.9))
	await wait_physics_frames(3)
	assert_null(rig.stuck_object(LIFT))
	assert_eq(hall.controls.operate(OperatorControls.RESET), "")
	lane.advance_clock(6.0)
	assert_true(lift.is_turning())


func test_a_pin_knocked_up_out_of_the_lower_flight_releases_the_chain() -> void:
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	var caught := rig.stuck_object(LIFT) as Pin
	await wait_physics_frames(45)
	# Move it clear of the lower gear to an open gap in the lifting
	# run, not into a second pinch between a flight and the frame.
	caught.global_position += Vector3(0.0, 0.68, 0.132)
	await wait_physics_frames(2)
	assert_null(rig.stuck_object(LIFT))
	assert_true(lift.is_turning())
	assert_false(caught.freeze)
	assert_true(caught.is_free())


func test_rack_pin_falling_during_ej_keeps_its_momentum_on_the_stopped_band() -> void:
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	var pin := deck.pins[1]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var at := Vector3(0.34, -0.19, -19.62)
	var pose := Transform3D(axis, at - axis.y * 0.1905)
	pin.release_at(pose)
	pin.linear_velocity = Vector3(0.0, -0.55, -0.32)
	deck._collect_pit_pins()
	assert_false(pin.freeze)
	assert_eq(pin.state, Pin.State.PIT)
	assert_eq(pin.global_transform, pose)
	assert_lt(pin.linear_velocity.y, -0.5)
	await wait_physics_frames(30)
	assert_lt(pin.to_global(Vector3.UP * 0.1905).y, at.y)
	assert_false(pin.freeze)
