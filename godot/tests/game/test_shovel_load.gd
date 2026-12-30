extends GutTest
## Use the machine's own rack, powered sheet and moving chain. Only the
## starting poses are supplied. The loose upper body has no assigned tray.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const BAND := &"ball_return.transport_band"
var previous: StringName
var hall: BowlingLane
var deck: PinDeck


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	deck = hall.deck
	hall.controller.clock_running = true


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func _drop(pin: Pin, center: Vector3) -> void:
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var pose := Transform3D(axis, center - axis * MID)
	var hits := pin.contacts_at(pose, PinDeck.BAND_MASK)
	assert_true(hits.is_empty(), "%s starts clear of %s" % [pin.name, hits])
	pin.spot = 0
	pin.release_at(pose, Pin.State.PIT)
	pin.max_contacts_reported = 24


func _feed(pin: Pin, at_comb := false) -> int:
	var center := deck.spots[1].origin + Vector3(0.0, 0.0, -1.375)
	center.y = deck._band_support(Vector3.LEFT, center)
	if at_comb:
		center = deck._lift._flights[0].to_global(Vector3(0.0, 0.077, 0.060))
	_drop(pin, center)
	for tick: int in 520:
		await get_tree().physics_frame
		var entry: Dictionary = deck._on_path.get(pin, {})
		if entry.has("lift_s"):
			return entry.tray
	return 0


func _contacts(pin: Pin) -> Array[Node]:
	var bodies: Array[Node] = []
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		var body := state.get_contact_collider_object(i) as Node
		if body != null and not bodies.has(body):
			bodies.append(body)
	return bodies


func _touches_tray(pin: Pin, tray: int) -> bool:
	var support := StringName("elevator.shovel.%02d" % tray)
	for body: Node in _contacts(pin):
		if ComponentRegistry.component_of(body) == support:
			return true
	return false


func test_a_second_pin_rises_on_the_first_then_rolls_onto_the_sheet_for_another_shovel() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var lower := deck.pins[0]
	var upper := deck.pins[1]
	var tray := await _feed(lower, true)
	assert_gt(tray, 0)
	if tray <= 0:
		return
	# The second pin rests above and a little ahead of the belly of the first at the lower
	# turn. Neither is moved by the test once the upper body is released.
	await wait_physics_frames(1)
	_drop(upper, lower.to_global(MID) + Vector3(0.0, 0.130, 0.010))
	var contact_height := INF
	var rise := 0.0
	var drop := 0.0
	var stayed_dynamic := true
	var touched := false
	var supported := false
	var blocked := false
	var landed := -1
	var next := 0
	var raised := false
	for tick: int in 800:
		await get_tree().physics_frame
		if deck.elevator_contact.blocking_body() != null:
			blocked = true
		var center := upper.to_global(MID)
		stayed_dynamic = stayed_dynamic and not lower.freeze and not upper.freeze
		if landed < 0 and upper.is_free() and not upper.freeze:
			var contacts := _contacts(upper)
			if lower in contacts and center.y > lower.to_global(MID).y + PinDeck.PIN_RADIUS_M:
				touched = true
				contact_height = minf(contact_height, center.y)
				rise = maxf(rise, center.y - contact_height)
				if not lower.freeze and _touches_tray(lower, tray):
					supported = true
			if touched and lower not in contacts and deck._pit_speed(center) > 0.0:
				for body: Node in contacts:
					if ComponentRegistry.component_of(body) == BAND:
						landed = tick
						drop = contact_height + rise - center.y
		var entry: Dictionary = deck._on_path.get(upper, {})
		if not entry.has("lift_s"):
			continue
		if next == 0:
			assert_gte(landed, 0, "the upper pin hit the moving sheet before pickup")
			assert_gt(tick, landed)
			next = entry.tray
		if center.y > deck._band_y + 0.20:
			raised = true
			break
	assert_true(touched, "the upper pin made direct contact with the rising load")
	assert_true(supported, "the mounted flight supported both bodies together")
	assert_true(stayed_dynamic, "neither body is clamped during pickup or rejection")
	assert_gt(rise, 0.0, "the loose passenger rises with the load before rolling clear")
	assert_gt(drop, PinDeck.PIN_RADIUS_M, "the passenger falls back to the belt under gravity")
	assert_false(blocked, "a loose passenger has room to roll off without stopping the chain")
	assert_gt(next, 0)
	assert_ne(next, tray)
	assert_true(raised)
	assert_eq(deck._on_path.get(lower, {}).get("tray"), tray)
	assert_gt(lower.to_global(MID).y, upper.to_global(MID).y)
	assert_same(deck.pins[0], lower)
	assert_same(deck.pins[1], upper)
	assert_eq(hall.controller.displayed_code(), "")


