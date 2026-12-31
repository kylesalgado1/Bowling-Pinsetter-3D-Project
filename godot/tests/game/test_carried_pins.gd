extends GutTest
## Grab real pins from the running path, parked stations and moving table.
const MAIN := "res://scenes/bowling_center/main.tscn"
const Overlap := preload("res://tests/game/pin_overlap.gd")
var center: BowlingCenter
var lane: LaneController
var player: PlayerController
var hand: HandGrab
var action: InteractionSystem
var deck: PinDeck


func before_each() -> void:
	ComponentRegistry.clear()
	center = (load(MAIN) as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 47), "")
	TestPhysicsWorld.load_tables(center.lane)
	lane = center.lane.controller
	lane.clock_running = false
	deck = center.lane.deck
	hand = HandGrab.find(get_tree())
	action = InteractionSystem.find(get_tree())
	player = PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_physics_frames(3)


func after_each() -> void:
	Input.action_release(&"interact")
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _center_of(pin: Pin) -> Vector3:
	return pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)


func _try_grab(pin: Pin) -> bool:
	var hit := {"collider": pin, "prop_id": &"pin", "position": _center_of(pin)}
	assert_eq(hand.refusal(hit), "")
	var result := hand.grab(hit)
	assert_eq(result, "")
	assert_eq(hand.held, pin)
	return hand.held == pin


## Each slot keeps its pin until the holder right below it is ready
## (OSM 1-15). Only a spare waiting in that slot replaces a pin taken by hand.
func _wait_in_slot(machine: PinDeck, spot: int) -> void:
	machine._park_in_distributor(machine.free_distributor_pin(), spot)


## The pulled pin is solid. From the approach it catches on the distributor,
## so crouch in front of the table. A crouched body does not quite fit there: the
## pin table pushes it back a little. Aim only once it has come to rest.
func _crouch_at_table(machine: PinDeck, spot: int) -> void:
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	assert_true(player.is_crouched())
	player.velocity = Vector3.ZERO
	player.global_position = machine.spots[spot].origin + Vector3(-0.04, 0.02, 1.1)
	await wait_physics_frames(60)
	var to_pin := _center_of(machine.holder_pin(spot)) - player.eye.global_position
	player.set_look(atan2(-to_pin.x, -to_pin.z), atan2(to_pin.y, Vector2(to_pin.x, to_pin.z).length()))
	await wait_physics_frames(4)


func _step_back(to: Vector3) -> void:
	Input.action_release(&"crouch")
	player.global_position = to


func test_e_grabs_the_pin_in_view_from_the_running_distributor(index: Variant = use_parameters([20, 21])) -> void:
	var pin := deck.pins[index]
	# One pin lies in slot 1, the other one in slot 7.
	deck._park_in_distributor(deck.pins[21], 7)
	# Between the two middle lanes, on the plates beside the running belts.
	player.global_position = Vector3(0.15, PinDeck.BELT_TOP + 0.13, -19.21)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	assert_true(player.is_on_floor())
	assert_between(player.global_position.y, PinDeck.BELT_TOP, PinDeck.BELT_TOP + 0.13, "the plates carry the mechanic")
	var to_pin := _center_of(pin) - player.eye.global_position
	player.set_look(atan2(-to_pin.x, -to_pin.z), atan2(to_pin.y, Vector2(to_pin.x, to_pin.z).length()))
	await wait_physics_frames(4)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	var prompt := str(hud.crosshair_view().prompt)
	assert_same(action.hovered_hit.get("collider"), pin, prompt)
	assert_string_contains(prompt, "Grab pin")
	assert_false("carrying" in prompt)
	var key := InputEventAction.new()
	key.action = &"interact"
	key.pressed = true
	Input.parse_input_event(key)
	await wait_process_frames(2)
	key.pressed = false
	Input.parse_input_event(key)
	await wait_physics_frames(52)
	assert_same(hand.held, pin, action.last_blocked_reason)
	assert_lt(_center_of(pin).distance_to(player.eye.global_position), 0.65)
	assert_eq(deck.pins_out_of_machine(), 1)
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.pins.size(), 22)
	assert_eq(lane.machine_state(), &"running")
	assert_true(hand.drop(), hand.last_refusal)
	assert_true(pin.is_free())
	assert_eq(pin.collision_mask, Pin.SERVICE_MASK)


