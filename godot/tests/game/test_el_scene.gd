extends GutTest
## EL (GS-TS-47-902739-000 p.6-12: "Pin count switch closed continuously"; Table 6-1 p.6-5:
## "Pin Count Switch Shorted for 5 Seconds") on the real main scene, with the core's clock driven by the game clock
## from the physics steps (LaneController). The core decides every state; the scene shows it (SharkDrive) and the hands
## act on it:
## - in normal running each pin passing the shark is one momentary pin_count_pulsed (never a held
##   switch), the fin alternates on every hit and the solenoid linkage follows the fin by the
##   pivot record's rule (travel = stroke * fin angle / flip angle);
## - item 1, pin jam at the shark pin guides (both variants): jammed pins shown at the guides, the
##   linkage held (no travel) exactly while the core's shark_jam keeps the switch closed; EL after
##   5 s; the jammed pins refused while running, grabbed out after STOP/RUN to STOP; the switch
##   opens; verify on the restart and recover;
## - items 2-4 (stuck switch, wiring, CPU): nothing at the guides and the linkage free.
## Physical contact changes are logged separately from electrical overrides.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const Overlap := preload("res://tests/game/pin_overlap.gd")
const SWITCH: StringName = &"shark.pin_count_switch"
const GUIDE: StringName = &"shark.pin_guide"
const LINKAGE: StringName = &"shark.solenoid_linkage"
## On the distributor inside the stopped machine (x, z), as test_procedure_reach's INSIDE_SPOTS.
const INSIDE_SPOT: Vector2 = Vector2(0.15, -19.15)

var center: BowlingCenter = null
var pulses: int = 0


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	pulses = 0
	EventBus.pin_count_pulsed.connect(_on_pulse)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	TestPhysicsWorld.mount(self, center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"crouch"]:
		Input.action_release(action)
	EventBus.pin_count_pulsed.disconnect(_on_pulse)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_pulse() -> void:
	pulses += 1


## A mechanic's pin can keep the white arm up without ever becoming a
## loose guide jam. Move it through the real collider, not the sensor.
## Carry it as a hand does: a live body on the hand's own bounded grip. A
## pin set down step by step has no speed. It shoves the arm off its hinge
## and passes through instead of swinging it.
func _press_rod(deck: PinDeck, pin: Pin) -> void:
	# The arm's own origin gives way under load. Aim from where it hangs.
	var clamp_at := deck.count_rod.global_position
	var middle := Vector3.UP * Pin.HEIGHT_M * 0.5
	var target := Transform3D(Basis(Vector3.BACK, PI / 2.0), clamp_at + Vector3(0.0, -0.18, -0.1))
	pin.grasp()
	pin.place(target.translated_local(-middle))
	for step: int in 44:
		target.origin.z = clamp_at.z + minf(0.12, -0.1 + step * 0.006)
		HandGrab.drive_grip(pin, pin.global_transform.translated_local(middle), target, 1.0 / Engine.physics_ticks_per_second)
		await get_tree().physics_frame
	# Then leave it lodged there.
	pin.hold()
	pin.collision_layer = PhysicsLayers.HELD_PIN


func test_raised_rod_times_el_without_inventing_a_guide_jam_and_clears_at_stop() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	var shark := center.lane.view.shark
	lane.clock_running = false
	var pin := deck.pins[0]
	await _press_rod(deck, pin)
	assert_gt(shark.rod_angle_deg(), 20.0)
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	assert_eq(lane.sensor_reading(SWITCH, 2), "open")
	assert_eq(lane.reported_switch(SWITCH), "")
	assert_eq(pulses, 0)
	lane.advance_clock(4.999)
	assert_eq(lane.displayed_code(), "")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EL")
	assert_false(center.lane.view.elevator.is_turning())
	await wait_process_frames(2) # LanePairView refreshes the strip on render frames.
	assert_false(CenterBuilding.find(get_tree()).pin_lights[0].is_visible_in_tree())
	assert_true(deck.shark_pins().is_empty())
	var targets := preload("res://scripts/highlighting/fault_locator.gd").targets(lane, 1)
	assert_true(targets.any(func(item: Dictionary) -> bool: return item.node == pin))
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	lane.advance_clock(5.0)
	assert_eq(lane.displayed_code(), "EL", "SET cannot lift the obstruction")
	pin.hold()
	await wait_physics_frames(100)
	assert_almost_eq(shark.rod_angle_deg(), 0.0, 0.5)
	assert_eq(lane.sensor_reading(SWITCH), "open")
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	lane.advance_clock(5.0)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	_at_shovel_tip(pin)
	await wait_physics_frames(120)
	assert_eq(shark.flips, 1)
	assert_almost_eq(shark.fin_angle_deg(), 24.0, 0.5)


func test_raised_rod_has_travel_stops_and_springs_back_after_an_extreme_strike() -> void:
	var rod := center.lane.deck.count_rod
	for direction: float in [-1.0, 1.0]:
		rod.angular_velocity = Vector3.RIGHT * direction * 350.0
		var max_lift := 0.0
		var min_lift := 0.0
		for tick: int in 110:
			await get_tree().physics_frame
			var lift := rad_to_deg(SharkDrive.Actuator.REST - atan2(rod.basis.y.z, rod.basis.y.y))
			max_lift = maxf(max_lift, lift)
			min_lift = minf(min_lift, lift)
		assert_lte(max_lift, 66.0)
		assert_gte(min_lift, -6.0)
		assert_almost_eq(center.lane.view.shark.rod_angle_deg(), 0.0, 0.5)
	assert_eq(center.lane.controller.sensor_reading(SWITCH), "open")
	assert_eq(pulses, 0)


func test_raised_rod_waits_for_release_before_the_next_pin_can_flip_the_fin() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	var shark := center.lane.view.shark
	lane.clock_running = false
	var pin := deck.pins[0]
	await _press_rod(deck, pin)
	# The raised arm hangs clear of the feed. A pin rolls under it without a
	# stroke, and only a stroke counts or turns the fin (EVENTS.md, PHYSICS.md EL).
	var early := deck.pins[1]
	_at_shovel_tip(early)
	assert_true(await wait_until(func() -> bool: return early.state == Pin.State.DISTRIBUTOR, 1.0))
	assert_eq(pulses, 0)
	assert_eq(shark.flips, 0)
	assert_almost_eq(shark.fin_angle_deg(), 0.0, 0.5)
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	lane.advance_clock(4.9)
	pin.hold()
	assert_true(await wait_until(func() -> bool: return lane.sensor_reading(SWITCH) == "open", 0.5))
	lane.advance_clock(0.2)
	assert_eq(lane.displayed_code(), "")
	var follower := deck.pins[2]
	_at_shovel_tip(follower)
	assert_true(await wait_until(func() -> bool: return follower.state == Pin.State.DISTRIBUTOR,
		2.0, "the next pin reaches a bow"))
	assert_eq(pulses, 1)
	assert_eq(shark.flips, 1)
	assert_eq(follower.state, Pin.State.DISTRIBUTOR)
	assert_eq(lane.sensor_reading(SWITCH), "open")


