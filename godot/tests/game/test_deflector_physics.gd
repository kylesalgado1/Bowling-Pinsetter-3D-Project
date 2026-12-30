extends GutTest
## The strike is local. A released body must still travel to a real shovel.

const Pan := preload("res://scripts/bowling/elevator_pan.gd")
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
## Where a loose pin lies against the low flare, to the side of the centre line.
const FLARE_X := 0.48
## Turned like this, a pin meets the low flare away from the ball door along
## its whole side: 21 degrees of the flare less 7 of the pin's own taper.
const FLAT_YAW := 0.24
var hall: BowlingLane
var deck: PinDeck
var previous_mode: StringName


func before_each() -> void:
	previous_mode = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(3)
	deck = hall.deck
	hall.controller.clock_running = false


func after_each() -> void:
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func _queue(machine: PinDeck, index: int, column: int) -> Pin:
	var pin := machine.pins[index]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	pin.place(Transform3D(axis, machine._band_slot(column) - axis * MID))
	machine._queue_pin(pin, column)
	return pin


func _on_band(machine: PinDeck, index: int, side: int, yaw := 0.07) -> Pin:
	var pin := machine.pins[index]
	var facing := -1 if side > 0 else 1
	var axis := Basis(Vector3.UP, -side * yaw) * Basis(Vector3.BACK, facing * PI * 0.5)
	var center := machine.spots[1].origin + Vector3(side * 0.447, 0.0, -1.495)
	center.y = machine._band_support(axis.y, center)
	pin.spot = 0
	pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)
	return pin


func _reaches_plate(machine: PinDeck, pin: Pin) -> bool:
	for tick: int in 160:
		if machine._touches_deflector(pin) and absf(pin.angular_velocity.dot(pin.global_basis.y)) > 1.0:
			return true
		await get_tree().physics_frame
	return false


## A kick is for a pin that is stuck at the plate (MAINTENANCE.md, "Kick a red
## elevator plate"). At its first touch it can still run at half the speed of
## the band. The steel must stop it within the same 160 ticks.
func _stops_at_plate(machine: PinDeck, pin: Pin) -> bool:
	var met := false
	for tick: int in 160:
		met = met or (machine._touches_deflector(pin) and absf(pin.angular_velocity.dot(pin.global_basis.y)) > 1.0)
		# A kick reaches 6 mm.
		if met and machine._touches_deflector(pin, 0.006) and pin.linear_velocity.z > -0.1 * BallReturn.BAND_M_S:
			return true
		await get_tree().physics_frame
	return false


## Laid down against its plate instead of rolling there.
func _at_plate(machine: PinDeck, index: int, side: int) -> Pin:
	var pin := _on_band(machine, index, side)
	for step: int in 400:
		if machine._touches_deflector(pin):
			break
		pin.global_position.z -= 0.001
	return pin


## In front of the chain, on the line where the pans come up.
func _reaches_opening(machine: PinDeck, pin: Pin) -> bool:
	for tick: int in 300:
		var center := pin.to_global(MID)
		if absf(center.x - machine._center_x) < PinDeck.PIN_RADIUS_M and center.z < machine._lift.pin_center(0.0).z:
			return true
		await get_tree().physics_frame
	return false


## Keep the pickup order. A reservation or a brief bounce off the sheet
## does not count until the shovel actually carries this body upwards.
func _climbs(pins: Array[Pin], timeout: int) -> Dictionary:
	var loads := {}
	var raised := {}
	for tick: int in timeout:
		await get_tree().physics_frame
		for pin: Pin in pins:
			if raised.has(pin):
				continue
			var machine := pin.get_parent() as PinDeck
			var entry: Dictionary = machine._on_path.get(pin, {})
			if not entry.has("lift_s"):
				continue
			loads.get_or_add(pin, entry.tray)
			if pin.to_global(MID).y > 0.05:
				raised[pin] = true
		if raised.size() == pins.size():
			break
	for pin: Pin in pins:
		assert_true(raised.has(pin), "%s must climb, at %s" % [pin.name, pin.to_global(MID)])
	return loads


## What the physics server holds now. The node's own velocity only
## shows an impulse after the next step.
func _server_velocity(pin: Pin, state := PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY) -> Vector3:
	return PhysicsServer3D.body_get_state(pin.get_rid(), state)


