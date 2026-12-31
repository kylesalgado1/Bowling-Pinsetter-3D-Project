extends GutTest
## Ten slots are taken while the next rack waits above the table. A pin that comes back then rides
## past all of them. The belts end above the overflow chutes, and it falls down a sock to the band
## (OSM 47-902735-000 p. 1-16; docs/adr/0015; docs/PHYSICS.md, "Pin overflow").

## How far a loose body that waits may stir. As for the belts that stand still in test_rigid_transfers.gd.
const REST_M := 0.006
## Bodies that touch overlap a little. More than this is too deep, as for two pins in test_el_scene.gd.
const SUNK_M := 0.006
## How far a pin may turn aside as it tips into the chute. In trials it was 7 degrees on the left and
## 3 on the right. A right chute that stood 11 cm beside the end of its lane swung it round by 33.
const SWING_DEG := 15.0
## The longest way over the table, from the shark round the front to the last slot of a side.
const RIDE := 720
const Overlap := preload("res://tests/game/pin_overlap.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
var hall: BowlingCenter
var lane: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	TestPhysicsWorld.renew(self)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _center(pin: Pin) -> Vector3:
	return pin.global_transform * (Vector3.UP * (Pin.HEIGHT_M * 0.5))


## All ten slots and holders are taken. Lay the spare on the inner belts of one side as the shark
## leaves it, the base ahead.
func _extra(deck: PinDeck, side: int) -> Pin:
	deck.reset_all(1)
	var pin := deck.pins.back() as Pin
	TestPhysicsWorld.ride(deck, pin, side)
	return pin


## The hand holds the pin over the mouth of the sock, past the last station, and opens the grip
## with the pin at rest (godot/MAINTENANCE.md, "Take a pin from the machine"; hand_grab.gd, "No
## last-frame snap or residual hand force on the first step of free fall"). The rest is gravity.
## A pin taken off running cords still lists its old contacts, and the belt traction pushes on
## them once more in its first free step (belt_traction.gd, contact()). That push can make it miss
## the sock. So the pin is let go, and after that one step set at rest at the mouth again, as the
## hand leaves it.
func _let_go_past_the_last_station(deck: PinDeck, pin: Pin, side: int) -> void:
	deck.take_carried_pin(pin)
	pin.place(deck.sock_entry(side))
	assert_true(deck.feed_sock(pin, side))
	await get_tree().physics_frame
	pin.place(deck.sock_entry(side))
	pin.linear_velocity = Vector3.ZERO
	pin.angular_velocity = Vector3.ZERO


## Hold a pin in the right sleeve, its middle this far below the middle of the sleeve, much as
## test_native_overflow.gd does. Any higher, the next pin meets it before its own belly is in the
## sleeve, and topples out. The depths used below are from a trial.
func _lodge(deck: PinDeck, jam: Pin, depth: float) -> void:
	var sleeve := deck._chute.get_node("OverflowSockRight") as MeshInstance3D
	jam.hold()
	jam.place(sleeve.global_transform.translated_local(Vector3.DOWN * (Pin.HEIGHT_M * 0.5 + depth)))
	jam.collision_layer = PhysicsLayers.HELD_PIN


func _parked(deck: PinDeck, spot: int) -> Pin:
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot == spot:
			return pin
	return null


## The cloth of one sock. Chute and socks are one component, but each sock has its own body.
func _sock(deck: PinDeck, side: int) -> StaticBody3D:
	var sleeve := deck._chute.get_node("OverflowSockLeft" if side < 0 else "OverflowSockRight")
	return sleeve.find_children("*", "StaticBody3D", true, false)[0]


## How deep the pin is in anything it touches.
func _sunk(pin: Pin) -> float:
	var depth := 0.0
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
		depth = maxf(depth, -gap.dot(state.get_contact_local_normal(i)))
	return depth


func _touched(pin: Pin) -> Array[StringName]:
	var ids: Array[StringName] = []
	for body: Node in pin.get_colliding_bodies():
		ids.append(ComponentRegistry.base_id(ComponentRegistry.component_of(body)))
	return ids


func test_a_full_table_lets_the_extra_pin_ride_past_and_down_its_chute(side: Variant = use_parameters([-1, 1])) -> void:
	var deck := hall.lane.deck
	var pin := _extra(deck, side)
	pin.hold()
	await wait_physics_frames(60)
	var waiting: Dictionary[Pin, Vector3] = {}
	for spot: int in range(1, 11):
		waiting[_parked(deck, spot)] = _center(_parked(deck, spot))
	TestPhysicsWorld.ride(deck, pin, side)
	var previous := pin.global_transform
	var largest := 0.0
	var sunk := 0.0
	var slowest := INF
	var crossed := false
	var fell := -1
	var swing := 0.0
	var lined := false
	var strangers := {}
	for tick: int in 1500:
		await get_tree().physics_frame
		var center := _center(pin)
		largest = maxf(largest, previous.origin.distance_to(pin.global_position))
		# Below that it lands on the band, at up to 4 m/s.
		if center.y > 0.0:
			sunk = maxf(sunk, _sunk(pin))
		previous = pin.global_transform
		if fell < 0:
			crossed = crossed or (center.x - deck._center_x - 0.0762) * side < 0.0
			# Over a tenth of a second on the belts. A pin rocks as it turns at the front.
			if tick % 12 == 0:
				if tick > 12 and center.y > PinDeck.BELT_TOP:
					slowest = minf(slowest, center.distance_to(pin.get_meta(&"was")) / 0.1)
				pin.set_meta(&"was", center)
			# From the last pulleys until it points steeply down.
			var axis := pin.global_basis.y
			if center.z < Layout.REAR_Z and center.y > 0.75 and absf(axis.y) < 0.85:
				swing = maxf(swing, rad_to_deg(axis.slide(Vector3.UP).angle_to(Vector3.FORWARD)))
			if center.y < 0.60:
				fell = tick
				assert_lt(axis.y, -0.8, "crown first")
		elif center.y > -0.18:
			lined = lined or pin.get_colliding_bodies().has(_sock(deck, side))
			for id: StringName in _touched(pin):
				if id not in [&"distributor.overflow_chute", &"ball_return.ball_cushion", &"ball_return.transport_band"]:
					strangers[id] = tick
		else:
			break
	assert_between(fell, 300, 480, "it rides round without a stop")
	assert_gt(slowest, 0.2, "nothing holds it back on the way")
	assert_false(crossed, "it stays on its own side of the shark")
	assert_lt(swing, SWING_DEG, "it tips straight off its belts into the chute")
	assert_true(lined, "the sock guides the fall")
	assert_true(strangers.is_empty(), "down to the band, nothing but the sock, the cushion and the band: %s" % strangers)
	assert_lt(largest, 0.06)
	assert_lt(sunk, SUNK_M, "it touches the machine, but nothing gets into it")
	for other: Pin in waiting:
		assert_lt(_center(other).distance_to(waiting[other]), 0.01, "%s stays in its slot" % other.name)
		assert_true(other.spot > 0)
	assert_eq(deck.pins.size(), 22)
	assert_true(await wait_until(func() -> bool: return _center(pin).y > 0.05 and deck._on_path.get(pin, {}).has("lift_s"), 15.0, "the elevator takes the same pin again"))


func test_a_pin_from_the_shovel_goes_on_after_a_stop_and_the_next_one_follows_it_down() -> void:
	var deck := hall.lane.deck
	deck.reset_all(1)
	var pin := deck.pins.back() as Pin
	TestPhysicsWorld.roll_off(deck, pin)
	watch_signals(deck)
	# STOP catches it between the shark and the first slots. The tick is from a trial.
	await wait_physics_frames(75)
	assert_signal_emit_count(deck, "pin_passed_shark", 1)
	hall.controls.set_stop_run(false)
	assert_true(await wait_until(pin.is_still, 1.0), "it rolls to rest")
	var stopped := _center(pin)
	await wait_physics_frames(30)
	assert_lt(_center(pin).distance_to(stopped), REST_M)
	hall.controls.set_stop_run(true)
	assert_true(lane.request_restart(1))
	await wait_physics_frames(60)
	assert_gt(_center(pin).z, stopped.z + 0.2, "the belts carry it on")
	# The next arrival is the pin from the deck.
	var next := deck.pins[0]
	assert_eq(next.state, Pin.State.DECK)
	deck.take_carried_pin(next)
	TestPhysicsWorld.roll_off(deck, next)
	var down: Dictionary[Pin, bool] = {}
	for tick: int in 900:
		await get_tree().physics_frame
		for rider: Pin in [pin, next]:
			if _center(rider).y < 0.25 and _center(rider).z < -19.6:
				down[rider] = true
	assert_signal_emit_count(deck, "pin_passed_shark", 2)
	assert_eq(down.size(), 2, "no slot is open, so both come down a chute")
	for spot: int in range(1, 11):
		assert_not_null(_parked(deck, spot), "slot %02d keeps its pin" % spot)


func test_lodged_body_backs_up_the_sock_and_the_waiting_holder_times_out() -> void:
	var deck := hall.lane.deck
	lane.clock_running = false
	var pin := _extra(deck, 1)
	var jam := Pin.create(23)
	hall.add_child(jam)
	_lodge(deck, jam, 0.12)
	# Crown first, as the outer belts carry it over the lip. Base first it could end up standing on
	# the stopped band.
	deck.take_carried_pin(pin)
	pin.release_at(Transform3D(Basis(Vector3.RIGHT, PI), deck.sock_entry(1.0).origin + Vector3.UP * Pin.HEIGHT_M), Pin.State.PIT)
	await wait_physics_frames(515)
	var stopped := _center(pin)
	assert_gt(stopped.y, 0.5)
	assert_lt(stopped.y, 1.0)
	assert_true(pin.get_colliding_bodies().has(jam), "the lodged body holds it up")
	assert_lte(_sunk(pin), Overlap.allowed(), "at rest, no deeper than Jolt leaves it")
	# Borrow all available spares. Only this jammed pin can refill holder 9.
	for other: Pin in deck.pins:
		if other != pin and other.state == Pin.State.DISTRIBUTOR:
			deck.take_carried_pin(other)
	deck.take_carried_pin(deck.holder_pin(9))
	await wait_physics_frames(50)
	assert_eq(_center(pin), stopped, "held up, it does not move at all")
	assert_null(deck.holder_pin(9))
	lane.advance_clock(39.999)
	assert_eq(lane.displayed_code(), "")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "09")
	jam.queue_free()
	# It drops onto its crown and then falls over. How long that takes varies, up to 200 steps in trials.
	assert_true(await wait_until(func() -> bool: return _center(pin).y < -0.18, 3.0), "once clear, gravity empties the sleeve even with power off")
	assert_eq(pin.state, Pin.State.PIT)
	assert_false(deck._on_path.has(pin), "it waits on the band for a shovel")
	assert_true(lane.request_restart(1))
	lane.clock_running = true
	assert_true(await wait_until(func() -> bool: return deck.holder_pin(9) == pin, 22.0, "the same pin refills the waiting holder"))
	assert_eq(lane.displayed_code(), "")