func test_raised_rod_on_lane_four_runs_the_real_clock_and_releases_on_scene_rebuild() -> void:
	var lane := center.lane.controller
	var deck := lane.machine_view(4).deck
	await _press_rod(deck, deck.pins[0])
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(4) == "EL", 5.5))
	assert_eq(lane.machine_state(4), &"stopped_fault")
	for number: int in [1, 2, 3]:
		assert_eq(lane.displayed_code(number), "")
		assert_eq(lane.sensor_reading(SWITCH, number), "open")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(6)
	assert_eq(lane.displayed_code(4), "EL")
	assert_eq(lane.sensor_reading(SWITCH, 4), "open", "the transient hand contact is gone")
	assert_true(deck.shark_pins().is_empty())
	assert_true(lane.request_restart(4))
	assert_eq(lane.verification_status(4), &"passed")


func test_raised_rod_shows_a_mechanical_hold_but_not_an_electrical_short() -> void:
	var lane := center.lane.controller
	var shark := center.lane.view.shark
	lane.clock_running = false
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	await wait_physics_frames(90)
	var deck := center.lane.deck
	assert_gt(deck.count_rod.lift(), SharkDrive.Actuator.CLOSE_AT)
	var pair := deck.shark_pins()
	assert_eq(pair.size(), 2)
	if pair.size() == 2:
		assert_true(deck.count_rod.get_colliding_bodies().has(pair[1]), "the rear pin lifts the count rod")
	assert_eq(shark.flips, 0)
	for variant: String in ["pin_count_switch_stuck_closed", "pin_count_wiring_shorted", "cpu_pcb_defective"]:
		await _fresh_lane()
		lane = center.lane.controller
		lane.clock_running = false
		assert_true(lane.inject_variant("EL", variant))
		await wait_physics_frames(90)
		shark = center.lane.view.shark
		if variant == "pin_count_switch_stuck_closed":
			assert_gt(shark.rod_angle_deg(), 20.0)
			lane.advance_clock(5.0)
			assert_eq(lane.displayed_code(), "EL")
			assert_true(lane.interact(SWITCH, &"inspect").allowed)
			assert_true(lane.interact(SWITCH, &"adjust").validated)
			await wait_physics_frames(100)
			assert_almost_eq(shark.rod_angle_deg(), 0.0, 0.5)
			assert_eq(lane.sensor_reading(SWITCH), "open")
		else:
			assert_almost_eq(shark.rod_angle_deg(), 0.0, 0.5)
		assert_eq(shark.flips, 0)


func _assert_unloaded_guide(deck: PinDeck) -> void:
	var lane := center.lane.controller
	assert_true(deck.shark_pins().is_empty())
	assert_false(center.lane.view.shark.linkage_held())
	assert_eq(lane.sensor_reading(SWITCH), "open")
	lane.advance_clock(5.1)
	assert_eq(lane.machine(1).monitors.elapsed_ms("EL"), 0)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	assert_true(center.lane.view.elevator.is_turning())
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)


func test_a_loose_pin_dropped_on_the_fin_without_a_follower_does_not_jam() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 182), "")
	lane.clock_running = false
	var pin := deck.pins[0]
	var guide := ComponentRegistry.world_aabb(GUIDE)
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var at := Vector3(deck.spots[1].origin.x, guide.end.y + 0.206, guide.get_center().z - 0.035)
	pin.release_at(Transform3D(axis, at - axis.y * Pin.HEIGHT_M * 0.5))
	var reached_fin := false
	for _tick: int in 240:
		await get_tree().physics_frame
		if not reached_fin:
			reached_fin = not pin.contacts_at(pin.global_transform, PhysicsLayers.SHARK_FIN, 0.003).is_empty()
	assert_true(reached_fin, "the loose pin made contact with the blade")
	# The upper feed takes a loose pin over on contact (MAINTENANCE.md, "Free a
	# shark jam"). It is a live pin on its way, not a jammed one.
	assert_true(pin.state in [Pin.State.PATH, Pin.State.DISTRIBUTOR], "it is on its way to a slot")
	assert_false(pin.freeze)
	assert_false(pin.has_meta(StuckObject.META_GRAB_INTERACTION))
	assert_eq(pulses, 0)
	_assert_unloaded_guide(deck)


func test_a_pin_resting_on_top_of_the_fin_cannot_hold_the_linkage() -> void:
	var deck := center.lane.deck
	center.lane.controller.clock_running = false
	var pin := deck.pins[0]
	var guide := ComponentRegistry.world_aabb(GUIDE)
	var hinge := deck._part(GUIDE).global_position
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var belly := Vector3(hinge.x, guide.end.y + PinDeck.PIN_RADIUS_M, hinge.z)
	pin.release_at(Transform3D(axis, belly - axis.y * Pin.PROFILE[5].x))
	# Hold the belly on the high end of the blade past the wedge debounce.
	pin.freeze = true
	await wait_physics_frames(90)
	assert_true(pin.is_free())
	assert_false(pin.contacts_at(pin.global_transform, PhysicsLayers.SHARK_FIN, 0.003).is_empty())
	assert_true(pin.contacts_at(pin.global_transform, PhysicsLayers.SHARK_ROD, 0.003).is_empty())
	_assert_unloaded_guide(deck)
	var arrival := deck.pins[1]
	_at_shovel_tip(arrival)
	await wait_physics_frames(180)
	assert_eq(arrival.state, Pin.State.DISTRIBUTOR, "the passage below the pin remains clear")
	assert_eq(pulses, 1)
	_assert_unloaded_guide(deck)


func _assert_inlet_queue(leader: Pin, follower: Pin) -> void:
	var gate := center.lane.deck._path_points[center.lane.deck._shark_index]
	var front := _center_of(leader)
	var rear := _center_of(follower)
	var crown := leader.to_global(Vector3.UP * Pin.PROFILE[14].x)
	assert_lt(crown.z, gate.z - PinDeck.FEED_STEP_M, "the head protrudes upstream from the blade")
	assert_lt(absf(crown.x - gate.x), PinDeck.INLET_HALF_M, "the head crosses the feed")
	assert_between(crown.y, PinDeck.BELT_TOP, gate.y + PinDeck.PIN_RADIUS_M)
	assert_lt(rear.z, front.z - PinDeck.PIN_RADIUS_M, "the next pin is behind the leader")
	assert_lt(absf(front.y - rear.y), front.z - rear.z, "the pins press together along the feed")
	assert_lt(front.y, gate.y + PinDeck.PIN_RADIUS_M, "the leader obstructs the belt")
	assert_lt(absf(front.x - gate.x), Pin.HEIGHT_M * 0.5)
	assert_gt(absf(leader.global_basis.y.x), 0.5, "the trapped pin lies askew in the entrance")
	# Jolt reports contact points on the moving body and on the opposing
	# surface. Allow a little penetration at rest on each convex section.
	var state := PhysicsServer3D.body_get_direct_state(follower.get_rid())
	var depth := 0.0
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == leader:
			var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
			depth = maxf(depth, -gap.dot(state.get_contact_local_normal(i)))
	assert_lt(depth, 0.006, "the two pin profiles cannot sink into each other")