## From slot 2 the solid pin brushes the tower's cross shaft, and a blocked
## grip can lag behind the player (RIGID_MACHINE.md). It must still come free.
## No document gives a time for that. The one second was chosen by trial.
func test_a_pin_in_slot_two_slips_past_the_cross_shaft_into_the_hand() -> void:
	var pin := deck.pins[21]
	assert_eq(pin.spot, 2)
	player.global_position = Vector3(0.15, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M, -19.15)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	var to_pin := _center_of(pin) - player.eye.global_position
	player.set_look(atan2(-to_pin.x, -to_pin.z), atan2(to_pin.y, Vector2(to_pin.x, to_pin.z).length()))
	await wait_physics_frames(4)
	if not _try_grab(pin):
		return
	assert_true(await wait_until(func() -> bool: return _center_of(pin).distance_to(player.eye.global_position) < 0.65,
		1.0, "reaches the hand"))
	assert_same(hand.held, pin)
	assert_eq(deck.pins_out_of_machine(), 1)
	assert_eq(deck.standing_mask(), 1023)


## The frame of the pin table spans the tower. Its middle bar is high enough to let this pin out.
func test_the_pin_in_the_middle_of_the_table_comes_out_below_the_frame() -> void:
	await _crouch_at_table(deck, 5)
	var pin := deck.holder_pin(5)
	if not _try_grab(pin):
		return
	assert_true(await wait_until(func() -> bool: return _center_of(pin).distance_to(player.eye.global_position) < 0.65,
		3.0, "reaches the hand"))
	assert_same(hand.held, pin)


func test_aiming_at_a_feed_pin_during_el_takes_that_pin_and_leaves_the_jam() -> void:
	deck.reset_all(1022)
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	lane.advance_clock(5.0)
	var jammed := deck.shark_pins()
	assert_eq(jammed.size(), 2)
	var pin := deck.free_distributor_pin()
	if pin == null:
		fail_test("the third pin should still be available")
		return
	var point := _center_of(jammed[0]) + Vector3.BACK * 0.24
	pin.place(Transform3D(Basis.IDENTITY, point - Vector3.UP * 0.5 * Pin.HEIGHT_M))
	player.global_position = point + Vector3.BACK * 0.65
	var hit := {"collider": pin, "prop_id": &"pin", "position": point}
	action.activate_by_player(hit)
	assert_eq(hand.held, pin, action.last_blocked_reason)
	assert_eq(deck.shark_pins(), jammed)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed")
	assert_eq(lane.displayed_code(), "EL")


func test_a_moving_pin_leaves_the_elevator_queue_immediately() -> void:
	var pin := deck.free_distributor_pin()
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(Basis(Vector3.BACK, PI / 2.0), deck._band_slot(0) + Vector3.RIGHT * Pin.HEIGHT_M * 0.5))
	deck._queue_pin(pin)
	deck.begin_delivery()
	if not _try_grab(pin):
		return
	assert_eq(deck.pins_on_path(), 0)
	assert_eq(pin.state, Pin.State.HELD)
	assert_eq(pin.spot, 0)
	await wait_physics_frames(35)
	assert_same(hand.held, pin)
	assert_eq(pin.state, Pin.State.HELD)
	assert_eq(deck.pins_on_path(), 0)
	assert_false(deck.reserve_shark_pins().has(pin), "an EL cannot take a pin back from the hand")
	assert_eq(deck.pins.size(), 22)