func test_missed_outer_ejector_does_not_pull_the_pin_back_upstream() -> void:
	var deck := hall.lane.views[1].deck
	var pin := deck.free_distributor_pin()
	assert_null(_parked(deck, 7), "the last station on this side is open")
	# Past the end of the outer cords, behind the stop rail of station 07, belly over the chute. The
	# place is from a trial. A few millimetres off, a pin can lodge in the mouth of the chute.
	var axis := Basis(Vector3.RIGHT, PI / 2.0)
	var start := Vector3(deck.spots[1].origin.x - 0.413, 1.045, -19.6)
	deck.take_carried_pin(pin)
	pin.release_at(Transform3D(axis, start - axis.y * Pin.HEIGHT_M * 0.5))
	assert_true(pin.contacts_at(pin.global_transform, Pin.SERVICE_MASK).is_empty(), "no steel at the start")
	var upstream := 0.0
	var lined := false
	for tick: int in 91:
		await get_tree().physics_frame
		upstream = maxf(upstream, _center(pin).z - start.z)
		lined = lined or pin.get_colliding_bodies().has(_sock(deck, -1))
		if _center(pin).y < 0.1:
			break
	assert_lt(_center(pin).y, 0.1, "past the last station, even with empty slots")
	assert_lt(upstream, REST_M, "the outer cords never drew it back")
	assert_true(lined, "it went down the sock")
	assert_eq(pin.state, Pin.State.PIT)