func test_pin_can_settle_back_onto_a_shovel_between_the_centering_shoes() -> void:
	var pin := deck.pins[0]
	var tray := await _feed(pin, true)
	assert_gt(tray, 0)
	if tray <= 0:
		return
	# Let the actual blade carry it beyond the first pitch. Remove only
	# the contact record, as when an oblique pin rolls over its base.
	for tick: int in 580:
		await get_tree().physics_frame
		if deck._lift.shovel_s(tray) > deck._lift._pitch + 0.025 and _touches_tray(pin, tray):
			break
	assert_gt(deck._lift.shovel_s(tray), deck._lift._pitch)
	assert_eq(deck.intake._support(pin), tray)
	deck._release_band_pin(pin, deck._on_path[pin])
	assert_true(pin.is_free())
	var pose := pin.global_transform
	var velocity := pin.linear_velocity
	deck.intake.observe()
	assert_eq(deck._on_path.get(pin, {}).get("tray", 0), tray, "Only the blade bearing the pin registers it")
	assert_eq(pin.global_transform, pose)
	assert_eq(pin.linear_velocity, velocity)
	assert_false(pin.freeze)


func test_a_rising_pin_responds_to_a_small_lateral_impulse_on_its_shovel() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	# Take a spare from behind its gate. While ten bows and both spares fill every place
	# upstairs, a loaded shovel rests at the cam (ADR 0007). One free place keeps it moving.
	var pin := deck.free_distributor_pin()
	assert_eq(pin.spot, 0, "a spare, none of the ten on the bows")
	var tray := await _feed(pin)
	assert_gt(tray, 0)
	if tray <= 0:
		return
	assert_false(deck.transfers.full(), "one place upstairs is free")
	var height := 0.0
	for tick: int in 350:
		await get_tree().physics_frame
		height = deck._on_path.get(pin, {}).get("lift_s", 0.0)
		if height > 0.12:
			break
	assert_gt(height, 0.12)
	assert_false(pin.freeze, "the body is dynamic on the ascending run")
	if pin.freeze:
		return
	var supported := false
	var start := pin.to_global(MID)
	var before := pin.linear_velocity.x
	# A free 0.10 m/s velocity change is small compared with the tray width.
	pin.apply_central_impulse(Vector3.RIGHT * pin.mass * 0.10)
	await get_tree().physics_frame
	assert_gt(pin.linear_velocity.x - before, 0.025)
	assert_gt(pin.to_global(MID).x - start.x, 0.0002)
	for tick: int in 50:
		await get_tree().physics_frame
		if _touches_tray(pin, tray):
			supported = true
	assert_true(supported, "Jolt reports the actual mounted flight supporting this pin")
	assert_gt(pin.to_global(MID).y - start.y, 0.02)
	assert_eq(deck._on_path.get(pin, {}).get("tray"), tray)
	assert_eq(hall.controller.displayed_code(), "")
	# Run the same load over the tipping cam. The handover must keep
	# its actual speed and pose as the belly rolls over the bead.
	var previous_center := pin.to_global(MID)
	var previous_speed := 0.0
	var on_cam := false
	var discharged := false
	for tick: int in 1750:
		await get_tree().physics_frame
		var entry: Dictionary = deck._on_path.get(pin, {})
		var point := pin.to_global(MID)
		if entry.get("tray", 0) < 0:
			assert_true(on_cam, "the pan supported the pin into the cam")
			assert_lt(point.distance_to(previous_center), 0.010)
			assert_gt(entry.exit_speed, 0.05)
			assert_almost_eq(entry.exit_speed, previous_speed, 0.15)
			assert_false(pin.freeze, "the pin enters the turning wedges as a live body")
			discharged = true
			break
		if pin.freeze or entry.get("tray") != tray:
			fail_test("lost the dynamic load before it rolled over the lip")
			return
		if entry.lift_s > deck._tip_at - PinDeck.ShovelLoad.CAM_LENGTH:
			on_cam = on_cam or _touches_tray(pin, tray)
		previous_center = point
		previous_speed = pin.linear_velocity.z
	assert_true(discharged)