func test_a_loaded_pin_along_the_pit_lip_pulls_clear_of_the_pile() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	hall.controller.clock_running = true
	# A swept pile at the lip with the bottom pin pointing lengthwise.
	var centers := [Vector3(-0.184, -0.225, -0.988), Vector3(-0.338, -0.156, -0.964),
		Vector3(-0.243, -0.272, -1.130), Vector3(-0.279, -0.120, -1.038)]
	var axes := [Vector3(-0.997, -0.052, 0.061), Vector3(0.994, -0.013, 0.106),
		Vector3(0.174, -0.113, 0.978), Vector3(-0.882, 0.371, 0.292)]
	var pile: Array[Pin] = [deck.pins[0], deck.pins[1], deck.pins[3], deck.pins[7]]
	for i: int in pile.size():
		var axis := Basis(Quaternion(Vector3.UP, axes[i].normalized()))
		var center: Vector3 = deck.spots[1].origin + centers[i]
		pile[i].release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)
	await wait_physics_frames(365)
	for pin: Pin in pile:
		assert_lt(pin.to_global(MID).z, deck._band_lip_z - PinDeck.PIN_RADIUS_M, pin.name)
	assert_lt(pile[2].to_global(MID).z, deck._band_slot(0).z, "the lengthwise pin reaches the intake")
	await _climbs(pile, 1700)


func test_pins_reach_the_red_plates_with_their_incoming_skew() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	hall.controller.clock_running = true
	# Same side of the sheet, same crown direction, opposite yaw. Neither
	# end has reached the steel yet, so their headings should stay distinct.
	for view: PinsetterView in hall.views:
		var machine := view.deck
		var side := -1 if view.number % 2 else 1
		var yaw := 0.18 if view.number <= 2 else -0.18
		var axis := Basis(Vector3.UP, yaw) * Basis(Vector3.BACK, -side * PI * 0.5)
		# The low flares reach farther up the belt than the red uprights.
		# Start before them. This distance was found by trial.
		var start := machine.spots[1].origin + Vector3(side * 0.42, 0.0, -1.40)
		start.y = machine._band_support(axis.y, start)
		var pin := machine.pins[0]
		pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.PIT)
		# A pin rides in at nearly the speed of the band. A much slower one
		# slips, spins up and turns on its taper on the way.
		pin.linear_velocity = Vector3.FORWARD * (0.8 * BallReturn.BAND_M_S)
	# Look at them on the last stretch of open belt. They meet the flares about
	# 1.67 m behind the head spot.
	for tick: int in 32:
		if hall.views.all(func(view: PinsetterView) -> bool:
				return view.deck.pins[0].to_global(MID).z - view.deck.spots[1].origin.z < -1.57):
			break
		await get_tree().physics_frame
	for view: PinsetterView in hall.views:
		var pin := view.deck.pins[0]
		var axis := pin.global_basis.y
		var yaw := atan2(-axis.z * signf(axis.x), absf(axis.x))
		assert_false(view.deck._touches_deflector(pin))
		assert_lt(pin.to_global(MID).z - view.deck.spots[1].origin.z, -1.56)
		assert_gt(yaw if view.number <= 2 else -yaw, 0.08, "approach angle survives on the open belt")