func test_active_guide_jam_blocks_the_feed_and_reacts_to_an_impulse() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	lane.clock_running = false
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	var pair := deck.shark_pins()
	assert_eq(pair.size(), 2)
	if pair.size() != 2:
		return
	var leader := pair[0]
	var follower := pair[1]
	for pin: Pin in pair:
		pin.max_contacts_reported = 16
		pin.contact_monitor = true
		assert_false(pin.freeze)
	_assert_inlet_queue(leader, follower)
	await wait_physics_frames(90)
	_assert_inlet_queue(leader, follower)
	assert_true(follower.get_colliding_bodies().has(leader), "the rear pin bears on the leader")
	assert_true(leader.get_colliding_bodies().any(func(body: Node3D) -> bool: return ComponentRegistry.component_of(body) == GUIDE))
	lane.advance_clock(4.999)
	assert_eq(lane.displayed_code(), "")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EL")
	var origin := _center_of(follower)
	var axis := follower.global_basis.y
	var knock := Vector3(0.45, 0.7, -0.5)
	assert_lt(knock.length() / follower.mass, SharkDrive.BREAKAWAY_SPEED_M_S)
	follower.apply_impulse(knock, follower.global_basis.y * (Pin.HEIGHT_M - Pin.COG_HEIGHT_M))
	# The guide pulls a loaded pin back at once, so take the largest answer to the knock.
	var travel := 0.0
	var turn := 0.0
	for tick: int in 5:
		await get_tree().physics_frame
		travel = maxf(travel, _center_of(follower).distance_to(origin))
		turn = maxf(turn, axis.angle_to(follower.global_basis.y))
	assert_gt(travel, 0.005)
	assert_gt(turn, 0.02)
	await wait_physics_frames(180)
	assert_eq(deck.shark_pins(), pair)
	assert_lt(_center_of(follower).distance_to(origin), 0.10)
	assert_true(follower.get_colliding_bodies().has(leader))
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	assert_eq(center.lane.view.shark.pins_passed, 0)
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)


func test_a_hit_can_free_each_jammed_pin_while_stopped() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	lane.clock_running = false
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	await wait_physics_frames(90)
	lane.advance_clock(5.0)
	assert_eq(lane.displayed_code(), "EL")
	var pair := deck.shark_pins()
	assert_eq(pair.size(), 2)
	var incoming := deck.pins[0]
	var contacts: Array[Node] = []
	pair.reverse()
	for pin: Pin in pair:
		var old := _center_of(pin)
		if pin == pair[0]:
			# Strike the projecting end of the rear pin just above the blade.
			# Only the loose impactor gets an initial velocity.
			var at := old + Vector3(0.0, -0.016, 0.32)
			incoming.release_at(Transform3D(Basis.IDENTITY, at))
			assert_true(incoming.contacts_at(incoming.global_transform, PhysicsLayers.SHARK_FIN | PinDeck.FEED_MASK).is_empty())
			incoming.max_contacts_reported = 16
			incoming.contact_monitor = true
			incoming.body_entered.connect(func(body: Node) -> void: contacts.append(body))
			incoming.linear_velocity = Vector3(0.0, 0.14, -7.0)
		else:
			pin.apply_central_impulse(pin.mass * Vector3(-2.5, 3.0, 0.7))
		await wait_physics_frames(2)
		assert_true(deck.shark_pins().has(pin), "still crossing the throat")
		assert_eq(lane.sensor_reading(SWITCH), "closed")
		assert_true(await wait_until(pin.is_free, 0.5, "the entire pin clears the guide"))
		assert_true(pin.shark_return)
		assert_false(pin.has_meta(StuckObject.META_GRAB_INTERACTION))
		assert_gt(_center_of(pin).distance_to(old), 0.09)
		assert_false(deck.shark_pins().has(pin))
		if pin == pair[0]:
			assert_eq(lane.sensor_reading(SWITCH), "closed")
			assert_eq(lane.machine(1).removed_shark_slot, 2)
			assert_true(contacts.has(pin), "the loose pin struck the rear pin")
			# Take the impactor away so it cannot obstruct the second release.
			# The freed rear pin can fall back onto the leader. Take it out too.
			incoming.hold()
			pin.hold()
	# A departing pin can brush the sprung rod after clearing the guide.
	assert_true(await wait_until(func() -> bool:
		return lane.sensor_reading(SWITCH) == "open", 0.5, "the unloaded rod returns at STOP"))
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(deck.pins.size(), PinDeck.PIN_COUNT)
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	lane.advance_clock(5.0)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"passed")


func test_an_impact_clearing_the_last_pin_before_timeout_prevents_el() -> void:
	var lane := center.lane.controller
	var deck := center.lane.deck
	lane.clock_running = false
	lane.machine_input(1, &"motion_blocked", {
		"component_id": GUIDE, "blocker_id": &"", "shark_occupied": 1,
	})
	await wait_physics_frames(90)
	assert_eq(deck.shark_pins().size(), 1)
	var pin := deck.shark_pins()[0]
	lane.advance_clock(4.9)
	pin.apply_central_impulse(pin.mass * Vector3(2.5, 3.0, 0.7))
	assert_true(await wait_until(pin.is_free, 0.5, "body knocked free"))
	assert_eq(lane.sensor_reading(SWITCH), "open")
	lane.advance_clock(0.2)
	assert_eq(lane.displayed_code(), "")
	assert_true(deck.shark_pins().is_empty())
	assert_gt(pin.linear_velocity.length(), 0.5, "release preserves the pin's momentum")
	assert_eq(pulses, 0)


## Start at the lip with the incoming speed from a tipping pan.
## The turn wedges must receive it before the round belts can pull.
func _at_shovel_tip(pin: Pin) -> void:
	TestPhysicsWorld.roll_off(center.lane.deck, pin)


func _touches(pin: Pin, other: Pin, margin: float) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.transform = pin.global_transform
	query.collision_mask = PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN
	query.margin = margin
	query.exclude = [pin.get_rid()]
	# Query the actual rigid body. The disabled sweep envelope includes
	# the empty space between a pin's neck and its broad belly.
	for section: ConvexPolygonShape3D in Pin._contact_shapes:
		query.shape = section
		for hit: Dictionary in pin.get_world_3d().direct_space_state.intersect_shape(query):
			if hit.collider == other:
				return true
	return false