func test_stopped_axle_allows_the_shovel_to_yield_to_load_and_spring_back() -> void:
	hall.controller.clock_running = false
	var flight := deck._lift._flights[1]
	await wait_physics_frames(12)
	var at := flight.global_position
	var angle := flight.rotation.x
	var chain := deck._lift.advance
	assert_false(flight.freeze)
	flight.apply_impulse(Vector3.DOWN * 0.28, Vector3.BACK * 0.055)
	await wait_physics_frames(2)
	assert_gt(flight.rotation.x, angle + 0.001)
	assert_lt(at.distance_to(flight.global_position), 0.002)
	await wait_physics_frames(40)
	assert_almost_eq(flight.rotation.x, angle, 0.001)
	assert_eq(deck._lift.advance, chain)


func test_crowd_gear_responds_to_pressure_and_keeps_a_loaded_pan_moving() -> void:
	var gear := deck._lift.feed_clutch
	var dt := 1.0 / Engine.physics_ticks_per_second
	gear.reset()
	for tick: int in 120:
		gear.step(dt, 16.0, 0.0)
	assert_eq(gear.ratio, 1.0, "one pin resting on the sheet leaves the normal reduction in gear")
	gear.step(dt, 100.0, 0.0)
	assert_eq(gear.ratio, 1.0, "a brief impact does not change the drive")
	for tick: int in 90:
		var previous_ratio: float = gear.ratio
		gear.step(dt, 100.0, 0.0)
		assert_between(gear.ratio - previous_ratio, 0.0, 0.03, "the clutch takes up gradually")
	var loaded_ratio: float = gear.ratio
	assert_gt(loaded_ratio, 1.0)
	for tick: int in 120:
		gear.step(dt, 0.0, deck.pins[0].mass)
	assert_eq(gear.ratio, loaded_ratio, "the last passenger still weighs on the chain")
	for tick: int in 120:
		gear.step(dt, 0.0, 0.0)
	assert_eq(gear.ratio, 1.0, "both the band and the chain are empty")


## Whether a shovel pressed 5 mm off its axle relieves the band.
func _relieves() -> bool:
	deck._lift.deflection = 0.005
	return deck.belts._back_pressure()


## Whether 100 N on the sheet for 0.1 s engages the faster sprocket.
func _crowds() -> bool:
	deck._lift.feed_clutch.reset()
	for tick: int in 12:
		deck.belts.motor.supported_n = 100.0
		deck._lift.on_game_time(1.0 / Engine.physics_ticks_per_second)
	return deck._lift.feed_clutch.engaged


## A pin beside the return door can hold a ball there for good. Without relief
## for the pins behind it the chain slips and EJ stops a sound elevator.
func test_a_ball_held_at_the_door_gives_way_to_the_pins() -> void:
	# A frozen ball stands in for the held one, where a recorded throw stopped.
	# It has no layer, so it touches nothing and the return leaves it alone.
	var ball := BowlingBall.create(16)
	ball.freeze = true
	ball.collision_layer = 0
	ball.collision_mask = 0
	hall.add_child(ball)
	var held := Vector3(0.593, -0.215, -19.778)
	ball.global_position = held
	await wait_physics_frames(12)
	assert_true(deck._lift.is_turning())
	assert_true(deck.belts.ball_at_cushion(), "an arriving ball goes before the pins")
	assert_false(_relieves())
	assert_false(_crowds())
	await wait_physics_frames(300)
	assert_false(deck.belts.ball_at_cushion(), "a ball that is held has lost its turn")
	for swing: int in 4:
		ball.global_position = held + Vector3.LEFT * (0.05 * (swing % 2))
		await wait_physics_frames(12)
		assert_false(deck.belts.ball_at_cushion(), "rocking on the spot is no progress")
	assert_true(_relieves())
	assert_true(_crowds())
	ball.global_position = held + Vector3.RIGHT * 0.05
	await wait_physics_frames(2)
	assert_true(deck.belts.ball_at_cushion(), "it is on its way again")
	# The even lane's door is on the other side.
	var even := hall.views[1].deck
	var place := Vector3(even._center_x - (held.x - deck._center_x), held.y, held.z)
	ball.global_position = place
	even.belts._stops.clear()
	for tick: int in 300:
		even.belts._watch_balls(1.0 / Engine.physics_ticks_per_second)
	assert_false(even.belts.ball_at_cushion())
	ball.global_position = place + Vector3.RIGHT * 0.05
	even.belts._watch_balls(1.0 / Engine.physics_ticks_per_second)
	assert_false(even.belts.ball_at_cushion(), "away from its door is no progress")
	ball.global_position = place + Vector3.LEFT * 0.05
	even.belts._watch_balls(1.0 / Engine.physics_ticks_per_second)
	assert_true(even.belts.ball_at_cushion())