func test_wide_arrivals_roll_against_the_red_faces_before_pickup() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var touched := {}
	var rolled := {}
	var turned := {}
	var moved_inward := {}
	var arrived := {}
	var peak_side_speed := 0.0
	var rebound := 0.0
	var lifted := {}
	hall.controller.clock_running = true
	for view: PinsetterView in hall.views:
		var machine := view.deck
		var side := -1 if view.number % 2 else 1
		var axis := Basis(Vector3.BACK, side * PI * (0.5 if view.number <= 2 else -0.5))
		var start := machine.spots[1].origin + Vector3(side * 0.48, -0.252, -1.14)
		var pin := machine.pins[0]
		pin.release_at(Transform3D(axis, start - axis * MID), Pin.State.PIT)
	for tick: int in 820:
		await get_tree().physics_frame
		for view: PinsetterView in hall.views:
			var machine := view.deck
			var pin := machine.pins[0]
			var at := pin.to_global(MID) - machine.spots[1].origin
			if absf(at.x) > PinDeck.DEFLECTOR_INNER.x and at.z < -1.6:
				for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD, 0.004):
					if ComponentRegistry.component_of(hit.collider) == ComponentRegistry.mounted_id(PinDeck.ELEVATOR, view.number):
						touched[pin] = true
						if absf(pin.angular_velocity.dot(pin.global_basis.y)) > 0.5:
							rolled[pin] = true
			# The end that has reached the ramp counts. The middle also moves back up the belt when
			# the pin only turns lengthwise in front of the shovels.
			var crown := pin.to_global(Vector3.UP * Pin.HEIGHT_M)
			var past := minf(pin.global_position.z, crown.z) - (machine._lift.pin_center(0.0).z + Pan.START_Z)
			if past < 0.0:
				arrived[pin] = true
			if arrived.has(pin):
				rebound = maxf(rebound, past)
			if touched.has(pin):
				# Either end may lead. As the pin leaves the angled steel
				# its inner end should be visibly farther down the belt.
				if pin.is_free() and not pin.freeze:
					peak_side_speed = maxf(peak_side_speed, absf(pin.linear_velocity.x))
					if absf(at.x) < PinDeck.PIN_RADIUS_M:
						moved_inward[pin] = true
					elif absf(at.x) < PinDeck.DEFLECTOR_INNER.x:
						var axis := pin.global_basis.y
						var lead := signf(at.x * axis.x) * axis.z * Pin.HEIGHT_M
						if lead > 0.050:
							turned[pin] = true
			if machine._on_path.get(pin, {}).has("lift_s"):
				lifted[pin] = true
		if lifted.size() == hall.views.size():
			break
	assert_eq(touched.size(), 4, "each side reaches the actual flared face")
	assert_eq(rolled.size(), 4, "both pin headings roll at the plate")
	assert_eq(turned.size(), 4, "each pin turns with its flare as it rolls toward the ramp")
	assert_lt(peak_side_speed, BallReturn.BAND_M_S * 1.25, "the sheet cannot fling an isolated pin sideways")
	assert_eq(moved_inward.size(), 4, "every pin rolls in from the side before the shovel takes control")
	assert_eq(arrived.size(), 4)
	assert_lt(rebound, PinDeck.PIN_RADIUS_M, "an open ramp accepts a side arrival without sending it back up the belt")
	assert_eq(lifted.size(), 4, "the same four pins ride the elevator unaided")


func test_both_guides_and_the_open_center_feed_the_elevator_without_a_kick() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var left := _queue(deck, 0, 0)
	var right := _queue(deck, 1, 1)
	assert_eq(deck.kick_deflector(-1), 0, "the straight guides are out of reach")
	var direct := hall.views[1].deck
	var center := _on_band(direct, 0, 0)
	hall.controller.clock_running = true
	var loose := {}
	var diverted := false
	for tick: int in 150:
		await get_tree().physics_frame
		for pin: Pin in [left, right, center]:
			if pin.is_free() and not pin.freeze:
				loose[pin] = true
		if direct._touches_deflector(center) or absf(center.to_global(MID).x - direct._center_x) > PinDeck.PIN_RADIUS_M:
			diverted = true
	assert_eq(loose.size(), 3, "both queues release onto the same loose feed as the center")
	assert_false(diverted, "a centered pin rolls directly to the ramp")
	await _climbs([left, right, center], 1000)


func test_both_front_pins_roll_up_to_the_real_red_plates_and_can_be_kicked() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	hall.controller.clock_running = true
	var pins: Array[Pin] = []
	for side: int in [-1, 1]:
		var machine := hall.views[0 if side < 0 else 1].deck
		var pin := _on_band(machine, 0, side, FLAT_YAW)
		pins.append(pin)
		assert_true(await _stops_at_plate(machine, pin), "actual contact on side %d" % side)
		var before := pin.global_transform
		var velocity := pin.linear_velocity
		assert_gt((pin.to_global(MID).x - machine._center_x) * side, PinDeck.DEFLECTOR_INNER.x)
		assert_gt(absf(pin.angular_velocity.dot(pin.global_basis.y)), 1.0, "roll at the plate")
		assert_false(pin.freeze)
		assert_eq(machine.kick_deflector(side), 1)
		assert_eq(pin.global_transform, before, "no pose change at impact")
		await get_tree().physics_frame
		assert_gt((velocity.x - pin.linear_velocity.x) * side, 0.35, "inward impulse")
		assert_gt(pin.linear_velocity.z, 0.1, "back onto the sheet")
		assert_false(pin.global_basis.is_equal_approx(before.basis))
	await _climbs(pins, 1000)