## How deep the solid sections of two pins overlap.
func _depth(pin: Pin, other: Pin) -> float:
	return Overlap.depths(pin, PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN, true).get(other, 0.0)


## The deepest overlap of any of these pins with the jam or with each other.
func _deepest(queue: Array[Pin], jam: Array[Pin]) -> float:
	var most := 0.0
	for i: int in queue.size():
		for other: Pin in jam + queue.slice(i + 1):
			most = maxf(most, _depth(queue[i], other))
	return most


func _poses(pins: Array[Pin]) -> Array[Transform3D]:
	var poses: Array[Transform3D] = []
	for pin: Pin in pins:
		poses.append(pin.global_transform)
	return poses


## The farthest that any point of each pin has moved between two poses, turning included.
func _shifts(before: Array[Transform3D], after: Array[Transform3D]) -> Array[float]:
	var shifts: Array[float] = []
	for i: int in before.size():
		var most := 0.0
		for section: ConvexPolygonShape3D in Pin._contact_shapes:
			for point: Vector3 in section.points:
				most = maxf(most, (before[i] * point).distance_to(after[i] * point))
		shifts.append(most)
	return shifts


## Whatever holds a trapped pin in place goes on holding it after the lane
## has seen the jam. A frozen body would be let go at that moment: a live
## jam takes over both pins as moving bodies.
func _clamp(pin: Pin, middle: Vector3) -> void:
	var hold := Generic6DOFJoint3D.new()
	add_child_autofree(hold)
	hold.global_position = middle
	for axis: String in ["x", "y", "z"]:
		hold.set("linear_limit_%s/enabled" % axis, true)
		hold.set("angular_limit_%s/enabled" % axis, true)
	hold.node_a = hold.get_path_to(pin)


func test_a_pin_pinned_across_the_shark_inlet_stops_an_actual_arrival() -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	var deck := center.lane.deck
	var loose := deck.pins[0]
	var arrival := deck.pins[1]
	# Fixture for a pin mechanically trapped across the approach, just
	# short of the fin. A passing brush alone must not latch a jam.
	# The pose was found by trial. It lies clear of the steel, and steep
	# enough that the arrival cannot roll along it.
	var axis := Basis(Vector3.UP, 0.90) * Basis(Vector3.BACK, PI / 2.0)
	var gate := deck._path_points[deck._shark_index]
	var middle := gate + Vector3(-0.040, 0.010, -0.064)
	var trap := Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5)
	loose.release_at(trap)
	_clamp(loose, middle)
	await wait_physics_frames(45)
	_assert_unloaded_guide(deck)
	_at_shovel_tip(arrival)
	var start := _center_of(arrival)
	assert_true(await wait_until(func() -> bool: return _touches(loose, arrival, 0.02), 1.0, "pin reaches the obstruction"))
	assert_gt(_center_of(arrival).z, start.z + 0.05)
	assert_true(deck.shark_pins().is_empty(), "the first brush cannot hold the linkage")
	assert_false(_touches(loose, arrival, 0.0))
	assert_eq(lane.displayed_code(), "")
	assert_false(center.lane.view.shark.linkage_held())
	var blocked_at := _center_of(arrival)
	await wait_physics_frames(40)
	assert_eq(deck.shark_pins(), [loose, arrival], "both jammed bodies come from the actual contact")
	assert_lt(_center_of(arrival).distance_to(blocked_at), 0.04, "the incoming pin stops where it hit")
	assert_lt(_center_of(loose).distance_to(trap * (Vector3.UP * Pin.HEIGHT_M * 0.5)), 0.02)
	assert_true(_touches(loose, arrival, 0.01))
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	assert_true(center.lane.view.shark.linkage_held())
	lane.advance_clock(4.999)
	assert_eq(lane.displayed_code(), "")
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "EL")
	assert_false(center.lane.view.elevator.is_turning())
	assert_true(center.lane.views[1].elevator.is_turning())
	assert_eq(pulses, 1, "one strike on the approach, no repeated counts while blocked")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(3)
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(deck.shark_pins().size(), 2, "replay restores the obstructed entrance")


func test_a_lower_shovel_cannot_lift_a_pin_through_another_pin() -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	var deck := center.lane.deck
	var drive := center.lane.view.elevator
	var pin := deck.pins[0]
	var blocker := deck.pins[1]
	var tray := 0
	for index: int in range(1, drive._shovels.size() + 1):
		if drive.shovel_s(index) > 0.35 and drive.shovel_s(index) < 0.65:
			tray = index
			break
	assert_gt(tray, 0)
	if tray == 0:
		return
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var center_at := drive.pin_center(drive.shovel_s(tray))
	var base := center_at - axis.y * Pin.HEIGHT_M * 0.5
	blocker.release_at(Transform3D(axis, base + Vector3.UP * 0.18))
	blocker.freeze = true
	pin.release_at(Transform3D(axis, base), Pin.State.PATH)
	pin.ride_shovel()
	deck._queue_pin(pin)
	deck._on_path[pin].tray = tray
	deck._on_path[pin].lift_s = drive.shovel_s(tray)
	await wait_physics_frames(2)
	lane.clock_running = true
	await wait_physics_frames(204)
	assert_false(drive.is_turning())
	assert_false(_touches(pin, blocker, 0.0))
	assert_true(_touches(pin, blocker, 0.02))
	blocker.release_at(deck.spots[2])
	await wait_physics_frames(20)
	assert_true(drive.is_turning())
	assert_false(pin.freeze)
	var supporting := StringName("elevator.shovel.%02d" % tray)
	# The moving flights carry pins on their own contact layer (ElevatorFlight).
	assert_true(pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT, 0.003).any(
		func(hit: Dictionary) -> bool: return ComponentRegistry.component_of(hit.collider) == supporting),
		"the same shovel is within 3 mm of the load after restart")