func test_a_brief_overload_can_fold_the_pan_before_the_backup_spring_engages() -> void:
	var pan := deck._lift._flights[1]
	var dt := 1.0 / Engine.physics_ticks_per_second
	var normal := pan._follower_capacity(0.15, 0.0, dt)
	var brief := pan._follower_capacity(0.15, 0.006, dt)
	assert_lt(brief, normal, "a top-heavy load can tip the shovel")
	var bound := brief
	for tick: int in 120:
		bound = pan._follower_capacity(0.15, 0.006, dt)
	assert_gt(bound, normal, "sustained axle pressure takes up the second spring")
	assert_lte(bound, pan.LIMIT, "a blocked pan still has limited torque")
	assert_eq(pan._follower_capacity(0.06, 0.006, dt), brief, "the second spring clears the lower ramp")
	for tick: int in 120:
		pan._follower_capacity(0.15, 0.0, dt)
	assert_eq(pan._follower_capacity(0.15, 0.006, dt), brief, "the spring unloads when the pressure clears")


func test_crowded_band_never_runs_away_from_the_elevator() -> void:
	var belt := deck.belts
	var run := belt.motor.runs[belt._sheet.get_rid()]
	assert_eq(run.axis, Vector3.FORWARD)
	assert_eq(hall.request_set(1), "")
	var lowest_command := INF
	var lowest_speed := INF
	var peak_load := 0.0
	var distance := 0.0
	for tick: int in 900:
		await get_tree().physics_frame
		lowest_command = minf(lowest_command, run.demand)
		lowest_speed = minf(lowest_speed, run.speed)
		peak_load = maxf(peak_load, belt.motor.supported_n)
		distance += run.speed / Engine.physics_ticks_per_second
	assert_gt(peak_load, 40.0, "a full sweep must load the sheet")
	assert_gt(distance, 1.0, "the sheet must carry the rack towards the elevator")
	assert_gte(lowest_command, 0.0, "pressure cannot request a reverse gear")
	assert_gte(lowest_speed, 0.0, "the loaded sheet can slow or stall but cannot backdrive")


func test_band_surface_coasts_forward_with_the_pulley_after_power_is_cut() -> void:
	var feed := deck.belts
	var motor := feed.motor
	var pulley := motor.runs[feed._sheet.get_rid()]
	var shaft := deck._lift
	var band: Dictionary
	for item: Dictionary in shaft._scrolls:
		if item.key == "scroll_transport_band":
			band = item
			break
	assert_false(band.is_empty())
	if band.is_empty():
		return
	var dt := 1.0 / Engine.physics_ticks_per_second
	var store := hall.controller.machine(1).store
	assert_true(store.set_field(shaft.ELEVATOR, ComponentStore.FIELD_OPERATIONAL_STATUS, "stopped"))
	motor.drive(feed._sheet, 0.0)
	pulley.speed = 0.40
	var initial: float = band.advance
	var coast := 0.0
	for tick: int in 60:
		coast += pulley.speed * dt
		shaft.on_game_time(dt)
		motor.step(dt)
	assert_gt(coast, 0.0)
	assert_almost_eq(float(band.advance) - initial, coast, 0.000001)
	assert_almost_eq(pulley.speed, 0.0, 0.000001)