func test_taking_a_holder_pin_cancels_its_release_and_a_spare_refills_it() -> void:
	_wait_in_slot(deck, 7)
	await _crouch_at_table(deck, 7)
	var pin := deck.holder_pin(7)
	assert_true(deck.prepare_set(1 << 6).is_empty())
	if not _try_grab(pin):
		return
	assert_false(deck.is_setting())
	assert_null(deck.holder_pin(7))
	assert_eq(lane.sensor_reading(NexgenCycle.holder(7)), "open")
	assert_true(lane.machine(1).monitors.is_armed("07"))
	assert_eq(deck.prepare_set(1 << 6), PackedInt32Array([7]))
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(7) != null, 3.0, "replacement reaches holder 7"))
	assert_not_null(deck.holder_pin(7))
	assert_ne(deck.holder_pin(7), pin)
	assert_eq(lane.sensor_reading(NexgenCycle.holder(7)), "closed")
	assert_false(lane.machine(1).monitors.is_armed("07"))
	assert_same(hand.held, pin)
	assert_eq(deck.loaded_count(), 10)
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.pins.size(), 22)


## The two spares lie in slots 1 and 2 and cannot reach holder 7. The way out
## is in MAINTENANCE.md: put the pin back on the pit band, then press SET.
func test_an_emptied_holder_without_a_spare_above_waits_for_the_pin_and_set() -> void:
	var approach := player.global_position
	await _crouch_at_table(deck, 7)
	var pin := deck.holder_pin(7)
	if not _try_grab(pin):
		return
	await wait_physics_frames(120)
	for step: int in ControllerMonitors.LOAD_MS / 5000:
		assert_eq(lane.displayed_code(), "")
		lane.pair.advance_time_ms(5000)
		lane.machine_input(1, &"elevator_pulsed")
	assert_eq(lane.displayed_code(), "07")
	assert_null(deck.holder_pin(7))
	assert_eq(lane.machine_state(), &"stopped_fault")
	_step_back(approach)
	assert_true(hand.drop(), hand.last_refusal)
	var across := Basis(Vector3.BACK, PI * 0.5)
	pin.release_at(Transform3D(across, Vector3(0.0, -0.15, -19.65) - across.y * Pin.HEIGHT_M * 0.5))
	await wait_physics_frames(60)
	assert_eq(deck.pins_on_path(), 0, "a stopped band leaves it loose")
	lane.clock_running = true
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	var limit_s := ControllerMonitors.LOAD_MS / 1000.0
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(7) != null, limit_s, "a pin comes round to holder 7"))
	assert_eq(lane.sensor_reading(NexgenCycle.holder(7)), "closed")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(1), &"passed")
	assert_eq(deck.pins_out_of_machine(), 0)
	assert_eq(deck.pins.size(), 22)


func test_taking_a_gripped_pin_leaves_its_loaded_holder_and_score_alone() -> void:
	var original := deck.pins[3]
	var spare := deck.holder_pin(4)
	deck.grip_standing(1 << 3)
	assert_eq(original.state, Pin.State.GRIPPED)
	if not _try_grab(original):
		return
	assert_false(deck.has_gripped())
	assert_false(deck.is_setting())
	assert_eq(deck.holder_pin(4), spare)
	assert_false(lane.machine(1).monitors.is_armed("04"))
	assert_true(deck.prepare_set(1 << 3).is_empty())
	assert_true(deck._setting.has(spare))
	assert_false(deck._setting.has(original))
	assert_true(lane.deliveries.is_empty())


func test_the_distributor_waits_for_the_pulled_pin_to_clear_the_holder() -> void:
	_wait_in_slot(deck, 7)
	await _crouch_at_table(deck, 7)
	var pin := deck.holder_pin(7)
	hand.set_physics_process(false)
	if not _try_grab(pin):
		return
	await wait_physics_frames(4)
	# The drop itself takes longer than this. The bow opens at once.
	assert_true(deck.transfers._stations._bows[6].shut(), "the spare waits in its slot")
	assert_false(deck.transfers._stations._bows[6].opening)
	assert_null(deck.holder_pin(7), "a replacement must not overlap the pin being pulled")
	assert_true(lane.machine(1).monitors.is_armed("07"))
	hand.set_physics_process(true)
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(7) != null, 3.0, "pulled pin clears holder 7"))
	assert_not_null(deck.holder_pin(7))
	assert_ne(deck.holder_pin(7), pin)
	assert_same(hand.held, pin)


