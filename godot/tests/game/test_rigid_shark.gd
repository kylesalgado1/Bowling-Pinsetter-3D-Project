extends GutTest
## The gate can push a pin only through its hinge and contact surface.
## Exercise each actual machine with the motor running and no injected faults.
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	TestPhysicsWorld.load_tables(hall)
	await wait_physics_frames(4)
	hall.controller.clock_running = true


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func test_the_blade_stalls_on_a_real_obstruction_until_the_solenoid_can_finish() -> void:
	var guide := hall.view.shark
	var blade := guide._blade
	var stop := StaticBody3D.new()
	stop.collision_layer = PhysicsLayers.LOOSE
	stop.collision_mask = 0
	var box := BoxShape3D.new()
	box.size = Vector3(0.010, 0.040, 0.010)
	var block := CollisionShape3D.new()
	block.shape = box
	stop.add_child(block)
	hall.add_child(stop)
	stop.global_position = blade.global_position + Vector3(0.0, 0.022, -0.165)
	guide.on_pin_passed()
	await wait_physics_frames(36)
	assert_false(blade.freeze)
	assert_gt(guide.fin_angle_deg(), 2.0)
	assert_lt(guide.fin_angle_deg(), 18.0, "a real obstacle arrests the shaft partway")
	stop.queue_free()
	await wait_physics_frames(36)
	assert_almost_eq(guide.fin_angle_deg(), 24.0, 0.5, "the motor still applies torque after a stall")


func test_real_shovels_discharge_both_headings_onto_powered_rollers_without_repositioning() -> void:
	for view: PinsetterView in hall.views:
		var lift := view.elevator
		lift.advance = fposmod(view.deck._tip_at - 0.119 - lift._shovels[0].rest_s, lift._length)
		lift._pose_chain()
	await wait_physics_frames(2)
	var loads: Dictionary[Pin, Dictionary] = {}
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var lift := view.elevator
		var pin := deck.pins[0]
		var axis := Vector3.LEFT if view.number % 2 else Vector3.RIGHT
		var pose := Basis(Quaternion(Vector3.UP, axis))
		var center := lift.pin_center(lift.shovel_s(1))
		if view.number > 2:
			center.x += 0.005
		pin.release_at(Transform3D(pose, center - pose * MID), Pin.State.PATH)
		pin.ride_shovel()
		pin.spot = 0
		deck._queue_pin(pin)
		var entry: Dictionary = deck._on_path[pin]
		entry.tray = 1
		entry.lift_s = lift.shovel_s(1)
		loads[pin] = {"view": view, "last": center, "max_step": 0.0, "seen": {}, "passed": false}
	for tick: int in 330:
		await get_tree().physics_frame
		for pin: Pin in loads:
			var load: Dictionary = loads[pin]
			if load.passed:
				continue
			if pin.freeze:
				fail_test("a live pin froze during the transfer")
				return
			var view: PinsetterView = load.view
			for contact: Node3D in pin.get_colliding_bodies():
				load.seen[contact.name] = true
			var p := pin.to_global(MID)
			load.max_step = maxf(load.max_step, p.distance_to(load.last))
			load.last = p
			var shaft := view.deck._part(&"distributor.rear_shaft")
			if p.z >= shaft.global_position.z:
				load.passed = true
				assert_gt(p.x - view.deck._center_x, 0.055, "first command deflects the base to the right")
				assert_lt(pin.global_basis.y.z, -0.70, "the heavier end is leading")
	for load: Dictionary in loads.values():
		var view: PinsetterView = load.view
		var label := "lane %d" % view.number
		assert_true(load.passed, label)
		assert_lt(load.max_step, 0.025, label)
		assert_eq(view.shark.pins_passed, 1, label)
		for name: StringName in [&"shark_assembly__col", &"CountRod", MachinePairAssembly.SHARK_BELTS, &"CordRun2"]:
			assert_has(load.seen, name, label)