func test_pit_pulley_stops_at_the_backstop_and_roller_lead_stays_forward() -> void:
	var feed := deck.belts
	var drive := feed.motor
	var sheet := drive.runs[feed._sheet.get_rid()]
	drive.drive(feed._sheet, -0.8)
	assert_eq(sheet.demand, 0.0, "no reverse gear on this pulley")
	# A momentary overload at the bearing cannot backdrive the sheet.
	sheet.speed = -0.15
	drive.step(1.0 / 120.0)
	assert_eq(sheet.speed, 0.0)
	var near := feed._pit.position.z + 0.18
	var mid := Vector3(deck._center_x, feed._pit.end.y, near)
	for side: int in [-1, 1]:
		var point := mid + Vector3.RIGHT * side * 0.24
		drive.infeed_engaged = true
		drive.piled = true
		drive.relief_engaged = false
		var collect := drive._sheet_tangent(point)
		assert_lt(side * collect.x, 0.0)
		assert_lt(collect.z, 0.0)
		drive.relief_engaged = true
		var spread := drive._sheet_tangent(point)
		assert_gt(side * spread.x, 0.0)
		assert_lt(spread.z, 0.0)
		assert_almost_eq(spread.length(), 1.0, 0.00001)
		assert_eq(drive._sheet_tangent(mid), Vector3.FORWARD)
		assert_eq(drive._sheet_tangent(point + Vector3.BACK * 0.45), Vector3.FORWARD)
		drive.gathering = true
		var gather := drive._sheet_tangent(point)
		assert_lt(side * gather.x, 0.0)
		assert_lt(gather.z, 0.0, "the forward lead stays positive through a jam")
		drive.gathering = false
		drive.piled = false
		assert_lt(side * drive._sheet_tangent(point).x, 0.0, "a last pin is guided in before the clutch lets go")
		drive.infeed_engaged = false
		var light := drive._sheet_tangent(point)
		assert_lt(side * light.x, 0.0, "a light load can roll off the wall")
		assert_lt(light.z, 0.0)
	drive.reset()
	assert_false(drive.relief_engaged)


func test_pressure_clutch_needs_chain_travel_and_load() -> void:
	# An isolated shaft lets us vary load and displacement independently.
	# No pin or working elevator is moved to supply those measurements.
	var shaft := ElevatorDrive.new()
	var feed := deck.belts
	feed.reset()
	feed.motor.reaction_n = 0.0
	for step: int in 150:
		shaft.advance += shaft._link_pitch
		feed._clutch_fraction(shaft)
	assert_eq(feed._clutch_m, 0.0, "a free band does not wind the clutch")
	feed.motor.reaction_n = 15.0
	for step: int in 150:
		feed._clutch_fraction(shaft)
	assert_eq(feed._clutch_m, 0.0, "pressure without shaft travel does no work")
	for step: int in 150:
		shaft.advance += shaft._link_pitch
		feed._clutch_fraction(shaft)
	assert_eq(feed._clutch_fraction(shaft), 1.0)
	assert_eq(feed.side_drive(), 0.0, "the spreaders engage before the side drive")
	var resting_edge := feed.motor.feeler_z
	var intermediate_edge := false
	var partial := false
	for step: int in ceili(shaft._length / shaft._link_pitch):
		shaft.advance += shaft._link_pitch
		feed._clutch_fraction(shaft)
		var reach := feed.motor.feeler_z - resting_edge
		intermediate_edge = intermediate_edge or (reach > 0.001 and reach < 0.054)
		partial = partial or (feed.side_drive() > 0.0 and feed.side_drive() < 1.0)
	assert_true(intermediate_edge, "spring travel progressively loads more of the sheet")
	assert_almost_eq(feed.motor.feeler_z - resting_edge, 0.055, 0.0001)
	assert_true(partial, "drive ratio changes progressively with chain travel")
	assert_almost_eq(feed.side_drive(), 1.0, 0.0001, "sustained load engages the side drive")
	var loaded := feed._clutch_m
	shaft.advance -= shaft._link_pitch
	feed._clutch_fraction(shaft)
	assert_eq(feed._clutch_m, loaded, "manual reverse cannot wind the clutch further")
	feed.motor.reaction_n = 0.0
	shaft.advance += shaft._link_pitch
	feed._clutch_fraction(shaft)
	assert_lt(feed._clutch_m, loaded, "removing pressure lets the clutch relax")
	feed.reset()
	assert_eq(feed._clutch_m, 0.0)
	assert_eq(feed.side_drive(), 0.0)
	assert_eq(feed.motor.feeler_z, resting_edge)
	shaft.free()