## Pins stop at a guide jam one after the other until the queue reaches the shovel. They press on
## each other, and none goes through another. EL stops the lane by itself and the queue comes to
## rest. With the jam pulled out all three run off. The arm that the first two hold up has to drop
## before it can close the switch again, so the count follows the strokes of the arm and not the
## number of pins (docs/EVENTS.md, docs/RIGID_MACHINE.md).
func test_a_blocked_guide_backs_up_the_feed_to_the_shovel_without_overlap() -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	var deck := center.lane.deck
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	var jam := deck.shark_pins()
	var first := deck.pins[0]
	var next := deck.pins[1]
	_at_shovel_tip(first)
	# The next pan arrives 1.2 s later and rolls off slightly higher on its cam. That leaves room
	# for the crown of the stopped pin to swing past the follower.
	await wait_physics_frames(144)
	_at_shovel_tip(next)
	next.place(next.global_transform.translated(Vector3.UP * 0.010))
	await wait_physics_frames(60)
	assert_true(jam.any(func(pin: Pin) -> bool: return _touches(first, pin, 0.003)), "leader reaches the actual jam")
	assert_true(_touches(next, first, 0.02), "follower queues at the leader")
	assert_true((jam + [first]).any(func(pin: Pin) -> bool: return _touches(next, pin, 0.003)), "follower rests on the pins before it")
	# Solid pins at rest may overlap by the solver's slop. The belts go on pressing the queue on the
	# jam. Under load a pin can sink in deeper until the solver has pushed it back. The deepest at
	# any step until EL was 2.8 mm.
	var slop := Overlap.allowed()
	var sunk := 0.004
	var third := deck.pins[2]
	var queue: Array[Pin] = [first, next, third]
	var deepest := _deepest(queue, jam)
	var drive := center.lane.view.elevator
	# EL takes two pitches of chain travel, so this pan is 80 mm below the tipping height when the
	# lane stops. It meets the queue shortly before that. Height found by trial.
	var tray := 1
	var start := deck._tip_at - 2.0 * drive._pitch - 0.080
	drive.advance = fposmod(start - drive._shovels[tray - 1].rest_s, drive._length)
	drive._pose_chain()
	await wait_physics_frames(3)
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var at := drive.pin_center(drive.shovel_s(tray))
	third.release_at(Transform3D(axis, at - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.PATH)
	third.ride_shovel()
	deck._queue_pin(third)
	deck._on_path[third].tray = tray
	deck._on_path[third].lift_s = drive.shovel_s(tray)
	lane.clock_running = true
	for step: int in 600:
		await get_tree().physics_frame
		deepest = maxf(deepest, _deepest(queue, jam))
		if _touches(next, third, 0.02):
			break
	assert_true(_touches(next, third, 0.02), "the next shovel meets the backed-up belt")
	assert_lte(_depth(third, next), slop, "the pins meet, they do not overlap")
	for step: int in 60:
		await get_tree().physics_frame
		deepest = maxf(deepest, _deepest(queue, jam))
		if lane.displayed_code() == "EL":
			break
	assert_lt(deepest, sunk, "neither the belts nor the shovel can drive a pin through another")
	# The clock runs on. EL has to hold the machine by itself.
	assert_eq(lane.displayed_code(), "EL")
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(int(deck._on_path[third].tray), tray, "the queue reaches back to a pin still on its shovel")
	var chain := drive.advance
	var at_stop := queue.map(_center_of)
	await wait_physics_frames(35)
	# The belts and the shovel let go. Pressed contacts can open by the slop, so live pins settle.
	for i: int in queue.size():
		assert_lte(_center_of(queue[i]).distance_to(at_stop[i]), slop, "the live pins settle on the stopped shovel")
	var settled := _poses(queue)
	await wait_physics_frames(60)
	for shift: float in _shifts(settled, _poses(queue)):
		assert_lte(shift, slop, "and then lie still")
	assert_eq(drive.advance, chain, "the lift stands")
	assert_eq(deck.belts.speed(deck._path_points[deck._shark_index], false, drive.belt_speed), 0.0, "and so do the feed belts")
	assert_true(_touches(next, third, 0.003))
	assert_lte(_deepest(queue, []), slop, "at rest the queued pins only touch each other")
	# The follower stays wedged deeper in the rear pin of the staged jam, which hangs on a joint.
	assert_lt(_deepest(queue, jam), sunk, "the queue cannot sink into the jam")
	assert_eq(pulses, 0)
	assert_eq(lane.displayed_code(), "EL")
	center.controls.set_stop_run(false)
	assert_true(lane.interact(GUIDE, &"inspect").allowed)
	# Pull both jammed pins out, as a player has to. Clearing only the record leaves them lying in
	# the way of the queue.
	TestPhysicsWorld.empty_guide(self, center.lane.view, deck)
	await wait_physics_frames(10)
	assert_eq(pulses, 0)
	center.controls.set_stop_run(true)
	assert_ne(lane.machine_state(), &"running")
	assert_false(drive.is_turning())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(), &"running")
	# The following pan tips one EC pulse (OSM p. 1-10) after this one. The queue has to be gone by
	# then.
	var limit := ((deck._tip_at - drive.shovel_s(tray)) / drive._pitch + 1.0) * ElevatorDrive.PULSE_INTERVAL_S
	var gone := func() -> bool:
		return queue.all(func(pin: Pin) -> bool: return pin.state in [Pin.State.DISTRIBUTOR, Pin.State.HOLDER])
	# Take the changes of the switch from the angle of the arm. It closes the switch at one angle
	# and has to drop to a lower one before it can close it again.
	var arm := deck.count_rod
	var closed := true
	var strokes := 0
	var reading := lane.sensor_reading(SWITCH)
	var reported := 0
	var holding: Array[Node3D] = []
	assert_gt(arm.lift(), arm.CLOSE_AT, "the queue holds the arm up without the jam")
	for step: int in ceili(limit * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		if closed and arm.lift() <= arm.RELEASE_AT:
			closed = false
			if strokes == 0:
				assert_eq(pulses, 0, "an arm that stays up counts nobody")
		elif not closed and arm.lift() >= arm.CLOSE_AT:
			closed = true
			strokes += 1
		if lane.sensor_reading(SWITCH) != reading:
			reading = lane.sensor_reading(SWITCH)
			reported += int(reading == "closed")
		if closed and strokes == 0:
			for body: Node3D in arm.get_colliding_bodies():
				if not holding.has(body):
					holding.append(body)
		if not closed and gone.call():
			break
	assert_true(gone.call(), "all three queued pins exit before the following pan tips")
	assert_eq(holding, [first, next] as Array[Node3D], "the first two hold the arm up between them")
	assert_gt(strokes, 0, "the arm drops, and a later pin strikes it")
	assert_eq(pulses, strokes, "one count each time the arm drops and closes the switch again")
	# A pin that stops the falling arm closes the controller's switch without a stroke.
	assert_gte(reported, pulses, "no count without a closing that the controller sees")


## The flap of an open slot stands up between the cords, and the weight of the pin in the slot
## turns it down (OSM 1-15). Pulling the pin by hand lets it up again, even on a stopped belt.
func test_a_pin_in_its_slot_holds_down_the_ejector_of_that_slot_only() -> void:
	var deck := center.lane.deck
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(60)
	for spot: int in [8, 9]:
		var pin := deck.pins[spot]
		var bow := deck.transfers._stations._bows[spot - 1]
		var opposite := deck.transfers._stations._bows[16 - spot]
		assert_gt(absf(bow.feeler.rotation_degrees.x), 10.0, "slot %d is open" % spot)
		deck._park_in_distributor(pin, spot)
		await wait_physics_frames(55)
		assert_true(bow.supported(pin))
		assert_false(bow.feeler.freeze)
		assert_almost_eq(bow.feeler.rotation_degrees.x, 0.0, 0.5, "the pin holds the flap level")
		assert_gt(absf(opposite.feeler.rotation_degrees.x), 10.0, "the slot across the lane stays open")
		var before := bow.feeler.rotation.x
		deck.take_carried_pin(pin)
		pin.global_position += Vector3.UP * 2.0
		assert_eq(bow.feeler.rotation.x, before, "removing the load cannot set the shaft angle")
		await wait_physics_frames(60)
		assert_gt(absf(bow.feeler.rotation_degrees.x), 10.0, "the empty slot %d opens again" % spot)


## Observe the pin midpoint past the fin. Its base swings as it turns on the belt.
func test_each_pin_pushes_the_count_rod_once_and_leaves_the_fin_on_alternating_sides() -> void:
	var deck := center.lane.deck
	var shark := center.lane.view.shark
	var rod_z := ComponentRegistry.node_of(SWITCH).global_position.z
	assert_almost_eq(shark.rod_angle_deg(), 0.0, 0.5)
	assert_almost_eq(shark.fin_angle_deg(), 0.0, 0.5)
	for i: int in 4:
		var pin := deck.pins[i]
		var side := 1.0 if i % 2 == 0 else -1.0
		var expected_angle := 24.0 if side > 0.0 else 0.0
		var pushes := 0
		var pushed := false
		var midpoint := Vector3.ZERO
		# Exercise both exits with each incoming head direction. A
		# repeated one-sided feed can displace the same cord and jam.
		var heading := PI * 0.5 if i < 2 else -PI * 0.5
		TestPhysicsWorld.roll_off(deck, pin, Basis(Vector3.BACK, heading))
		for frame: int in 180:
			await wait_physics_frames(1)
			midpoint = pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
			var angle := shark.rod_angle_deg()
			if not pushed and angle > 2.0:
				pushes += 1
				pushed = true
				assert_almost_eq(midpoint.z, rod_z, 0.15, "the pin reaches the rod at the inlet")
			elif angle < 0.5:
				pushed = false
			if midpoint.z >= -19.55:
				break
		assert_almost_eq(midpoint.z, -19.55, 0.035, "pin %d passes the guide" % (i + 1))
		assert_gt(side * (midpoint.x - deck.spots[1].origin.x), 0.025, "pin %d exits on its selected side" % (i + 1))
		assert_eq(pushes, 1, "one visible push per pin")
		assert_almost_eq(shark.fin_angle_deg(), expected_angle, 0.5, "the fin directs the passing pin")
		await wait_physics_frames(120)
		assert_almost_eq(shark.rod_angle_deg(), 0.0, 0.5, "the rod springs back")
		assert_almost_eq(shark.fin_angle_deg(), expected_angle, 0.5, "the fin holds until the next pin")
		assert_eq(pulses, i + 1)
		assert_eq(shark.pins_passed, i + 1)
		assert_eq(shark.flips, i + 1)


func test_loose_pin_drives_the_rod_without_a_conveyor_waypoint() -> void:
	var deck := center.lane.deck
	var shark := center.lane.view.shark
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, PI / 2.0)
	var start := deck._path_points[0] + Vector3.UP * 0.04
	pin.release_at(Transform3D(axis, start - axis.y * Pin.HEIGHT_M * 0.5))
	pin.linear_velocity = Vector3.BACK * 1.4
	assert_true(await wait_until(func() -> bool: return shark.rod_angle_deg() > 2.0, 0.5))
	var at_switch := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	var turned := 0.0
	for tick: int in 30:
		await get_tree().physics_frame
		# The pin lands on the turned blade and its impact deflects it
		# (RIGID_MACHINE.md, modeling limits). Read the stroke before that.
		if not pin.get_colliding_bodies().has(shark._blade):
			turned = shark.fin_angle_deg()
	# A real cord can take the load during the next quarter second.
	# Recording that contact must still leave the body free to roll.
	assert_false(pin.freeze)
	assert_gt(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).z, at_switch.z)
	assert_eq(pulses, 1)
	assert_almost_eq(turned, 24.0, 0.5)
	assert_gt(shark.fin_angle_deg(), 23.5, "the landing pin cannot turn the blade back")


