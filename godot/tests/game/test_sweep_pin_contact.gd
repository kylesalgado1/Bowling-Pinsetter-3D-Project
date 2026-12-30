extends GutTest
## Measure an actual powered sweep over settled deadwood. The face should
## push the pin into the pit without launching it into the rear cushion.

const SWEEP := NexgenCycle.SWEEP
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous_mode: StringName


func before_each() -> void:
	ComponentRegistry.clear()
	previous_mode = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func after_each() -> void:
	Config.set_game_mode(previous_mode)
	ComponentRegistry.clear()


func test_sweep_pushes_axial_deadwood_at_the_blade_speed() -> void:
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var deck := lane.deck
	var rig := lane.view
	var driver := rig.driver
	var guard := driver.clips_of_motion(SWEEP, &"lower_guard")
	driver.pose(guard, driver.duration_of(guard))
	var guard_material := rig.sweep_contact.physics_material_override
	# A single load isolates the blade impulse from pin-to-pin impacts.
	var pin := deck.pins[0]
	pin.max_contacts_reported = 24
	pin.contact_monitor = true
	for i: int in range(1, 10):
		deck.pins[i].hold()
	var axis := Basis(Vector3.RIGHT, PI * 0.5)
	var start := deck.spots[1].origin + Vector3(-0.09, 0.065, -0.6475)
	pin.release_at(Transform3D(axis, start - axis * MID))
	await wait_physics_frames(80)
	assert_true(pin.is_still())
	assert_true(driver.play(SWEEP, &"sweep_once"))
	var previous_z := rig.sweep_contact.global_position.z
	var blade_speed := 0.0
	var outgoing := 0.0
	var rebound := 0.0
	var landed := false
	for tick: int in 360:
		await get_tree().physics_frame
		var z := rig.sweep_contact.global_position.z
		blade_speed = maxf(blade_speed, (previous_z - z) * Engine.physics_ticks_per_second)
		previous_z = z
		if pin.is_free():
			var cog := pin.to_global(pin.center_of_mass)
			if cog.z > deck.pit_edge_z:
				outgoing = maxf(outgoing, -pin.linear_velocity.z)
			elif cog.y > deck._band_y + PinDeck.PIN_RADIUS_M:
				rebound = maxf(rebound, pin.linear_velocity.z)
			if not landed and pin.state == Pin.State.PIT and not pin.freeze:
				for body: Node3D in pin.get_colliding_bodies():
					if ComponentRegistry.component_of(body) == &"ball_return.transport_band":
						landed = true
						break
		if not driver.is_active(SWEEP, &"sweep_once"):
			break
	assert_gt(outgoing, 0.8 * blade_speed)
	assert_lt(outgoing, 1.1 * blade_speed, "the blade imparts its speed to a resting pin")
	assert_lt(rebound, 0.4 * blade_speed, "the pin clears the lip without a hard rebound")
	assert_lt(pin.to_global(MID).z, deck.pit_edge_z)
	assert_eq(rig.sweep_contact.physics_material_override, guard_material, "stationary guard contact is restored")
	if deck._pickup == null:
		assert_true(deck._on_path.has(pin), "the same pin reaches the scripted transport band")
		return
	# The native belt leaves the pin loose until the next shovel arrives.
	assert_true(landed, "the same loose pin contacts the transport band during the sweep")
	assert_true(await wait_until(func() -> bool: return deck._on_path.get(pin, {}).has("lift_s"),
		6.0, "the elevator picks up the swept pin"))
