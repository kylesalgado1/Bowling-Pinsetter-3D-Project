extends GutTest
## Detached test pins use the same hull, CCD and release path as a pin taken
## off the shark. Keep them outside PinDeck's inventory to observe full travel
## through Jolt without the powered conveyor taking custody at first contact.

const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Shark := preload("res://scripts/bowling/rigid_shark.gd")
var hall: BowlingCenter


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hall.lane.controller.clock_running = false


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _throw(mid: Vector3, velocity: Vector3, axis: Vector3 = Vector3.RIGHT) -> Array[Dictionary]:
	var contacts: Array[Dictionary] = []
	var pins: Array[Pin] = []
	for i: int in 4:
		var pin := Pin.create(90 + i)
		hall.add_child(pin)
		pins.append(pin)
		pin.shark_return = true
		pin.hold()
		var hits := {}
		contacts.append(hits)
		pin.body_entered.connect(func(body: Node) -> void:
			hits[body.name] = ComponentRegistry.component_of(body)
		)
		var base := mid + Vector3.RIGHT * MachinePairAssembly.center(i) - axis * Pin.HEIGHT_M * 0.5
		pin.release_at(Transform3D(Basis(Quaternion(Vector3.UP, axis)), base))
		pin.linear_velocity = velocity
	await wait_physics_frames(75)
	for pin: Pin in pins:
		pin.queue_free()
	await wait_physics_frames(2)
	return contacts


func _hits(contacts: Array[Dictionary], body: StringName, component: StringName) -> void:
	for i: int in contacts.size():
		assert_eq(contacts[i].get(body), ComponentRegistry.mounted_id(component, i + 1),
			"lane %d should touch %s, contacted %s" % [i + 1, body, contacts[i]])


func test_a_pin_released_by_hand_hits_the_table_without_affecting_the_rack() -> void:
	var body := Pin.create(90)
	hall.add_child(body)
	body.shark_return = true
	var contacts: Array[Node] = []
	body.body_entered.connect(func(other: Node) -> void: contacts.append(other))
	# A thin table rail in a clear section of the lane.
	var rail := StaticBody3D.new()
	rail.collision_layer = PhysicsLayers.TABLE
	rail.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 0.012, 0.4)
	shape.shape = box
	rail.add_child(shape)
	hall.add_child(rail)
	rail.global_position = Vector3(0.0, 0.5, -11.0)
	var above := Transform3D(Basis(Vector3.BACK, PI / 2.0), rail.global_position + Vector3(0.19, 0.45, 0.0))
	body.hold()
	body.release_at(above)
	body.linear_velocity = Vector3.DOWN * 6.0
	await wait_physics_frames(16)
	assert_has(contacts, rail)
	assert_gt(body.global_position.y, rail.global_position.y)
	assert_eq(hall.lane.deck.pins[0].collision_mask & PhysicsLayers.TABLE, 0)
	assert_eq(hall.lane.deck.standing_mask(), 1023)


func test_an_incoming_pin_hits_the_one_in_the_mechanics_hand() -> void:
	var hand := HandGrab.find(get_tree())
	var carried := Pin.create(90)
	var incoming := Pin.create(91)
	hall.add_child(carried)
	hall.add_child(incoming)
	hand.take_pin(carried)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(12)
	assert_false(carried.freeze)
	assert_gt(carried.collision_mask, 0)
	var contacts: Array[Node] = []
	incoming.shark_return = true # Enable contact reporting for this loose pin.
	incoming.body_entered.connect(func(other: Node) -> void: contacts.append(other))
	incoming.release_at(carried.global_transform.translated(Vector3.UP * 0.4))
	incoming.linear_velocity = Vector3.DOWN * 4.0
	await wait_physics_frames(16)
	assert_has(contacts, carried)
	assert_eq(hand.held, carried)
	assert_eq(hall.lane.deck.standing_mask(), 1023)


func test_thrown_pin_hits_curtain_then_falls_onto_transport_band() -> void:
	var hits := await _throw(Vector3(0, 0.16, -19.29), Vector3(0, 1.2, -2.4))
	_hits(hits, &"PitCurtain", &"lane.pit")
	_hits(hits, &"ball_return_transport_band__col", &"ball_return.transport_band")
	for lane: Dictionary in hits:
		assert_eq(lane.keys().front(), &"PitCurtain")
		assert_false(lane.has(&"ball_return_ball_cushion__col"))
	# The real gap below the curtain still admits a pin to the cushion.
	hits = await _throw(Vector3(0, -0.02, -19.43), Vector3(0, 0.8, -2.4))
	_hits(hits, &"ball_return_ball_cushion__col", &"ball_return.ball_cushion")


func test_free_pins_meet_the_actual_belts_on_each_machine() -> void:
	var hits := await _throw(Vector3(0, PinDeck.BELT_TOP + Pin.HEIGHT_M * 0.5 + 0.09, -19.90), Vector3.ZERO, Vector3.UP)
	_hits(hits, MachinePairAssembly.SHARK_BELTS, &"shark.assembly")
	hits = await _throw(Vector3(0.425, 1.28, -18.56), Vector3.ZERO, Vector3.FORWARD)
	_hits(hits, &"CordRun4", &"distributor.belt")