func test_missing_the_rod_does_not_count_a_pin_or_flip_the_fin() -> void:
	var shark := center.lane.view.shark
	# Move the actual switch outside the stream, leaving every path waypoint
	# intact. Reaching the distributor by itself must never create a strike.
	# The arm hangs on a real hinge. Unclamp it, or the hinge pulls it back.
	var hinge := shark._rod.get_parent().get_node("RodHinge") as HingeJoint3D
	var clamped := hinge.node_a
	hinge.node_a = NodePath()
	shark._rod.position.x += 0.4
	hinge.position.x += 0.4
	hinge.node_a = clamped
	await wait_physics_frames(3)
	var pin := center.lane.deck.pins[0]
	_at_shovel_tip(pin)
	await wait_until(func() -> bool: return pin.state == Pin.State.DISTRIBUTOR, 2.0)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pulses, 0)
	assert_eq(shark.flips, 0)
	assert_almost_eq(shark.fin_angle_deg(), 0.0, 0.5)


func test_save_restores_the_latched_side_of_each_lane_without_extra_hits() -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	for number: int in [1, 2, 3, 4]:
		for hit: int in number:
			lane.machine_input(number, &"pin_count_pulsed")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(5)
	for number: int in [1, 2, 3, 4]:
		var shark := lane.machine_view(number).shark
		assert_eq(shark.pins_passed, number)
		assert_almost_eq(shark.fin_angle_deg(), 24.0 if number % 2 else 0.0, 0.5)
	assert_eq(pulses, 0)
	_at_shovel_tip(center.lane.deck.pins[0])
	await wait_physics_frames(90)
	assert_eq(pulses, 1)
	assert_almost_eq(center.lane.view.shark.fin_angle_deg(), 0.0, 0.5)