## An arriving pin still has about half the speed of the band when it meets the plate. A kick at that moment
## pushes it as hard as one that lies there. Whether it flies back depends on how fast it came.
func test_a_kick_at_the_first_touch_pushes_an_arriving_pin_inward_and_back() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	hall.controller.clock_running = true
	for side: int in [-1, 1]:
		var machine := hall.views[0 if side < 0 else 1].deck
		var pin := _on_band(machine, 0, side)
		assert_true(await _reaches_plate(machine, pin), "actual contact on side %d" % side)
		var before := pin.linear_velocity
		assert_eq(machine.kick_deflector(side), 1)
		await get_tree().physics_frame
		var push := pin.linear_velocity - before
		gut.p("push at first touch %s from %s" % [push, before])
		assert_gt(-push.x * side, 0.35, "inward")
		assert_gt(push.z, 0.35, "back, away from the elevator")


func test_a_pin_already_waiting_on_the_plate_gets_the_next_empty_shovel() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	# This chain position only keeps the wait in the opening short.
	deck._lift.advance = 0.20
	deck._lift._pose_chain()
	await wait_physics_frames(2)
	hall.controller.clock_running = true
	# The earlier arrival has the higher rack index. Check physical priority,
	# independent of the order in which the machine iterates the pin array.
	var first := _on_band(deck, 1, 1)
	assert_true(await _reaches_plate(deck, first))
	# Only contact picks a pin up, so it waits where the plate leads it, in
	# the opening. A pan that passes while it still rolls in cannot take it.
	assert_true(await _reaches_opening(deck, first), "the plate leads the first arrival into the opening")
	var later := _on_band(deck, 0, -1)
	assert_true(await _reaches_plate(deck, later))
	assert_false(deck._on_path.get(first, {}).has("lift_s"))
	var next := deck._lift.empty_tray({}, true)
	for tick: int in 300:
		if next > 0:
			break
		await get_tree().physics_frame
		next = deck._lift.empty_tray({}, true)
	assert_gt(next, 0)
	var loads := await _climbs([later, first], 1100)
	assert_eq(loads.keys(), [first, later])
	assert_eq(loads.get(first), next, "the first usable shovel takes the first arrival")
	assert_ne(loads.get(later), next, "the other pin takes a separate shovel")


func test_only_the_local_plate_is_struck_and_the_same_pin_climbs() -> void:
	if deck._pickup == null:
		assert_eq(deck.kick_deflector(-1), PinDeck.KICK_UNAVAILABLE)
		return
	hall.controller.clock_running = true
	# Two pins that roll up together on one lane are pulled to the middle by the
	# relief rollers and meet there. So the struck pin rolls up alone, from a set
	# place of the chain (found by trial, 80 to 130 ticks all do), and the other
	# two are laid down at their plates for the kick.
	for view: PinsetterView in hall.views:
		var lift := view.deck._lift
		lift.advance = fposmod(0.075 - lift._shovels[0].rest_s, lift._length)
		lift._pose_chain()
	await wait_physics_frames(105)
	var pin := _on_band(deck, 0, -1, FLAT_YAW)
	assert_true(await _stops_at_plate(deck, pin))
	var other := _at_plate(deck, 1, 1)
	var nearby := hall.views[1].deck
	var neighbour := _at_plate(nearby, 0, -1)
	assert_true(await _reaches_plate(deck, other))
	assert_true(await _reaches_plate(nearby, neighbour))
	for waiting: Pin in [other, neighbour]:
		assert_true((waiting.get_parent() as PinDeck)._touches_deflector(waiting, 0.006), "in reach of a kick on its own plate")
	var before := pin.global_transform
	assert_eq(deck.kick_deflector(-1), 1)
	assert_eq(deck.kick_deflector(-1), PinDeck.KICK_RECOVERING)
	assert_eq(pin.global_transform, before, "impulse without a pose change")
	assert_false(pin.freeze)
	await get_tree().physics_frame
	for untouched: Pin in [other, neighbour]:
		assert_false(untouched.freeze)
		assert_gt(pin.linear_velocity.z - untouched.linear_velocity.z, 0.25, "only the struck plate kicks back")
	await wait_physics_frames(4)
	assert_gt(pin.to_global(MID).distance_to(before * MID), 0.005)
	assert_false(pin.global_basis.is_equal_approx(before.basis))
	# The other pin of this lane is still there and can go first. The struck one has to be up before
	# the machine would stop with a code for a rack that takes too long.
	await _climbs([pin], ControllerMonitors.LOAD_MS * 120 / 1000)
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)
	assert_eq(hall.controller.displayed_code(), "")