func test_session_reset_puts_the_spares_back_without_launching_the_new_rack() -> void:
	var deck := hall.lane.views[1].deck
	# The last spare stood on spot ten at the end of a previous SET.
	deck.take_carried_pin(deck.pins[9])
	var last := deck.pins.back() as Pin
	last.spot = 10
	last.release_at(deck.spots[10])
	await wait_physics_frames(3)
	lane.start_lane(555, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(3)
	assert_eq(deck.standing_mask(), 1023)
	assert_true(deck.pins[9].is_still())
	assert_eq(last.state, Pin.State.PIT, "two spares lie on the band")
	for spot: int in range(1, 11):
		assert_not_null(_parked(deck, spot), "the next ten wait in the slots")


func test_a_body_that_lies_in_the_last_slot_lets_the_pin_ride_on_to_the_chute() -> void:
	var deck := hall.lane.deck
	var pin := _extra(deck, 1)
	pin.hold()
	# The count says slot 10 is open, but a strange body lies on its bow. Slot 08 on the other
	# side is open too, and the pin cannot get there.
	var place := _parked(deck, 10).global_transform
	for spot: int in [8, 10]:
		deck.take_carried_pin(_parked(deck, spot))
	(deck.pins.filter(func(other: Pin) -> bool: return other.state == Pin.State.HELD) as Array).map(
		func(other: Pin) -> void: other.place(other.global_transform.translated(Vector3.UP * 2.0)))
	var blocker := Pin.create(23)
	hall.add_child(blocker)
	blocker.release_at(place, Pin.State.PIT)
	await wait_physics_frames(60)
	assert_null(_parked(deck, 10))
	var lies := _center(blocker)
	TestPhysicsWorld.ride(deck, pin, 1)
	var down := false
	for tick: int in RIDE:
		await get_tree().physics_frame
		down = down or (_center(pin).y < 0.25 and _center(pin).z < -19.6)
	assert_true(down)
	assert_eq(pin.spot, 0)
	assert_null(_parked(deck, 8))
	assert_lt(_center(blocker).distance_to(lies), 0.01, "its weight holds bow and flap down")


func test_a_slot_that_opens_behind_a_pin_waits_for_the_next_one() -> void:
	var deck := hall.lane.deck
	var pin := _extra(deck, 1)
	deck.take_carried_pin(_parked(deck, 10))
	# Slot 03 is the last one of the inner belts. It opens as the pin turns at the front.
	var opened := -1
	var step := 0.0
	var previous := _center(pin)
	for tick: int in RIDE:
		await get_tree().physics_frame
		var center := _center(pin)
		step = maxf(step, center.distance_to(previous))
		previous = center
		if opened < 0 and center.z > Layout.INNER_FRONT:
			var other := _parked(deck, 3)
			deck.take_carried_pin(other)
			other.place(other.global_transform.translated(Vector3.UP * 2.0))
			opened = tick
	assert_gt(opened, 0)
	assert_lt(step, 0.025)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 10)
	assert_null(_parked(deck, 3))


