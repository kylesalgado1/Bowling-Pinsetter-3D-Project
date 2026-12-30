extends GutTest
## Ten bows are taken while the next rack waits above the table. A pin that comes back then queues
## behind the gate at the head of its side (docs/adr/0007, section 3). Let go by hand past the last
## station, it goes down the sock to the band (docs/PHYSICS.md, "Pin overflow").

## How far a loose body that waits may stir. As for the braked rollers in test_rigid_transfers.gd.
const REST_M := 0.006
## Bodies that touch overlap a little. More than this is too deep, as for two pins in test_el_scene.gd.
const SUNK_M := 0.006
## The limit for one delivery in test_rigid_transfers.gd.
const DELIVERY := 420
const Overlap := preload("res://tests/game/pin_overlap.gd")
var hall: BowlingCenter
var lane: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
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


## Leave space on only the other side. The committed feed cannot cross
## through the shark to get there. Start just beyond the moving fin.
func _miss(deck: PinDeck, side: int) -> Pin:
	deck.reset_all(1)
	for other: Pin in deck.pins:
		if other.state == Pin.State.DISTRIBUTOR and other.spot == (1 if side > 0 else 3):
			deck.take_carried_pin(other)
	var pin := deck.pins.back() as Pin
	var axis := Basis(Vector3.RIGHT, -PI / 2.0)
	var start := Vector3(deck.spots[1].origin.x + 0.14 * side, 1.08, -19.57)
	pin.place(Transform3D(axis, start - axis.y * Pin.HEIGHT_M * 0.5))
	deck._queue_upper_return(pin, start, true)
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


## A pin leaves the shark on the right with its base ahead. Stations 06 and 09 are open. With 03
## taken, 10 is next (docs/adr/0007, section 3). Start pose of the inlet from test_rigid_transfers.gd.
func _arrive_for_ten(deck: PinDeck) -> Pin:
	deck.reset_all(1)
	for spot: int in [6, 9]:
		deck.take_carried_pin(_parked(deck, spot))
	var pin := deck.pins.back() as Pin
	var axis := Basis(Vector3.RIGHT, -PI / 2.0)
	var start := deck._station_points[8]
	start.y = 1.073
	start.z = -19.42
	pin.release_at(Transform3D(axis, start - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.DISTRIBUTOR)
	pin.linear_velocity = Vector3.BACK * 1.1
	return pin


func _parked(deck: PinDeck, spot: int) -> Pin:
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot == spot:
			return pin
	return null


func _side(deck: PinDeck, side: int) -> RefCounted:
	return deck.transfers.branches[0 if side < 0 else 1]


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


func test_full_side_returns_the_same_pin_to_the_elevator(side: Variant = use_parameters([-1, 1])) -> void:
	var deck := hall.lane.deck
	var pin := _miss(deck, side)
	var crossed := false
	var previous := pin.global_transform
	var largest := 0.0
	var sunk := 0.0
	for tick: int in 360:
		await get_tree().physics_frame
		crossed = crossed or (_center(pin).x - deck.spots[1].origin.x) * side < 0.0
		largest = maxf(largest, previous.origin.distance_to(pin.global_position))
		sunk = maxf(sunk, _sunk(pin))
		previous = pin.global_transform
	assert_false(crossed, "it stays on its own side of the shark")
	assert_true(_side(deck, side).full())
	assert_true(_side(deck, side).waits(pin), "one spare waits behind the gate")
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 0)
	assert_null(_parked(deck, 1 if side > 0 else 3), "the open bow is on the other side")
	await _let_go_past_the_last_station(deck, pin, side)
	previous = pin.global_transform
	var passed := false
	var lined := false
	var on_band := false
	var rolling_on_belt := false
	var strangers := {}
	for tick: int in 1100:
		await get_tree().physics_frame
		var center := _center(pin)
		var local_x: float = (center.x - deck.spots[1].origin.x) * side
		passed = passed or (local_x > 0.3 and center.y < 0.5 and center.y > 0.2 and center.z < -19.8)
		on_band = on_band or center.y < -0.18
		if not on_band:
			for id: StringName in _touched(pin):
				if id not in [&"distributor.overflow_chute", &"ball_return.ball_cushion", &"ball_return.transport_band"]:
					strangers[id] = tick
		largest = maxf(largest, previous.origin.distance_to(pin.global_position))
		sunk = maxf(sunk, _sunk(pin))
		previous = pin.global_transform
		lined = lined or pin.get_colliding_bodies().has(_sock(deck, side))
		rolling_on_belt = rolling_on_belt or _touched(pin).has(&"ball_return.transport_band")
		if on_band and center.y > 0.05:
			break
	assert_true(passed)
	assert_true(lined, "the sock guides the fall")
	assert_true(strangers.is_empty(), "down to the band, nothing but the sock, the cushion and the band: %s" % strangers)
	assert_true(on_band)
	assert_lt(largest, 0.06)
	assert_lt(sunk, SUNK_M, "it touches the machine, but nothing gets into it")
	assert_eq(deck.pins.size(), 22)
	assert_eq(pin.state, Pin.State.PATH)
	assert_gt(int(deck._on_path.get(pin, {}).get("tray", 0)), 0)
	assert_true(rolling_on_belt)
	assert_true(deck._on_path.get(pin, {}).has("lift_s"))