func test_a_loaded_flight_releases_the_pressure_clutch() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	var pin := deck.pins[0]
	var tray := await _feed(pin, true)
	assert_gt(tray, 0)
	if tray <= 0:
		return
	var lift := deck._lift
	var pan := lift._flights[tray - 1]
	var feed := deck.belts
	# Preload the clutch spring. The loaded flight must trip the lever
	# before the relaxation from an unloaded sheet could unwind it.
	feed._clutch_m = lift._length * 0.4
	var released := false
	for tick: int in 540:
		await get_tree().physics_frame
		if feed._clutch_m > 0.0:
			continue
		released = true
		assert_true(_touches_tray(pin, tray))
		assert_between(pan.global_position.y - deck._band_y, 0.27, 0.45)
		assert_false(pin.freeze)
		break
	assert_true(released)


func test_pin_grazing_the_flare_stays_outside_the_closed_ball_door() -> void:
	# Lane 1 with 25 settling ticks, immediately before step 1117.
	# Keep the measured roll as well as the base and head orientation.
	# The old thin box reported a spurious 166 mm penetration here.
	var pin := deck.pins[9]
	var basis := Basis(
		Vector3(0.00031387806, -0.69119936, -0.72266412),
		Vector3(-0.98481601, -0.12566900, 0.119769663),
		Vector3(-0.17360112, 0.71165359, -0.68074369))
	var origin := Vector3(0.786988139, -0.246083602, -19.87504578)
	pin.spot = 0
	pin.release_at(Transform3D(basis, origin), Pin.State.PIT)
	pin.linear_velocity = Vector3(-0.05984816, -0.005047745, -0.07752812)
	pin.angular_velocity = Vector3(4.430713, -0.39867765, -0.40612921)
	var worst := 0.0
	var grazed := false
	for tick: int in 50:
		var before := pin.to_global(pin.center_of_mass)
		await get_tree().physics_frame
		var movement := pin.to_global(pin.center_of_mass) - before
		var expected := pin.linear_velocity / Engine.physics_ticks_per_second
		worst = maxf(worst, movement.distance_to(expected))
		for item: Node in _contacts(pin):
			grazed = grazed or item.name == "RightFlare"
	assert_true(grazed)
	assert_lt(worst, 0.010, "no large position correction near the end of the plate")
	assert_false(pin.freeze)


func test_pin_braced_below_the_cushion_loads_the_sheet_at_its_far_end() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	# The neck is at the right cover. Only the belly, about 360 mm
	# forward of the comb, can transmit load to the rubber.
	var direction := Vector3(-0.501448, 0.337333, -0.796716).normalized()
	var centre := deck.intake._anchor + Vector3(0.327313, 0.088710, 0.224251)
	await _check_braced_pin(centre, direction)


func test_pin_braced_against_the_side_wall_can_roll_back_to_the_comb() -> void:
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	# The neck is caught below the cushion while the base rests on
	# the outer edge of the band, upstream of the ordinary side guide.
	var direction := Vector3(0.057793, 0.464182, -0.883852).normalized()
	var centre := deck.intake._anchor + Vector3(-0.699478, 0.110386, 0.411127)
	await _check_braced_pin(centre, direction)


func _check_braced_pin(centre: Vector3, direction: Vector3) -> void:
	var pin := deck.pins[8]
	var basis := Basis(Quaternion(Vector3.UP, direction))
	pin.spot = 0
	pin.release_at(Transform3D(basis, centre - basis * MID), Pin.State.PIT)
	var lifted := false
	var worst := 0.0
	for tick: int in 2160:
		var before := pin.to_global(pin.center_of_mass)
		await get_tree().physics_frame
		var here := pin.to_global(pin.center_of_mass)
		worst = maxf(worst, here.y - before.y)
		if here.y > deck._band_y + 0.55 and deck._on_path.get(pin, {}).get("tray", -1) > 0:
			lifted = true
			break
	assert_true(lifted, "the belt frees the wedged pin and the pan takes its weight")
	assert_lt(worst, 0.012)
	assert_false(pin.freeze)