func test_a_pin_waiting_on_a_blocked_station_stays_in_hand_after_the_block_clears() -> void:
	deck._block_station(9)
	var waiting: Pin = deck._waiting_on_station[9]
	assert_ne(waiting.spot, 9)
	if not _try_grab(waiting):
		return
	assert_true(deck._blocked.has(9))
	assert_false(deck._waiting_on_station.has(9))
	deck._station_condition(&"distributor.pin_station.09", ComponentStore.FIELD_OBSTRUCTION, "none")
	# The next pin on the right side falls into the cleared slot (ADR 0007).
	var next := deck.free_distributor_pin()
	deck.take_carried_pin(next)
	await wait_physics_frames(60)
	TestPhysicsWorld.ride(deck, next, 1)
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(9) == next, 5.0, "a spare reaches cleared holder 9"))
	assert_eq(deck.loaded_count(), 10)
	assert_ne(deck.holder_pin(9), waiting)
	assert_eq(waiting.state, Pin.State.HELD)
	assert_same(hand.held, waiting)


func test_stopped_machine_and_second_pair_keep_their_own_inventory() -> void:
	lane.machine_input(4, &"stop_run_changed", {"run": false})
	var other := lane.machine_view(4).deck
	_wait_in_slot(other, 3)
	await _crouch_at_table(other, 3)
	var pin := other.holder_pin(3)
	if not _try_grab(pin):
		return
	await wait_physics_frames(5)
	assert_eq(other.loaded_count(), 9)
	assert_eq(other.pins_out_of_machine(), 1)
	assert_eq(deck.pins_out_of_machine(), 0)
	assert_eq(lane.sensor_reading(NexgenCycle.holder(3), 4), "open")
	assert_false(lane.machine(4).monitors.is_armed("03"))
	assert_false(lane.machine(3).monitors.is_armed("03"))
	lane.machine_input(4, &"stop_run_changed", {"run": true, "switch_only": true})
	assert_true(lane.request_restart(4))
	assert_true(await wait_until(func() -> bool: return other.holder_pin(3) != null, 3.0, "lane 04 completes transfer"))
	assert_eq(other.loaded_count(), 10)
	assert_eq(lane.sensor_reading(NexgenCycle.holder(3), 4), "closed")
	assert_same(hand.held, pin)
	assert_eq(other.pins.size(), 22)


func test_loading_a_stopped_lane_with_an_empty_holder_keeps_the_switch_in_sync() -> void:
	lane.machine_input(1, &"stop_run_changed", {"run": false})
	if not _try_grab(deck.holder_pin(8)):
		return
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	await wait_physics_frames(6)
	assert_false(hand.is_holding())
	assert_eq(lane.sensor_reading(NexgenCycle.holder(8)), "open")
	assert_null(deck.holder_pin(8))
	lane.machine_input(1, &"stop_run_changed", {"run": true})
	assert_true(lane.request_restart(1))
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(8) != null, 3.0, "saved shortage refills on restart"))
	assert_not_null(deck.holder_pin(8))
	assert_eq(lane.sensor_reading(NexgenCycle.holder(8)), "closed")
	assert_false(lane.machine(1).monitors.is_armed("08"))
	assert_eq(deck.pins.size(), 22)