func test_shark_belts_are_level_with_distributor_and_preserve_the_center_gap() -> void:
	var player: PlayerController = hall.services.player
	assert_eq(player.collision_mask & PhysicsLayers.PIN_CONTACT, 0)
	assert_eq(hall.lane.ball.collision_mask & PhysicsLayers.PIN_CONTACT, 0)
	var space := hall.get_world_3d().direct_space_state
	for i: int in 4:
		var distributor := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"distributor.belt", i + 1))
		assert_almost_eq(distributor.end.y, PinDeck.BELT_TOP, 0.0005)
		for offset: float in [-0.035, 0.0, 0.035]:
			var above := Vector3(MachinePairAssembly.center(i) + offset, distributor.end.y + 0.04, -19.94)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				above, above + Vector3.DOWN * 0.23, PhysicsLayers.PIN_CONTACT))
			if is_zero_approx(offset):
				assert_true(hit.is_empty())
			else:
				assert_false(hit.is_empty())
				if not hit.is_empty():
					assert_eq(hit.collider.name, MachinePairAssembly.SHARK_BELTS)
					assert_almost_eq(hit.position.y, distributor.end.y, 0.0005, "same belt surface on lane %d" % (i + 1))


## Left the belts of the shark lead straight on to the inner lane. Right a short diagonal pair of
## cords takes the pin across. The gap between two driven surfaces is much shorter than a pin.
func test_both_ways_past_the_guide_run_on_driven_cords() -> void:
	var space := hall.get_world_3d().direct_space_state
	var probe := BoxShape3D.new()
	probe.size = Vector3(0.060, 0.012, 0.010)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.collision_mask = PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT
	for view: PinsetterView in hall.lane.views:
		var driven := view.deck.belts.motor.runs
		for side: float in [-1.0, 1.0]:
			var last := -19.95
			var gap := 0.0
			var passed: Array[StringName] = []
			for step: int in 66:
				var z := -19.95 + step * 0.01
				var x := Layout.LANES[1]
				if side > 0.0:
					x = clampf(Shark.FORK.x + (z - Shark.FORK.z) * tan(Shark.FORK_ANGLE), 0.040, Layout.LANES[2])
				query.transform.origin = Vector3(MachinePairAssembly.center(view.number - 1) + x, PinDeck.BELT_TOP - 0.007, z)
				for hit: Dictionary in space.intersect_shape(query):
					if driven.has(hit.rid):
						gap = maxf(gap, z - last)
						last = z
						if not passed.has(hit.collider.name):
							passed.append(hit.collider.name)
			var where := "lane %d, %s, over %s" % [view.number, "left" if side < 0.0 else "right", passed]
			assert_gt(last, -19.31, where)
			assert_lt(gap, 0.09, where)
			assert_has(passed, StringName("CordRun1" if side < 0.0 else "CordRun2"), where)


func test_loose_pins_beside_the_guide_ride_on_into_the_first_open_slots() -> void:
	# These pins stay outside the inventory. The moving cords carry them
	# past the guide, and the ejector flaps push them into slots 8 and 9.
	var supports: Dictionary[Pin, StringName] = {}
	var landed: Dictionary[Pin, bool] = {}
	var axis := Basis(Quaternion(Vector3.UP, Vector3.FORWARD))
	for view: PinsetterView in hall.lane.views:
		for side: float in [-1.0, 1.0]:
			var pin := Pin.create(90 + supports.size())
			hall.add_child(pin)
			var run := view.deck._part(&"distributor.belt").get_node("CordRun1" if side < 0.0 else "CordRun2")
			assert_eq(ComponentRegistry.component_of(run), ComponentRegistry.mounted_id(&"distributor.belt", view.number))
			var bow := &"distributor.retaining_bow.08" if side < 0.0 else &"distributor.retaining_bow.09"
			supports[pin] = ComponentRegistry.mounted_id(bow, view.number)
			pin.body_entered.connect(func(body: Node) -> void:
				if body == run:
					landed[pin] = true
			)
			pin.shark_return = true
			pin.hold()
			var middle := Vector3(view.deck._center_x + Layout.LANES[1 if side < 0.0 else 2], PinDeck.BELT_TOP + 0.09, -19.42)
			pin.release_at(Transform3D(axis, middle - axis.y * Pin.HEIGHT_M * 0.5))
	await wait_physics_frames(180)
	for pin: Pin in supports:
		var at := pin.to_global(pin.center_of_mass)
		assert_has(landed, pin, "landed on the inner cords before reaching %s" % supports[pin])
		assert_true(pin.is_free())
		assert_between(at.y - PinDeck.BELT_TOP, -0.030, 0.0, "the pin lies below the top of the belts")
		assert_true(pin.get_colliding_bodies().any(func(body: Node3D) -> bool:
			return ComponentRegistry.component_of(body) == supports[pin]), "retaining bow supports the loose pin at %s" % at)
		pin.queue_free()


func test_tosses_cannot_cross_kickbacks_closed_guards_or_rear_wall() -> void:
	for direction: float in [-1.0, 1.0]:
		var side := await _throw(Vector3(direction * 0.28, 0.18, -19.34), Vector3(direction * 2.4, 1.2, 0))
		_hits(side, &"lane_pit__col", &"lane.pit")
	var guard := await _throw(Vector3(0, 0.9, -20.84), Vector3(0, 1.2, 2.4))
	_hits(guard, &"elevator_rear_guard__col", &"elevator.rear_guard")
	var wall := await _throw(Vector3(0, 2.20, -26.1), Vector3(0, 1.2, -2.4))
	for i: int in wall.size():
		assert_has(wall[i], &"mechanic_area_wall__col" if i < 2 else &"WallRearRight")
