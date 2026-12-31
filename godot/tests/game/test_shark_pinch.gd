extends GutTest
## Two loads from the same feed, at the moment the drive reports a pinch.
const Overlap := preload("res://tests/game/pin_overlap.gd")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const GUIDE := SharkDrive.PIN_GUIDE
const SWITCH := SharkDrive.SWITCH
const NUMBER := 2
var hall: BowlingCenter
var view: PinsetterView
var deck: PinDeck
var lane: LaneController
var leader: Pin
var follower: Pin
var previous: StringName


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	lane.clock_running = false
	view = lane.machine_view(NUMBER)
	deck = view.deck
	# Pause the motor while arranging the two waiting distributor bodies.
	deck.set_physics_process(false)
	leader = deck.pins[20]
	follower = deck.pins[21]


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func _load(pin: Pin, center: Vector3, axis: Basis) -> void:
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(axis, center - axis * MID))
	deck._queue_pin(pin)
	deck._on_path[pin].tray = -1


func _pair(offset := Vector3.ZERO) -> void:
	var gate := deck._path_points[deck._shark_index] + offset
	var axis := Basis(Vector3.RIGHT, -PI * 0.5)
	# The leader's crown supports the follower's belly. Reverse dictionary
	# order so that taking the first two queue entries cannot pick the slots.
	_load(follower, gate + Vector3(-0.053, 0.093, -0.070), axis)
	_load(leader, gate + Vector3(-0.103, 0.0, 0.170), Basis(Vector3.UP, -0.25) * axis)
	await wait_physics_frames(1)


## Replace the speed a spare picked up while settling on its bow.
func _lay(pin: Pin, center: Vector3, axis: Vector3, speed := 0.0) -> void:
	_load(pin, center, Basis(Quaternion(Vector3.UP, axis.normalized())))
	pin.linear_velocity = Vector3.BACK * speed
	pin.angular_velocity = Vector3.ZERO


## No load may start inside the guide's steel or the fin. The solver
## would push it out before the test begins.
func _assert_clear_of_steel(pin: Pin) -> void:
	var deepest := 0.0
	for depth: float in Overlap.depths(pin, pin.collision_mask & ~PinDeck.FEED_MASK, true).values():
		deepest = maxf(deepest, depth)
	assert_lt(deepest, Overlap.allowed(), "%s starts inside a solid part" % pin.name)


## No joint holds a live jam. The running cords have to press the pair
## tight before the drive can report it. The leader lies in the entrance
## with its foot at an obstacle. The next load rolls off the real shovel.
func _wedged_pair() -> void:
	var gate := deck._path_points[deck._shark_index]
	var stuck := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.15, 0.10, 0.012)
	shape.shape = box
	stuck.add_child(shape)
	stuck.collision_layer = PhysicsLayers.LOOSE
	stuck.collision_mask = 0
	deck.add_child(stuck)
	stuck.global_position = gate + Vector3.BACK * 0.091
	_lay(leader, gate + Vector3(0.0, 0.020, -0.107), Vector3(0.0, 0.19, -0.98))
	TestPhysicsWorld.roll_off(deck, follower, Basis(Vector3.BACK, -PI * 0.5))
	await wait_physics_frames(1)
	_assert_clear_of_steel(leader)
	_assert_clear_of_steel(follower)
	assert_true(leader.contacts_at(leader.global_transform, PinDeck.FEED_MASK).is_empty())
	deck.set_physics_process(true)
	assert_true(await wait_until(func() -> bool: return deck._guide_contact.has(follower) \
			and deck._guide_contact[follower].time > PinDeck.WEDGE_SETTLE_S * 0.75, 4.0))
	assert_same(deck._guide_contact[follower].front, leader)
	assert_true(deck.shark_pins().is_empty(), "not reported yet")
	deck.set_physics_process(false)


## Depth of the deepest overlap of the leader's solid sections with another load of the feed.
func _overlap() -> float:
	var deepest := 0.0
	for depth: float in Overlap.depths(leader, PinDeck.FEED_MASK, true).values():
		deepest = maxf(deepest, depth)
	return deepest


## The guide stands for the right side, where a slot is open. One load lies on the cords beyond it
## with its crown raised, and the next stands in the entrance against that crown. Both hulls stay
## outside the throat. Start pose found by trial.
func _pair_beside_the_guide() -> void:
	var gate := deck._path_points[deck._shark_index]
	TestPhysicsWorld.open_slot(deck, 9)
	deck.set_physics_process(true)
	await wait_physics_frames(90)
	deck.set_physics_process(false)
	_lay(follower, gate + Vector3(0.070, 0.150, -0.088), Vector3(0.17, 0.98, 0.0))
	_lay(leader, gate + Vector3(0.152, 0.040, 0.118), Vector3(-0.09, 0.30, -1.0))
	await wait_physics_frames(1)
	_assert_clear_of_steel(leader)
	_assert_clear_of_steel(follower)