## Each swept pin pulses the switch once and the linkage follows the fin frame by frame.
func test_each_pin_pulses_and_the_linkage_follows_the_fin() -> void:
	var lane: LaneController = center.lane.controller
	var shark: SharkDrive = center.lane.view.shark
	var stroke: float = float((ComponentRegistry.pivot_of(LINKAGE).get("keyed_from", {}) as Dictionary).get("stroke_m", 0.012))
	# Use the a clean delivery for counting. With free
	# shovels the 70% shot can wedge two pins against the rod. That
	# case and recovery are covered by test_natural_shark_pinch.
	assert_true(center.lane.bowler.throw_ball(0.65))
	var most_travel: float = 0.0
	var worst_mismatch: float = 0.0
	var start: int = Time.get_ticks_msec()
	# Sampled every frame until the pinsetter cycle is over (the swept pins all went round).
	while Time.get_ticks_msec() - start < 40000 and not (Time.get_ticks_msec() - start > 3000 and shark.pins_passed > 0 and center.lane.cycle.is_ready() and center.lane.ball_return.on_rack and center.lane.deck.pins_on_path() == 0):
		await wait_physics_frames(1)
		var expected: float = stroke * clampf(shark.fin_angle_deg() / 24.0, 0.0, 1.0)
		worst_mismatch = maxf(worst_mismatch, absf(shark.linkage_travel_m() - expected))
		most_travel = maxf(most_travel, shark.linkage_travel_m())
	assert_gte(shark.pins_passed, 5, "the swept pins passed the shark (%d)" % shark.pins_passed)
	assert_false(shark.pinched(), "the count test needs an open guide")
	assert_eq(pulses, shark.pins_passed, "one pin count pulse per pin")
	assert_eq(shark.flips, shark.pins_passed, "one fin flip per pin")
	assert_almost_eq(most_travel, stroke, 0.0015, "the linkage made its stroke with the fin")
	assert_lt(worst_mismatch, 0.0005, "the linkage follows the fin's angle every frame")
	assert_false(shark.linkage_held())
	await wait_seconds(6.0)
	assert_eq(lane.displayed_code(), "", "pulses never hold the switch: no EL")
	assert_eq(lane.reported_switch(SWITCH), "", "the scene never reports the pin count switch")


## Item 1, jammed pins at the pin guides: shown, linkage held, EL after 5 s; cleared by hand.
func test_el_pin_jam_at_shark_guides_cleared_by_hand() -> void:
	await _jam_cleared_by_hand("pin_jam_at_shark_guides", GUIDE)


## The staged jam starts from a fixed pose. For both positions of the guide it lies between the side
## plates without crossing the steel, and stays there with the count rod pressed.
func test_a_staged_guide_jam_lies_clear_of_the_steel_on_either_side(right: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	var deck := center.lane.deck
	var shark := center.lane.view.shark
	shark._right = right
	shark._target = deg_to_rad(shark._flip_deg) if right else 0.0
	await wait_physics_frames(60)
	assert_almost_eq(shark.fin_angle_deg(), 24.0 if right else 0.0, 1.0)
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	await wait_physics_frames(1)
	var pair := deck.shark_pins()
	assert_eq(pair.size(), 2)
	var from: Dictionary[Pin, Vector3] = {}
	for pin: Pin in pair:
		from[pin] = pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		var deepest := 0.0
		for depth: float in Overlap.depths(pin, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT | PhysicsLayers.SHARK_FIN, true).values():
			deepest = maxf(deepest, depth)
		assert_lt(deepest, Overlap.allowed(), "%s starts inside a solid part" % pin.name)
	var released := 0
	for tick: int in 600:
		await wait_physics_frames(1)
		released += int(not deck.count_rod.pressed)
	assert_lt(released, 5)
	for pin: Pin in pair:
		assert_lt(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).distance_to(from[pin]), 0.012)


func test_set_after_rear_stop_and_both_pins_removed_by_hand() -> void:
	await _jam_cleared_by_hand("pin_jam_at_shark_guides", GUIDE, true)


## Item 1, the pins holding the solenoid linkage (Kyle, field_experience): same, owned by the link.
func test_el_pins_holding_the_solenoid_linkage_cleared_by_hand() -> void:
	await _jam_cleared_by_hand("pins_hold_solenoid_linkage", LINKAGE)


## Strike the other loose pin in mid-air above an empty stretch of lane.
## Their own convex bodies should transfer momentum before either hits a floor.
func test_two_released_shark_pins_collide_independently() -> void:
	var deck := center.lane.deck
	var pair := deck.reserve_shark_pins()
	assert_eq(pair.size(), 2)
	if pair.size() != 2:
		return
	# A body keeps the contacts of its last place for one step, here those with its bow.
	for i: int in pair.size():
		pair[i].release_at(Transform3D(Basis.IDENTITY, Vector3(0.0, 2.0, -10.0 - i * 0.36)), Pin.State.SHARK)
	await wait_physics_frames(2)
	for i: int in pair.size():
		pair[i].hold()
		pair[i].release_at(Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, -10.0 - i * 0.36)))
	deck.release_shark_pins()
	var contacts: Array[Node] = []
	pair[1].body_entered.connect(func(body: Node) -> void: contacts.append(body))
	pair[0].linear_velocity = Vector3.FORWARD * HandGrab.TOSS_FORWARD_M_S
	await wait_physics_frames(5)
	assert_almost_eq(pair[1].linear_velocity.z, 0.0, 0.001)
	await wait_physics_frames(17)
	assert_true(contacts.has(pair[0]))
	assert_lt(pair[1].linear_velocity.z, -0.1)
	assert_gt(pair[0].linear_velocity.z, -HandGrab.TOSS_FORWARD_M_S)
	assert_true(pair[0].is_free() and pair[1].is_free())
	assert_eq(deck.pins.size(), 22)


## Items 2-4: the switch reads closed with nothing at the guides; the linkage is not held.
func test_other_el_causes_show_nothing_at_the_guides() -> void:
	for variant: String in ["pin_count_switch_stuck_closed", "pin_count_wiring_shorted", "cpu_pcb_defective"]:
		await _fresh_lane()
		var lane: LaneController = center.lane.controller
		var view: PinsetterView = center.lane.view
		await _force_on_ball("EL", variant)
		assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EL", 12.0, "EL"), "%s: EL" % variant)
		assert_null(view.stuck_object(GUIDE), "%s: no pins at the guides" % variant)
		assert_null(view.stuck_object(LINKAGE), "%s: no pins at the link" % variant)
		assert_false(view.shark.linkage_held(), "%s: the linkage is free" % variant)