func test_manual_sock_feed_falls_under_gravity_and_rejoins_the_band() -> void:
	hall.controls.set_stop_run(false)
	var deck := hall.lane.deck
	var inserted: Array[Pin] = []
	var previous: Array[Vector3] = []
	var crossed := [false, false]
	watch_signals(deck)
	for side: float in [-1.0, 1.0]:
		var pin := deck.free_distributor_pin()
		assert_false(deck.sock_available(pin, side), "a parked pin cannot be fed")
		deck.take_carried_pin(pin)
		assert_true(deck.sock_available(pin, side))
		assert_false(deck.feed_sock(pin, side), "no transfer from a distant grip")
		var entry := deck.sock_entry(side)
		pin.place(entry)
		assert_true(deck.feed_sock(pin, side))
		assert_false(deck.feed_sock(pin, side), "no duplicate transfer")
		assert_eq(pin.global_transform, entry)
		inserted.append(pin)
		previous.append(pin.global_position)
	var travel := 0.0
	var sunk := 0.0
	var contacts := {}
	var lined := [false, false]
	for tick: int in 150:
		await get_tree().physics_frame
		for i: int in inserted.size():
			var pin := inserted[i]
			var center := _center(pin)
			if center.y < 0.45 and center.y > 0.25:
				crossed[i] = center.x * (-1 if i == 0 else 1) > 0.3
			travel = maxf(travel, previous[i].distance_to(pin.global_position))
			sunk = maxf(sunk, _sunk(pin))
			previous[i] = pin.global_position
			lined[i] = lined[i] or pin.get_colliding_bodies().has(_sock(deck, -1 if i == 0 else 1))
			for id: StringName in _touched(pin):
				if id not in [&"distributor.overflow_chute", &"ball_return.ball_cushion", &"ball_return.transport_band"]:
					contacts[id] = tick
	assert_lt(travel, 0.05)
	assert_lt(sunk, SUNK_M)
	assert_eq(lined, [true, true], "each falls down its own sock")
	assert_true(contacts.is_empty(), "nothing but the sock, the cushion and the band: %s" % contacts)
	assert_eq(crossed, [true, true])
	assert_signal_not_emitted(deck, "pin_passed_shark")
	for i: int in inserted.size():
		var pin := inserted[i]
		assert_eq(pin.state, Pin.State.PIT)
		assert_false(deck._on_path.has(pin), "loose on the band until a shovel takes it")
		assert_eq(signf(_center(pin).x - deck.spots[1].origin.x), -1.0 if i == 0 else 1.0)
		assert_lt(_center(pin).y, -0.18)
	assert_eq(deck.pins.size(), 22)
	hall.controls.set_stop_run(true)
	assert_true(lane.request_restart(1))
	# Side by side at the lift the two can keep each other off a shovel or two, 2.5 s each.
	assert_true(await wait_until(func() -> bool: return inserted[0].state == Pin.State.DISTRIBUTOR and inserted[1].state == Pin.State.DISTRIBUTOR, 22.0, "both pins reach the distributor"))
	assert_signal_emit_count(deck, "pin_passed_shark", 2)