func test_shortage_counts_a_pin_falling_over_the_lip_but_excludes_the_one_in_hand() -> void:
	if not _try_grab(deck.free_distributor_pin()):
		return
	var falling := deck.free_distributor_pin()
	var lip := Vector3(0.0, deck.deck_y - 0.03, deck.pit_edge_z + 0.04)
	falling.release_at(Transform3D(Basis(Vector3.BACK, PI / 2.0), lip))
	falling.linear_velocity = Vector3(0.0, -0.4, -0.4)
	assert_eq(deck.pins_short(2), 1, "the swept pin is already entering the pit")
	falling.linear_velocity = Vector3.BACK
	assert_eq(deck.pins_short(2), 2, "a pin rolling back onto the deck is unavailable")


func test_an_escaped_pin_stays_loose_and_can_be_picked_up_during_the_next_delivery() -> void:
	var pin := deck.pins[0]
	var across := Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(1.13, 0.06, -16.27))
	pin.release_at(across)
	pin.linear_velocity = Vector3.LEFT
	deck._collect_pit_pins()
	assert_eq(pin.spot, 1, "a bouncing pin may come back")
	pin.linear_velocity = Vector3.ZERO
	deck._collect_pit_pins()
	assert_eq(pin.global_position, across.origin, "it stays where it landed")
	assert_true(pin.is_free())
	assert_eq(pin.spot, 0, "its old spot is vacant")
	assert_eq(deck.pins_out_of_machine(), 1)
	assert_eq(deck.standing_mask(), 1022)
	deck.begin_delivery()
	if _try_grab(pin):
		assert_true(pin.shark_return, "return it on its own lane's running belt")
		assert_eq(deck.pins.size(), 22)


## The slop is Jolt's, so measure the three sections that Jolt collides. The sprung bow gives way.
## A tilted sole leans on the stop of its slot with a corner of its rim. Jolt rounds a hull by its
## margin (Pin, 3 mm), and at such an edge that takes off 1.2 mm.
func _assert_clear(pin: Pin, what: String) -> void:
	var bow := (pin.get_parent() as PinDeck).transfers._stations._bows[pin.spot - 1]
	var depths := Overlap.depths(pin, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT, true)
	for body: CollisionObject3D in depths:
		if not (body is RigidBody3D and body in bow.leaves):
			var edge := 0.003 * (sqrt(2.0) - 1.0) if body.name.begins_with("distributor_pin_station") else 0.0
			assert_lte(depths[body], Overlap.allowed() + edge, what + body.name)


func test_distributor_pins_start_on_top_of_their_supports() -> void:
	var frame := PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT
	for number: int in range(1, 5):
		var machine := lane.machine_view(number).deck
		lane.machine_view(number).deck.reset_all(0)
	var start: Dictionary[Pin, Vector3] = {}
	await wait_physics_frames(1)
	for number: int in range(1, 5):
		var machine := lane.machine_view(number).deck
		var checked := 0
		for pin: Pin in machine.pins:
			if pin.state != Pin.State.DISTRIBUTOR:
				continue
			start[pin] = _center_of(pin)
			var id := "lane %d station %d" % [number, pin.spot]
			_assert_clear(pin, id + " starts inside ")
			var below := pin.global_transform.translated(Vector3.DOWN * 0.01)
			assert_false(pin.contacts_at(below, frame).is_empty(), id + " has support")
			checked += 1
		assert_eq(checked, 10)
	# Released there, each live pin rests on its own bow and may touch the steel
	# beside it, but it never sinks into it. It lies there already, so it hardly moves.
	await wait_physics_frames(60)
	for number: int in range(1, 5):
		var machine := lane.machine_view(number).deck
		var checked := 0
		for pin: Pin in machine.pins:
			if pin.state != Pin.State.DISTRIBUTOR:
				continue
			var id := "lane %d station %d" % [number, pin.spot]
			var bow := machine.transfers._stations._bows[pin.spot - 1]
			assert_true(bow.supported(pin), id + " rests on its bow")
			assert_true(bow.shut(), id + " bow carries the pin")
			assert_lt(_center_of(pin).distance_to(start[pin]), 0.004, id + " starts where it comes to rest")
			_assert_clear(pin, id + " sinks into ")
			checked += 1
		assert_eq(checked, 10)