func _jam_cleared_by_hand(variant: String, owner_id: StringName, rear_stop: bool = false) -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	await _force_on_ball("EL", variant)
	assert_eq(lane.sensor_reading(SWITCH), "closed", "the jam holds the pin count switch closed")
	assert_true(view.shark.linkage_held(), "the linkage is held while the switch reads closed")
	assert_almost_eq(view.shark.linkage_travel_m(), 0.0, 0.0001, "held: no travel")
	var stuck: Node3D = view.stuck_object(owner_id)
	assert_not_null(stuck, "the jammed pins are shown")
	var guide: AABB = ComponentRegistry.world_aabb(GUIDE)
	var at: Vector3 = _center_of(stuck)
	assert_lt(at.distance_to(at.clamp(guide.position, guide.end)), Pin.HEIGHT_M, "within one pin length of the guide")
	var jam := view.deck.shark_pins()
	assert_eq(jam.size(), 2)
	if jam.size() != 2:
		return
	assert_ne(jam[0], jam[1])
	_assert_inlet_queue(jam[0], jam[1])
	for pin: Pin in jam:
		assert_true(view.deck.pins.has(pin))
		assert_false(pin.freeze)
		assert_true(pin.continuous_cd)
		assert_almost_eq(pin.mass, Pin.MASS_KG, 0.0001)
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EL", 7.0, "EL"), "EL after the switch is held 5 s")
	assert_eq(lane.reported_switch(SWITCH), "")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _crouch_inside(INSIDE_SPOT, at)
	await _aim_at_stuck(stuck)
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_STUCK, "the jammed pins are under the dot (%s %s)" % [interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("component_id")])
	if HandGrab.kind_of(interaction.hovered_hit) != HandGrab.KIND_STUCK:
		return
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while the machine is not isolated")
	assert_eq(interaction.last_result.component_id, owner_id)
	assert_not_null(view.stuck_object(owner_id), "the pins stay")
	var stop_switch := OperatorControls.MECHANIC_STOP if rear_stop else OperatorControls.STOP_RUN
	assert_eq(center.controls.operate(stop_switch), "")
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(str(hud.crosshair_view().prompt), "Two pins jammed")
	var aimed := interaction.hovered_hit.get("collider") as Pin
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and not interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(_hand().held, aimed, "the pin under the dot comes out")
	assert_eq(_hand().held_kind, HandGrab.KIND_PIN)
	assert_eq(view.deck.shark_pins().size(), 1)
	assert_string_contains(str(hud.crosshair_view().prompt), "One pin still jammed")
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	assert_true(view.shark.linkage_held())
	if rear_stop:
		assert_eq(center.controls.operate(OperatorControls.RESET), "")
		assert_false(view.elevator.is_turning())
		assert_eq(center.controls.operate(stop_switch), "")
		assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
		assert_true(view.elevator.is_turning())
		assert_eq(lane.sensor_reading(SWITCH), "closed")
		lane.advance_clock(5.0)
		assert_eq(lane.displayed_code(), "EL")
		assert_false(view.elevator.is_turning())
		assert_eq(center.controls.operate(stop_switch), "")
	var remaining := view.stuck_object(owner_id) as Pin
	assert_not_null(remaining)
	if remaining == null or aimed == null:
		return
	var lodged := _center_of(remaining)
	_player().set_look(PI / 2.0, -0.7)
	await wait_physics_frames(30)
	assert_true(_hand().toss(), _hand().last_refusal)
	assert_false(aimed.freeze)
	assert_true(aimed.shark_return)
	# The hand's toss is an impulse. The node only copies the spin at the next
	# step, so read it from the body.
	assert_gt(PhysicsServer3D.body_get_direct_state(aimed.get_rid()).angular_velocity.length(), 0.1)
	assert_eq(aimed.collision_mask, Pin.SERVICE_MASK)
	var released := aimed.global_position
	await wait_physics_frames(30)
	assert_gt(aimed.global_position.distance_to(released), 0.04)
	assert_lt(_center_of(remaining).distance_to(lodged), 0.17)
	assert_false(remaining.freeze)
	assert_true(view.shark.owns_pin(owner_id, remaining))
	assert_eq(lane.sensor_reading(SWITCH), "closed")
	await _aim_at_stuck(remaining)
	assert_eq(interaction.hovered_hit.get("collider"), remaining)
	assert_string_contains(str(hud.crosshair_view().prompt), "Last pin")
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(_hand().held, remaining)
	assert_eq(_hand().held_kind, HandGrab.KIND_PIN)
	assert_eq(view.deck.shark_pins().size(), 0)
	assert_null(view.stuck_object(owner_id))
	assert_eq(lane.sensor_reading(SWITCH), "open", "the switch opens with the pins out")
	assert_false(view.shark.linkage_held(), "the linkage is free")
	_player().set_look(-PI / 2.0, -0.7)
	await wait_physics_frames(30)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down (%s)" % _hand().last_refusal)
	Input.action_release(&"crouch")
	if rear_stop:
		_player().global_position = RearLadder.for_gap(get_tree(), 1).foot_approach() + Vector3.UP * 0.02
		_player().velocity = Vector3.ZERO
	await wait_physics_frames(20)
	assert_eq(center.controls.operate(stop_switch), "")
	assert_ne(lane.machine_state(), &"running")
	assert_false(view.elevator.is_turning())
	assert_false(CenterBuilding.find(get_tree()).pin_lights[0].is_visible_in_tree())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS if rear_stop else OperatorControls.RESET), "")
	assert_true(view.elevator.is_turning())
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	await wait_seconds(6.0)
	assert_eq(lane.displayed_code(), "", "no EL again")


# --- Helpers ---------------------------------------------------------------------------------------

func _fresh_lane() -> void:
	ComponentRegistry.clear()
	if center != null:
		center.queue_free()
	await wait_physics_frames(2)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	TestPhysicsWorld.mount(self, center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


## The fault forced for the next ball (the core applies it when the ball is detected), then a ball.
func _force_on_ball(code: String, variant: String) -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_variant(code, variant), "%s %s forced: %s" % [code, variant, lane.sim.faults.last_error])
	assert_true(center.lane.bowler.throw_ball(0.7), "a ball thrown")
	assert_true(await wait_until(func() -> bool: return lane.sim.faults.active_codes().has(code), 20.0, "applied"), "%s %s applied on the ball" % [code, variant])


func _crouch_inside(spot: Vector2, target: Vector3) -> void:
	var player: PlayerController = _player()
	var from: Vector3 = Vector3(spot.x, 2.6, spot.y)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(floor_hit.is_empty(), "a floor inside the machine at %s" % spot)
	assert_lt((floor_hit["position"] as Vector3).y, ComponentRegistry.world_aabb(&"pinsetter.assembly").end.y, "inside the frame")
	player.global_position = (floor_hit["position"] as Vector3) + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _look_at(target)


func _aim_at_stuck(stuck: Node3D) -> void:
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	var interaction: InteractionSystem = _interaction()
	# The guide can obscure the middle of a jam. Look for an exposed part at arm's reach.
	for height: float in [0.0, 0.3, -0.3, 0.45, -0.45]:
		for step: int in 9:
			var along: float = (float(step) / 8.0 - 0.5) * 0.9
			var point: Vector3 = box.get_center() + box.size * Vector3(along, height, 0.0)
			var eye: Vector3 = _player().eye.global_position
			if HandGrab.kind_of(interaction.pick(eye, point - eye, InteractionSystem.HAND_REACH_M)) == HandGrab.KIND_STUCK:
				await _look_at(point)
				if HandGrab.kind_of(interaction.hovered_hit) == HandGrab.KIND_STUCK:
					return


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _center_of(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


## The scene has a viewport of its own (TestPhysicsWorld.mount). Events sent to
## Input only reach the root window, so press the key in the scene's viewport.
func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	center.get_viewport().push_input(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	center.get_viewport().push_input(up)
	await wait_process_frames(2)