func test_a_pin_arriving_from_the_shovel_uses_the_actual_fin_and_overflows() -> void:
	var deck := hall.lane.deck
	deck.reset_all(1)
	var pin := deck.pins.back() as Pin
	TestPhysicsWorld.roll_off(deck, pin)
	watch_signals(deck)
	# STOP catches it on the shark, behind the fin and short of the queue. The tick is from a trial.
	await wait_physics_frames(75)
	assert_signal_emit_count(deck, "pin_passed_shark", 1)
	hall.controls.set_stop_run(false)
	assert_true(await wait_until(pin.is_still, 1.0), "it rolls to rest")
	var stopped := _center(pin)
	await wait_physics_frames(30)
	assert_lt(_center(pin).distance_to(stopped), REST_M)
	assert_false(deck.transfers.waits(pin), "nothing carries it on to the queue")
	hall.controls.set_stop_run(true)
	assert_true(lane.request_restart(1))
	await wait_physics_frames(125)
	var side := 1 if _center(pin).x > deck.spots[1].origin.x else -1
	assert_true(_side(deck, side).waits(pin), "all ten bows are taken")
	# Once its tail has left the fin it must not stall the opposite run. The next arrival is the pin
	# from the deck. free_distributor_pin() would hand out the one that waits.
	var next := deck.pins[0]
	assert_eq(next.state, Pin.State.DECK)
	deck.take_carried_pin(next)
	TestPhysicsWorld.roll_off(deck, next)
	await wait_physics_frames(125)
	assert_signal_emit_count(deck, "pin_passed_shark", 2)
	assert_true(_side(deck, side).waits(pin), "the first keeps its place")
	assert_true(_side(deck, -side).waits(next), "the guide sends the second to the shorter queue")
	assert_true(_side(deck, side).full() and _side(deck, -side).full())
	await _let_go_past_the_last_station(deck, pin, side)
	await wait_physics_frames(275)
	assert_lt(_center(pin).y, 0.25)


func test_lodged_body_backs_up_the_sock_and_the_waiting_holder_times_out() -> void:
	var deck := hall.lane.deck
	lane.clock_running = false
	var pin := _miss(deck, 1)
	var jam := Pin.create(23)
	hall.add_child(jam)
	_lodge(deck, jam, 0.11)
	# Crown first, as the outer run carries it over the lip. Base first it could end up standing on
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


func test_session_reset_reparks_spares_without_launching_the_new_rack() -> void:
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
	assert_eq(last.state, Pin.State.DISTRIBUTOR)


func test_last_empty_station_with_a_physical_blocker_sends_pin_down_sock() -> void:
	var deck := hall.lane.deck
	hall.controls.set_stop_run(false)
	var pin := _arrive_for_ten(deck)
	# The switch has no parked pin, but the previous body still lies
	# across the last retaining bow. There is an empty slot on the left.
	deck.take_carried_pin(_parked(deck, 1))
	var blocker := _parked(deck, 10)
	blocker.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	blocker.spot = 0
	await wait_physics_frames(3)
	hall.controls.set_stop_run(true)
	assert_true(lane.request_restart(1))
	await wait_physics_frames(125)
	assert_eq(_side(deck, 1).target, 10)
	await wait_physics_frames(335)
	assert_true(pin.get_colliding_bodies().has(blocker), "a pin lodged before the end holds up the line")
	assert_eq(pin.spot, 0, "no delivery without a place on the bow")
	assert_lt(_center(pin).x, _center(blocker).x)
	# By hand it can still pass the last station.
	await _let_go_past_the_last_station(deck, pin, 1)
	await wait_physics_frames(335)
	assert_lt(_center(pin).y, 0.25)


func test_committed_outer_run_cannot_jump_back_to_an_inner_station() -> void:
	var deck := hall.lane.deck
	var pin := _arrive_for_ten(deck)
	deck.take_carried_pin(_parked(deck, 10))
	var guide: RigidBody3D = _side(deck, 1)._cross[1]
	var previous := _center(pin)
	var step := 0.0
	var crossed_steel := {}
	var lifted := 0.0
	var clear := 0.0
	var opened := -1
	for tick: int in DELIVERY:
		await get_tree().physics_frame
		var center := _center(pin)
		step = maxf(step, center.distance_to(previous))
		previous = center
		for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD):
			if ComponentRegistry.component_of(hit.collider) == &"distributor.assembly":
				crossed_steel[tick] = center
		if opened < 0 and center.x > guide.global_position.x:
			# Station 03 comes first in the order of this side. It opens too late for this pin.
			deck.take_carried_pin(_parked(deck, 3))
			opened = tick
			lifted = guide.global_position.y - float(guide.get("rest_y"))
			var bar := (guide.get_child(0) as CollisionShape3D).shape as BoxShape3D
			clear = guide.global_position.y - bar.size.y * 0.5 - (center.y + PinDeck.PIN_RADIUS_M)
		if pin.spot > 0:
			break
	assert_gt(opened, 0)
	# The pin no longer climbs a rail. The guide goes up and lets it through (docs/RIGID_MACHINE.md).
	assert_gt(lifted, 0.04)
	assert_gt(clear, 0.0, "the bar of the guide is above the lying pin when it goes under")
	assert_lt(step, 0.025)
	assert_true(crossed_steel.is_empty(), str(crossed_steel))
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 10)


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
