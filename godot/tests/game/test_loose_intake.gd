extends GutTest
## Start with five original rack pins on the running pit band. Of the two
## stacked pins the lower lies against the red face under the cushion, the
## upper leans on it from the front. They fit without a shove.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
var previous: StringName
var deck: PinDeck


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func _drop(index: int, x: float, z: float, yaw: float, facing: int, extra := 0.0) -> void:
	var pin := deck.pins[index]
	var axis := Basis(Vector3.UP, yaw) * Basis(Vector3.BACK, facing * PI * 0.5)
	var center := deck.spots[1].origin + Vector3(x, 0.0, z)
	center.y = deck._band_support(axis.y, center) + extra
	pin.spot = 0
	pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)


## Test all enabled sections, including the crown under the cushion.
## The disabled sweep hull fills the neck and is not the impact shape.
func _initial_overlaps(pin: Pin) -> Dictionary:
	var overlaps := {}
	var query := PhysicsShapeQueryParameters3D.new()
	query.exclude = [pin.get_rid()]
	query.collision_mask = pin.collision_mask
	for child: Node in pin.get_children():
		var section := child as CollisionShape3D
		if section == null or section.disabled:
			continue
		query.shape = section.shape
		query.transform = section.global_transform
		for hit: Dictionary in pin.get_world_3d().direct_space_state.intersect_shape(query):
			overlaps[hit.collider.name] = true
	return overlaps


func _on_plate(pin: Pin) -> bool:
	var local := pin.to_global(MID) - deck.spots[1].origin
	return local.y < 0.0 and local.z < -1.48 and absf(local.x) > 0.15 and deck._touches_deflector(pin)


## The shovels whose steel this pin touches now.
func _shovels_under(pin: Pin) -> Array[StringName]:
	var ids: Array[StringName] = []
	for body: Node3D in pin.get_colliding_bodies():
		var id := ComponentRegistry.component_of(body)
		if String(id).begins_with("elevator.shovel."):
			ids.append(id)
	return ids


func test_loose_stack_leaves_the_red_face_and_rides_separate_shovels() -> void:
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	deck = hall.deck
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	# A defined start: a physics space of its own and a loaded table, which leaves room upstairs
	# (ADR 0007). From some other starts two of the pins share a shovel for a moment.
	TestPhysicsWorld.load_tables(hall)
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true
	var pins := deck.pins.slice(0, 5)
	var base: Pin = pins[0]
	var upper: Pin = pins[2]
	# The low flares reach farther up the belt than the red uprights. Lay
	# the lower pins along them. The fourth pin starts far enough back to
	# arrive on its own. These poses were found by trial.
	_drop(0, -0.500, -1.637, 0.371, 1)
	_drop(1, 0.447, -1.650, -0.371, -1)
	_drop(2, -0.500, -1.547, 0.20, 1, 0.077)
	_drop(3, 0.430, -1.020, 0.04, 1)
	_drop(4, 0.0, -1.375, 0.005, 1)
	# The cushion and the three convex sections against the steel
	# can fill a short contact list before the supporting pin appears.
	upper.max_contacts_reported = 48
	for pin: Pin in pins:
		var overlaps := _initial_overlaps(pin)
		assert_true(overlaps.is_empty(), "%s starts inside %s" % [pin.name, overlaps])
	var stacked := false
	var landed := -1
	var touched := {}
	var frozen := {}
	var loaded := {}
	var raised := {}
	var felt: Dictionary[Pin, Array] = {}
	var last_load := -1
	for tick: int in 2200:
		await get_tree().physics_frame
		if landed < 0 and upper.is_free() and not upper.freeze:
			var state := PhysicsServer3D.body_get_direct_state(upper.get_rid())
			for i: int in state.get_contact_count():
				var body := state.get_contact_collider_object(i) as Node
				if not stacked and body == base and base.is_free() and _on_plate(base):
					stacked = upper.to_global(MID).y > base.to_global(MID).y + PinDeck.PIN_RADIUS_M
				if stacked and body != null and ComponentRegistry.component_of(body) == &"ball_return.transport_band" \
						and deck._pit_speed(upper.to_global(MID)) > 0.0:
					landed = tick
		for pin: Pin in pins:
			if raised.has(pin):
				continue
			if _on_plate(pin):
				touched[signf(pin.to_global(MID).x - deck._center_x)] = true
				if pin.freeze:
					frozen.get_or_add(pin.name, tick)
			var entry: Dictionary = deck._on_path.get(pin, {})
			var steel := _shovels_under(pin)
			var before: Array = felt.get(pin, [])
			felt[pin] = steel
			if not entry.has("lift_s") or entry.tray <= 0:
				# A skewed pin can fall back onto the sheet and wait for
				# a later shovel (docs/NATIVE_INTAKE.md).
				loaded.erase(pin)
				continue
			if loaded.get(pin) != entry.tray:
				assert_false(loaded.has(pin), "a pin cannot pass from one shovel to another")
				assert_gt(tick, last_load)
				assert_false(entry.tray in loaded.values(), "each pin needs its own shovel")
				# No reservation: the intake writes the record from the
				# contacts of the step before (docs/NATIVE_INTAKE.md).
				var flight := StringName("elevator.shovel.%02d" % entry.tray)
				assert_true(flight in steel or flight in before, "%s is recorded on a shovel it does not touch" % pin.name)
				last_load = tick
				loaded[pin] = entry.tray
			# Require the same body to rise above the sheet, resting on the
			# actual steel of the shovel in its record.
			if pin.to_global(MID).y > deck._band_y + 0.17:
				for body: Node3D in pin.get_colliding_bodies():
					var under := ComponentRegistry.component_of(body)
					if String(under).begins_with("elevator.shovel."):
						assert_eq(under, StringName("elevator.shovel.%02d" % entry.tray))
						raised[pin] = tick
		if raised.size() == pins.size():
			break
	assert_eq(touched.size(), 2, "real contact on both red faces")
	assert_true(stacked, "the upper pin rested on the loose pin against the left plate")
	assert_gte(landed, 0, "the upper pin must fall free onto the powered belt")
	assert_true(frozen.is_empty(), "frozen against a red plate at tick %s" % frozen)
	assert_eq(raised.size(), pins.size(), "all five pins must ride up the elevator")


