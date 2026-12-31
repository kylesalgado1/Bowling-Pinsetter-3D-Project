extends GutTest
## The same 22 rigid bodies cover the rack, a two-pin shark obstruction,
## hand removal and both physical paths back to the distributor.
const SCENE := "res://scenes/bowling_center/main.tscn"
const Overlap := preload("res://tests/game/pin_overlap.gd")
const BeltProfile := preload("res://scripts/bowling/belt_profile.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
var hall: BowlingCenter
var deck: PinDeck
var control: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load(SCENE) as PackedScene).instantiate() as BowlingCenter
	TestPhysicsWorld.mount(self, hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	deck = hall.lane.views[1].deck
	control = hall.lane.controller


func after_each() -> void:
	deck = null
	control = null
	hall = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _assert_full_rack() -> void:
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.loaded_mask(), 1023)
	assert_eq(deck.pins.size(), 22)
	assert_eq(deck.find_children("*", "Pin", true, false).size(), 22)


## A cleared pin is loose where it lies. The running distributor below takes it
## back on contact (MAINTENANCE.md, "Free a shark jam in the simulator").
func _release_onto_the_belts(pin: Pin) -> void:
	var pose := pin.global_transform
	deck.release_shark_pins()
	assert_true(pin.is_free())
	assert_true(pin.shark_return)
	assert_eq(pin.global_transform, pose, "released, not moved")
	await wait_physics_frames(2)
	assert_false(pin.shark_return, "back in circulation")


func test_guide_reservation_repeated_notifications_programmatic_clear_and_rack_restore() -> void:
	var pair := deck.reserve_shark_pins()
	assert_eq(pair.size(), 2)
	assert_ne(pair[0], pair[1])
	for pin: Pin in pair:
		assert_true(deck.pins.has(pin))
		assert_eq(pin.state, Pin.State.SHARK)
		assert_false(pin.freeze, "the guide marks a live body, it never pins it")
	assert_eq(deck.reserve_shark_pins(), pair)
	assert_true(hall.lane.views[0].deck.shark_pins().is_empty())
	_assert_full_rack()
	pair[0].hold()
	assert_true(pair[0].shark_return)
	assert_eq(deck.reserve_shark_pins(), [pair[1]], "one removed means one left")
	await _release_onto_the_belts(pair[1])
	assert_eq(pair[0].state, Pin.State.HELD)
	assert_eq(pair[1].state, Pin.State.DISTRIBUTOR)
	assert_true(deck.shark_pins().is_empty())
	_assert_full_rack()
	watch_signals(deck)
	deck.reset_all(PinDeck.FULL_RACK, true)
	assert_signal_emitted(deck, "shark_pins_reset")
	assert_false(pair[0].shark_return)
	var last := deck.reserve_shark_pins(1)
	assert_eq(last.size(), 1)
	assert_eq(last, deck.reserve_shark_pins())
	await _release_onto_the_belts(last[0])
	assert_eq(last[0].state, Pin.State.DISTRIBUTOR)
	_assert_full_rack()


## Out of its slot and free in the air for a moment. A frozen pin still lists the belts it touched.
func _lift_out(pin: Pin) -> void:
	pin.hold()
	pin.release_at(pin.global_transform.translated(Vector3.UP), Pin.State.HELD)
	await wait_physics_frames(2)


func _drop(pin: Pin, point: Vector3, axis: Basis = Basis.IDENTITY) -> void:
	pin.hold()
	pin.release_at(Transform3D(axis, point - axis.y * (Pin.HEIGHT_M * 0.5)))


## Between the flares and as far back as a pin lies on a shovel. The feed deflectors
## funnel the pins to this place (OSM 1-10).
func _in_the_opening(pin: Pin) -> bool:
	var center := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	return absf(center.x - deck._center_x) < PinDeck.PIN_RADIUS_M and center.z < deck._lift.pin_center(0.0).z


func _pause_respot() -> void:
	# Pause a respot so restarting tests only the two returned pins.
	hall.lane.cycles[1].run_cycle(PinsetterCycle.FULL_RACK, true, true)
	control.machine_input(2, &"stop_run_changed", {"run": false})


func _resume_respot() -> void:
	control.machine_input(2, &"stop_run_changed", {"run": true})
	assert_ne(control.machine_state(2), &"running")
	assert_true(hall.lane.views[1].driver.paused)
	assert_eq(hall.controls.operate(OperatorControls.PARTNER_RESET), "")
	assert_eq(control.machine_state(2), &"running")