func test_loose_pin_on_each_flare_is_knocked_inward_and_collected() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var released: Array[Pin] = []
	for view: PinsetterView in hall.views:
		var machine := view.deck
		machine.set_physics_process(false)
		var side := -1 if view.number % 2 else 1
		var pin := machine.pins[0]
		# Against the exposed low flare, as in test_elevator_kick_controls.
		# A pin balanced on the top edge can be knocked behind the plate.
		var at := machine.spots[1].origin + Vector3(FLARE_X * side, -0.25, -1.606)
		var axis := Basis(Vector3.BACK, side * PI * 0.5)
		pin.release_at(Transform3D(axis, at - axis * MID), Pin.State.PIT)
		# The far pair are pins left at the plate by hand.
		if view.number > 2:
			pin.state = Pin.State.DECK
			pin.shark_return = true
		assert_true(pin.contacts_at(pin.global_transform, PinDeck.BAND_MASK).is_empty())
		pin.sleeping = true
		released.append(pin)
	await wait_physics_frames(2)
	for view: PinsetterView in hall.views:
		assert_eq(view.deck.kick_deflector(-1 if view.number % 2 else 1), 1)
	await wait_physics_frames(8)
	for pin: Pin in released:
		var machine := pin.get_parent() as PinDeck
		assert_lt(absf(pin.to_global(MID).x - machine._center_x), FLARE_X - 0.010)
		assert_gt(pin.angular_velocity.length(), 0.2)
		machine.set_physics_process(true)
	hall.controller.clock_running = true
	await wait_physics_frames(820)
	for pin: Pin in released:
		var machine := pin.get_parent() as PinDeck
		assert_true(machine._on_path.get(pin, {}).has("lift_s"), "lane %d, at %s" % [machine._number, pin.to_global(MID)])
		assert_gt(pin.to_global(MID).y, 0.05)
	await wait_physics_frames(1680)
	for pin: Pin in released:
		var machine := pin.get_parent() as PinDeck
		assert_eq(pin.state, Pin.State.DISTRIBUTOR, "lane %d at %s" % [machine._number, pin.to_global(MID)])
		assert_between(pin.spot, 1, 10)
		assert_eq(hall.views[machine._number - 1].shark.pins_passed, 1)
		assert_eq(hall.controller.displayed_code(machine._number), "")


func test_empty_kick_cannot_take_a_held_pin_a_loaded_shovel_or_deadwood_farther_up_the_band() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var held := deck.pins[0]
	held.hold()
	held.global_position = deck._band_slot(0)
	deck._lift.advance = fposmod(0.03 - deck._lift._shovels[0].rest_s, deck._lift._length)
	deck._lift._pose_chain()
	await wait_physics_frames(2)
	# A pan holds its load by contact alone, so the load is never frozen.
	# This one has just been scooped up. It still leans over the edge of
	# the pan with its base beside the left flare, within reach of a kick.
	var tray := deck.pins[1]
	var travel := deck._lift.shovel_s(1)
	var axis := Basis(Vector3.BACK, -PI * 0.5)
	var seat := deck._lift.pin_center(travel) + Vector3(-0.02, 0.0, 0.04)
	assert_true(tray.contacts_at(Transform3D(axis, seat - axis * MID), Pin.FREE_MASK).is_empty(), "the load starts outside the steel")
	tray.release_at(Transform3D(axis, seat - axis * MID), Pin.State.PATH)
	tray.ride_shovel()
	deck._queue_pin(tray)
	var entry: Dictionary = deck._on_path[tray]
	entry.tray = 1
	entry.lift_s = travel
	assert_true(deck._touches_deflector(tray, 0.006), "the load is close enough to be struck")
	var loose := deck.pins[2]
	loose.release_at(Transform3D(Basis.IDENTITY, deck._band_slot(6)), Pin.State.PIT)
	assert_eq(deck.kick_deflector(-1), 0)
	assert_true(held.freeze)
	assert_false(tray.freeze)
	assert_eq(_server_velocity(tray), Vector3.ZERO)
	assert_eq(_server_velocity(tray, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY), Vector3.ZERO)
	assert_eq(tray.state, Pin.State.PATH)
	assert_same(deck._on_path.get(tray), entry)
	assert_eq(entry.tray, 1)
	assert_eq(entry.lift_s, travel)
	assert_eq(_server_velocity(loose), Vector3.ZERO)
	assert_eq(_server_velocity(loose, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY), Vector3.ZERO)
	deck.reset_all()
	assert_eq(deck.kick_deflector(1), 0, "reset clears the cooldown")