func test_aligned_arrivals_keep_their_sideways_momentum_on_the_open_sheet() -> void:
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(4)
	deck = hall.deck
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true
	# Start in the two former guide columns, with equal outward impulses.
	# There is no rail or other pin in contact to take that momentum.
	var starts: Array[Vector3] = []
	for i: int in 2:
		var side := 2 * i - 1
		var start := deck._band_slot(i) + Vector3.BACK * 0.45
		var local := start - deck.spots[1].origin
		_drop(i, local.x, local.z, 0.05 * side, side)
		var pin := deck.pins[i]
		starts.append(pin.to_global(MID))
		# The grip of the band (BAND_FRICTION in pin_belts.gd) soon stops a slide.
		# This push was found by trial.
		pin.linear_velocity = Vector3(side * 0.75, 0, -0.33)
		pin.angular_velocity = Vector3.UP * (side * 0.9)
	var frozen := {}
	for tick: int in 22:
		await get_tree().physics_frame
		for pin: Pin in deck.pins.slice(0, 2):
			if pin.freeze:
				frozen.get_or_add(pin.name, tick)
	assert_true(frozen.is_empty(), "pin captured over open belt at tick %s" % frozen)
	for i: int in 2:
		var pin := deck.pins[i]
		var travel := pin.to_global(MID) - starts[i]
		assert_gt(travel.x * (2 * i - 1), 0.025, "outward slip survives landing")
		assert_lt(travel.z, -0.03, "belt still advances the pin")
		assert_gt(absf(pin.angular_velocity.dot(pin.global_basis.y)), 0.5, "sheet spins the belly")


func test_pin_behind_the_right_flare_leaves_the_open_sheet_feeding(pose: Variant = use_parameters([
	[Vector3(0.643, -0.254, -1.821), Vector3(0.505, -0.108, 0.857)],
	[Vector3(0.592, -0.247, -1.817), Vector3(0.829, 0.0, 0.559)],
])) -> void:
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	# Beside the ball door a 0.48 m high shoe stands in front of the corner, so a pin has to get over
	# its top edge. On lane 2 the door is on the left, and the right corner still has the low plate.
	deck = hall.cycles[1].deck
	if deck._pickup == null:
		assert_null(deck._pickup)
		return
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true
	# The chain starts where the first shovel comes after the pins have lain down on the comb.
	var lift := deck._lift
	lift.advance = fposmod(0.04 - lift._shovels[0].rest_s, lift._length)
	lift._pose_chain()
	# A pin knocked over the top edge of the low plate can come to rest behind it.
	var corner := deck.pins[8]
	var axis := Basis(Quaternion(Vector3.UP, pose[1].normalized()))
	var center: Vector3 = deck.spots[1].origin + pose[0]
	corner.spot = 0
	corner.release_at(Transform3D(axis, center - axis * MID), Pin.State.PIT)
	# One pin from each side. Two that arrive together can brace across the
	# opening until the rollers part them, with or without the third pin.
	# So the second, on the side of the stranded pin, follows once a shovel has the first.
	_drop(0, -0.280, -1.610, 0.02, 1)
	for pin: Pin in [corner, deck.pins[0]]:
		assert_true(_initial_overlaps(pin).is_empty(), "%s starts clear" % pin.name)
	var second_released := false
	var raised := {}
	for tick: int in 820:
		await get_tree().physics_frame
		if not second_released and deck._on_path.get(deck.pins[0], {}).has("lift_s"):
			second_released = true
			_drop(1, 0.275, -1.350, 0.01, -1)
			assert_true(_initial_overlaps(deck.pins[1]).is_empty(), "%s starts clear" % deck.pins[1].name)
		for pin: Pin in [deck.pins[0], deck.pins[1]]:
			var entry: Dictionary = deck._on_path.get(pin, {})
			if entry.has("lift_s") and entry.tray > 0 and pin.to_global(MID).y > deck._band_y + 0.17:
				raised[pin] = entry.tray
		if raised.size() == 2:
			break
	assert_true(second_released, "a shovel takes the first pin")
	var settled := corner.to_global(MID) - deck.spots[1].origin
	assert_gt(settled.x, PinDeck.DEFLECTOR_INNER.x)
	assert_lt(settled.z, PinDeck.DEFLECTOR_OUTER.z)
	assert_false(corner.freeze, "the stranded pin stays physical")
	assert_eq(raised.size(), 2, "both original pins ride up past the blocked corner")
	assert_ne(raised.get(deck.pins[0]), raised.get(deck.pins[1]), "separate shovels")