func test_stopped_machine_regrab_and_real_transport_and_shark_belt_contacts() -> void:
	var pair := deck.reserve_shark_pins()
	var band := pair[0]
	var shark := pair[1]
	var x := deck.spots[1].origin.x
	_pause_respot()
	watch_signals(deck)
	_drop(band, Vector3(x, -0.15, -19.65), Basis(Vector3.BACK, PI / 2.0))
	# Release the upright pin 5 mm above the stopped round belt. A higher
	# drop can bounce it past the count rod before the drive starts.
	var height := PinDeck.BELT_TOP + Pin.HEIGHT_M * 0.5 + 0.005
	_drop(shark, Vector3(x - 0.035, height, -19.92))
	deck.release_shark_pins()
	await wait_physics_frames(95)
	for pin: Pin in pair:
		assert_true(pin.is_free())
		assert_true(pin.shark_return)
		assert_false(pin.get_colliding_bodies().is_empty())
	assert_eq(deck.pins_on_path(), 0)
	assert_signal_not_emitted(deck, "pin_passed_shark")
	var fork := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"shark.pin_guide", 2))
	var midpoint := shark.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
	assert_lt(midpoint.z, fork.position.z, "the test pin is upstream of the fork on restart")
	_drop(band, Vector3(x, -0.15, -19.65), Basis(Vector3.BACK, PI / 2.0))
	assert_true(band.shark_return, "regrabbing keeps physical contact required")
	_resume_respot()
	await wait_physics_frames(6)
	assert_eq(shark.state, Pin.State.PATH, "the running upper belt takes its pin at once")
	await wait_physics_frames(54)
	# The lower pin must travel along the band before a shovel can
	# take it. A full-width reposition on the first contact skips this.
	assert_lt(band.to_global(Vector3.UP * 0.1905).z, -19.68)
	# A pin near the middle runs straight into the opening. Whether it brushes a flare is chance.
	assert_true(await wait_until(func() -> bool: return _in_the_opening(band), 1.5, "reaches the opening between the flares"))
	# The pin waits there for a shovel. One passes about every 2.5 s (OSM 1-10).
	assert_true(await wait_until(func() -> bool: return band.state == Pin.State.PATH, ElevatorDrive.PULSE_INTERVAL_S, "a shovel lifts it"))
	assert_signal_emit_count(deck, "pin_passed_shark", 1, "upper belt bypassed the elevator")
	for pin: Pin in pair:
		assert_false(pin.shark_return)
		assert_false(pin.freeze)
		assert_true(pin.contact_monitor, "belts and shovels move it by contact alone")
	await wait_until(func() -> bool: return deck.pins_on_path() == 0, 20.0)
	assert_signal_emit_count(deck, "pin_passed_shark", 2)
	for pin: Pin in pair:
		assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	_assert_full_rack()


func test_after_the_switch_both_the_fork_and_side_belt_feed_without_a_count() -> void:
	var pair := deck.reserve_shark_pins()
	var x := deck.spots[1].origin.x
	_pause_respot()
	watch_signals(deck)
	var lying := Basis(Vector3.RIGHT, -PI / 2.0)
	_drop(pair[0], Vector3(x + Layout.LANES[2], 1.12, -19.20), lying)
	# Center the pin on the left round belt (BELT_X in pinsetter/shark.py).
	_drop(pair[1], Vector3(x - 0.035, PinDeck.BELT_TOP + 0.31, -19.71), lying)
	deck.release_shark_pins()
	# Wait for both contacts together. A fixed frame can catch a bounce.
	assert_true(await wait_until(func() -> bool:
		return pair[0].get_colliding_bodies().any(func(body: Node3D) -> bool:
			return ComponentRegistry.component_of(body) == ComponentRegistry.mounted_id(&"distributor.belt", 2)) \
			and pair[1].get_colliding_bodies().any(func(body: Node3D) -> bool:
				return body.name == MachinePairAssembly.SHARK_BELTS),
		2.0, "both pins on their belts"))
	assert_eq(deck.pins_on_path(), 0)
	_resume_respot()
	await wait_physics_frames(6)
	# Both running belts took their pin. The one past the fin is already
	# on the distributor, the other one still has to pass it.
	assert_eq(pair[0].state, Pin.State.DISTRIBUTOR)
	assert_eq(pair[1].state, Pin.State.PATH)
	assert_eq(deck.pins_on_path(), 1)
	for pin: Pin in pair:
		assert_false(pin.shark_return)
	# A pin may touch fixed steel and the other pin, but not sink into them.
	# Belts flex under load (RIGID_MACHINE.md), flaps and bows give way.
	# Cords are 12 mm thick. A pin that presses in by more than half a cord
	# would be going through them. The belt model
	# uses the same 6 mm to decide that a pin lies on a belt (pin_belts.gd).
	var overlaps := {}
	var mask := PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT | PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN
	for frame: int in 80:
		await get_tree().physics_frame
		for pin: Pin in pair:
			var depths := Overlap.depths(pin, mask, true)
			for body: CollisionObject3D in depths:
				var driven: bool = deck.belts.motor.runs.has(body.get_rid())
				var gives := driven or (body is RigidBody3D and not body is Pin)
				if depths[body] > (BeltProfile.CORD_R if gives else Overlap.allowed()):
					overlaps[body.name] = [frame, depths[body]]
	assert_true(overlaps.is_empty(), str(overlaps))
	assert_signal_not_emitted(deck, "pin_passed_shark")
	assert_eq(pair[0].state, Pin.State.DISTRIBUTOR)
	assert_eq(pair[1].state, Pin.State.DISTRIBUTOR)
	assert_gt(pair[0].global_position.x, x)
	assert_lt(pair[1].global_position.x, x)
	assert_true(await wait_until(hall.lane.cycles[1].is_ready, 8.0))
	_assert_full_rack()