func test_manual_feed_respects_a_lodged_pin_and_releases_a_regrabbed_pin() -> void:
	var deck := hall.lane.views[3].deck
	var jam := deck.free_distributor_pin()
	deck.take_carried_pin(jam)
	var pin := deck.free_distributor_pin()
	deck.take_carried_pin(pin)
	var entry := deck.sock_entry(1)
	jam.place(entry)
	jam.collision_layer = PhysicsLayers.HELD_PIN
	await wait_physics_frames(2)
	assert_false(deck.sock_available(pin, 1))
	assert_true(deck.sock_available(pin, -1))
	assert_false(hall.lane.deck.sock_available(pin, 1), "preserve each lane's inventory")
	assert_false(deck.sock_available(pin, 0))
	_lodge(deck, jam, 0.16)
	pin.place(entry)
	await wait_physics_frames(2)
	assert_true(deck.feed_sock(pin, 1))
	# It drops in and settles on the lodged pin. How long it rocks there varies.
	assert_true(await wait_until(pin.is_sleeping, 6.0), "it comes to rest")
	var stopped := pin.global_transform
	assert_lt(stopped.origin.y, entry.origin.y)
	assert_gt(stopped.origin.y, _center(jam).y)
	for body: Node in pin.get_colliding_bodies():
		assert_true(body == jam or ComponentRegistry.base_id(ComponentRegistry.component_of(body)) == &"distributor.overflow_chute", str(body))
	assert_true(pin.get_colliding_bodies().has(jam))
	assert_lte(_sunk(pin), Overlap.allowed(), "at rest, no deeper than Jolt leaves it")
	await wait_physics_frames(24)
	assert_eq(pin.global_transform, stopped)
	jam.place(deck.sock_entry(-1))
	await wait_physics_frames(12)
	assert_lt(pin.global_position.y, stopped.origin.y)
	deck.take_carried_pin(pin)
	var held := pin.global_transform
	await wait_physics_frames(40)
	assert_eq(pin.state, Pin.State.HELD)
	assert_eq(pin.global_transform, held)
	assert_false(deck._on_path.has(pin))
	assert_eq(deck.pins.size(), 22)