func test_a_pair_at_the_guide_preserves_both_poses_and_holds_el_until_both_are_clear() -> void:
	# The holders of a new lane are empty until its first cycle (ADR 0007).
	TestPhysicsWorld.load_tables(hall.lane)
	await _wedged_pair()
	# Pressed together, but no deeper than the solver itself allows.
	assert_lt(_overlap(), Overlap.allowed())
	assert_true(leader.contacts_at(leader.global_transform, PinDeck.FEED_MASK, 0.006).any(
		func(hit: Dictionary) -> bool: return hit.collider == follower))
	var first := leader.global_transform
	var second := follower.global_transform
	watch_signals(deck)
	deck.jam_at_guide(leader, follower)
	assert_eq(deck.shark_pins(), [leader, follower])
	assert_eq(deck.pins_on_path(), 0)
	assert_true(first.is_equal_approx(leader.global_transform))
	assert_true(second.is_equal_approx(follower.global_transform))
	assert_eq(view.stuck_object(GUIDE), follower)
	assert_eq(lane.sensor_reading(SWITCH, NUMBER), "closed")
	assert_eq(lane.sensor_reading(SWITCH, 1), "open")
	deck.set_physics_process(true)
	await wait_physics_frames(40)
	assert_true(view.shark.linkage_held())
	assert_lt(leader.to_global(MID).distance_to(first * MID), 0.025)
	assert_lt(follower.to_global(MID).distance_to(second * MID), 0.06)
	assert_signal_not_emitted(deck, "pin_passed_shark")
	lane.advance_clock(4.9)
	assert_eq(lane.displayed_code(NUMBER), "")
	lane.advance_clock(0.2)
	assert_eq(lane.displayed_code(NUMBER), "EL")
	lane.machine_input(NUMBER, &"stop_run_changed", {"run": false})
	var hand := HandGrab.find(get_tree())
	var first_pull := view.shark.take_pin(follower, &"", hand)
	assert_true(first_pull.allowed, first_pull.reason)
	assert_eq(first_pull.reason_id, &"pin_remaining")
	assert_eq(hand.held, follower)
	assert_eq(deck.shark_pins(), [leader])
	assert_eq(lane.machine(NUMBER).removed_shark_slot, 2)
	assert_eq(lane.sensor_reading(SWITCH, NUMBER), "closed")
	hand.leave_pin()
	follower.release_at(Transform3D(Basis.IDENTITY, Vector3(deck._center_x, 0.3, -21.7)))
	var last_pull := view.shark.take_pin(leader, &"", hand)
	assert_true(last_pull.validated, last_pull.reason)
	assert_eq(hand.held, leader)
	assert_true(deck.shark_pins().is_empty())
	assert_eq(lane.sensor_reading(SWITCH, NUMBER), "open")
	assert_eq(deck.loaded_mask(), 1023)
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)
	assert_eq(deck.pins_out_of_machine(), 2)


func test_a_remote_collision_or_a_pin_from_another_lane_cannot_close_the_switch() -> void:
	await _pair(Vector3.BACK * 0.9)
	deck.jam_at_guide(leader, follower)
	assert_true(deck.shark_pins().is_empty())
	await _pair()
	deck.jam_at_guide(leader, hall.lane.deck.pins[20])
	deck.jam_at_guide(leader, leader)
	assert_true(deck.shark_pins().is_empty())
	assert_eq(deck.pins_on_path(), 2)
	assert_eq(lane.sensor_reading(SWITCH, NUMBER), "open")


func test_only_a_pin_protruding_into_the_feed_can_block_a_following_load() -> void:
	# The same two touching hulls can rest on the roof, or meet after the
	# leading crown has cleared the entrance. Neither plugs the approach.
	for offset: Vector3 in [Vector3.UP * 0.13, Vector3.BACK * 0.055]:
		await _pair(offset)
		deck.jam_at_guide(leader, follower)
		assert_true(deck.shark_pins().is_empty(), str(offset))
		assert_false(view.shark.linkage_held())
		assert_eq(lane.sensor_reading(SWITCH, NUMBER), "open")
	await _pair()
	deck.jam_at_guide(follower, leader)
	assert_true(deck.shark_pins().is_empty(), "contact must be from the elevator side")
	lane.advance_clock(5.1)
	assert_eq(lane.displayed_code(NUMBER), "")


func test_a_pinch_beside_the_guide_can_break_free_before_timeout() -> void:
	await _pair_beside_the_guide()
	var throat := SharkDrive.throat_bounds(view.bounds_of(GUIDE))
	for pin: Pin in [leader, follower]:
		assert_false(throat.intersects(pin.global_transform * StuckObject.local_bounds(pin)))
	deck.jam_at_guide(leader, follower)
	assert_eq(deck.shark_pins(), [leader, follower])
	lane.advance_clock(4.9)
	for pin: Pin in [follower, leader]:
		pin.apply_central_impulse(pin.mass * Vector3(-2.5, 3.0, 0.7))
		await get_tree().physics_frame
		assert_true(deck.shark_pins().has(pin), "the hull is still crossing the point of contact")
		assert_true(await wait_until(pin.is_free, 0.5, "the impact unseated the pin"))
		assert_true(pin.shark_return)
		assert_false(pin.has_meta(StuckObject.META_GRAB_INTERACTION))
		if pin == follower:
			assert_eq(lane.sensor_reading(SWITCH, NUMBER), "closed")
	assert_true(deck.shark_pins().is_empty())
	assert_eq(lane.sensor_reading(SWITCH, NUMBER), "open")
	lane.advance_clock(0.2)
	assert_eq(lane.displayed_code(NUMBER), "")
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)