func test_wrong_lane_and_outer_guide_rails_cannot_capture_a_service_pin() -> void:
	var pair := deck.reserve_shark_pins()
	_drop(pair[0], Vector3(hall.lane.views[0].deck.spots[1].origin.x, -0.15, -19.65), Basis(Vector3.BACK, PI / 2.0))
	await _lift_out(pair[1])
	await wait_physics_frames(20)
	# The rails do not hold a solid pin for good: it slides over them and on
	# to the running shark belt. Up to that contact the pin stays loose.
	_drop(pair[1], Vector3(deck.spots[1].origin.x, PinDeck.BELT_TOP + 0.32, -19.68), Basis(Vector3.BACK, PI / 2.0))
	deck.release_shark_pins()
	var on_rails := 0
	for tick: int in 65:
		await get_tree().physics_frame
		var touched := pair[1].get_colliding_bodies().map(func(body: Node3D) -> StringName: return body.name)
		if touched.has(MachinePairAssembly.SHARK_BELTS) or touched.has(&"ForkRun"):
			break
		if touched.has(&"shark_assembly__col"):
			on_rails += 1
	assert_gt(on_rails, 0, "on the fixed rails")
	for pin: Pin in pair:
		assert_true(pin.is_free())
		assert_true(pin.shark_return)
	assert_eq(deck.pins_out_of_machine(), 2)
	assert_eq(deck.pins_short(2), 2)
	assert_eq(deck.pins_on_path(), 0)
	assert_eq(hall.lane.views[0].deck.pins_on_path(), 0)
	var floor_point := Vector3(deck.spots[1].origin.x, 0.35, -21.7)
	_drop(pair[1], floor_point, Basis(Vector3.BACK, PI / 2.0))
	await wait_physics_frames(120)
	assert_false(pair[1].get_colliding_bodies().is_empty(), "the pin reached the rear floor")
	assert_true(pair[1].is_free())
	assert_true(pair[1].shark_return)
	_assert_full_rack()
	assert_eq(hall.lane.request_set(2, true), "")
	# With no ball in play, queuing a pin on the band must not launch
	# another pin faster than a full-power delivery.
	var peak_speed := 0.0
	for tick: int in 8 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		for pin: Pin in deck.pins:
			if pin.is_free():
				peak_speed = maxf(peak_speed, pin.linear_velocity.length())
		if hall.lane.cycles[1].is_ready():
			break
	assert_true(hall.lane.cycles[1].is_ready())
	assert_lt(peak_speed, Bowler.SPEED_MAX)
	assert_eq(deck.standing_mask(), 1023)
	assert_eq(deck.pins_out_of_machine(), 2)
	assert_eq(deck.pins.size(), 22)


func test_incoming_pin_can_jam_at_guide_without_double_travel_or_a_phantom_count() -> void:
	control.start_lane(182, Config.MODE_SANDBOX)
	TestPhysicsWorld.load_tables(hall.lane)
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["02"]["EL"] = {"enabled": true, "percent": 100.0}
	control.configure_probabilities(profile, 182)
	var pair := deck.reserve_shark_pins()
	var incoming := pair[0]
	await _lift_out(incoming)
	_drop(incoming, Vector3(deck.spots[1].origin.x, PinDeck.BELT_TOP + 0.31, -19.90))
	deck.release_shark_pins()
	watch_signals(deck)
	assert_true(await wait_until(func() -> bool: return not deck.shark_pins().is_empty(), 2.0))
	assert_eq(deck.shark_pins(), pair, "the live guide event borrows the incoming pin before a spare")
	assert_eq(deck.pins_on_path(), 0)
	_assert_full_rack()
	assert_true(await wait_until(func() -> bool: return control.machine(2).displayed_code() == "EL", 6.0))
	assert_eq(control.machine(2).displayed_code(), "EL")
	assert_eq(deck.shark_pins(), pair)
	assert_signal_not_emitted(deck, "pin_passed_shark")
	deck.reset_all(PinDeck.FULL_RACK, true)
	assert_eq(deck.shark_pins().size(), 2, "an active obstruction survives rack rebuild")
	assert_eq(deck.pins_on_path(), 0)
	_assert_full_rack()
