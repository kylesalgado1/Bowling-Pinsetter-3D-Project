extends GutTest
## Sweep the real pin hull from every parked bow to its matching holder.
## The red supports must remain solid immediately beside the opening.
const Overlap := preload("res://tests/game/pin_overlap.gd")
var previous: StringName


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()


func after_each() -> void:
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func _hits_frame(pin: Pin, pose: Transform3D, frame: MeshInstance3D) -> bool:
	var hull := pin.get_child(0) as CollisionShape3D
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = hull.shape
	query.transform = pose * hull.transform
	query.collision_mask = PhysicsLayers.WORLD
	for hit: Dictionary in pin.get_world_3d().direct_space_state.intersect_shape(query, 128):
		if hit.collider.get_parent() == frame:
			return true
	return false


## A pin parked on a bow waits for the holder right below it (OSM 1-15), so
## the one on bow 1 stays there. The spare for holder ten comes off the feed
## and rides the belts and rollers across the frame to its own bow.
func test_last_spare_crosses_the_frame_from_bow_one_to_holder_ten() -> void:
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	var deck := hall.deck
	if not deck.transfers.enabled():
		return
	deck.reset_all(0)
	var parked: Pin = null
	var spare: Pin = null
	for pin: Pin in deck.pins:
		if pin.state != Pin.State.DISTRIBUTOR:
			continue
		if pin.spot == 1:
			parked = pin
			continue
		spare = pin
		deck.take_carried_pin(pin)
		pin.global_position += Vector3.UP * 3.0
	assert_not_null(parked)
	var departing := deck.holder_pin(10)
	deck.take_carried_pin(departing)
	departing.global_position += Vector3.UP * 3.0
	var frame := deck._part(&"distributor.assembly") as MeshInstance3D
	var own := deck._station_points[9]
	var middle := Vector3.UP * Pin.HEIGHT_M * 0.5
	# The pose and speed at which the right feed cords carry a pin in.
	var lying := Basis(Vector3.RIGHT, -PI * 0.5)
	var start := Vector3(deck._station_points[8].x, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M, -19.42)
	spare.spot = 0
	spare.release_at(Transform3D(lying, start - lying * middle), Pin.State.DISTRIBUTOR)
	spare.linear_velocity = Vector3.BACK * 1.1
	var last_belly := spare.to_global(middle)
	var low := INF
	var step := 0.0
	var overlap := false
	for tick: int in 240:
		await get_tree().physics_frame
		var belly := spare.to_global(middle)
		if absf(belly.x - own.x) > PinDeck.SPOT_SPACING_M * 0.25:
			low = minf(low, belly.y)
		step = maxf(step, belly.distance_to(last_belly))
		last_belly = belly
		overlap = overlap or _hits_frame(spare, spare.global_transform, frame)
		if deck.holder_pin(10) == spare:
			break
	assert_same(deck.holder_pin(10), spare)
	assert_false(overlap, "the belly must clear the crossmembers")
	assert_gt(low, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M * 0.5, "it rides over every other opening")
	# From the cords down to the holder a pin falls 0.33 m, so its middle reaches 2.55 m/s.
	assert_lt(step, 2.55 / Engine.physics_ticks_per_second, "it falls and does not jump")
	assert_eq(parked.state, Pin.State.DISTRIBUTOR)
	assert_eq(parked.spot, 1)
	assert_true(deck.transfers._stations._bows[0].supported(parked))


func test_every_pin_clears_the_visible_and_solid_steel_on_all_lanes() -> void:
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	var bows: Dictionary[Pin, RefCounted] = {}
	for lane: int in 4:
		var deck := hall.cycles[lane].deck
		deck.driver.reset_to_rest()
		deck.reset_all(0)
		var frame := deck._part(&"distributor.assembly") as MeshInstance3D
		var collider := frame.get_node("distributor_assembly__col/CollisionShape3D") as CollisionShape3D
		var shell := collider.shape as ConcavePolygonShape3D
		assert_true(shell.get_faces() == frame.mesh.get_faces())
		for station: int in range(1, 11):
			var pin := deck.pins[station - 1]
			var parked := pin.global_transform
			var target := deck._holders[station].global_transform * deck._holder_offsets[station]
			var label := "Lane %d station %d" % [lane + 1, station]
			var clear := true
			for step: int in 49:
				if _hits_frame(pin, parked.interpolate_with(target, step / 48.0), frame):
					clear = false
					break
			assert_true(clear, label)
			var beside := parked
			beside.origin.y = frame.global_position.y + 0.040
			beside.origin.x += PinDeck.SPOT_SPACING_M * 0.25
			assert_true(_hits_frame(pin, beside, frame), label + " has a side support")
			var departing := deck.holder_pin(station)
			deck.take_carried_pin(departing)
			departing.global_position += Vector3.UP * 3.0
			if deck.transfers.enabled():
				bows[pin] = deck.transfers._stations._bows[station - 1]
	# Sweep tests alone would miss a fixed bow, bridge or belt that the
	# drop passed through. Sample the loaded bodies every tick. A solid pin
	# rests on its own two leaves until they open, and it may brush a rail
	# or cord on the way down, but it never sinks into one.
	var opened := {}
	var returned := {}
	var overlaps := {}
	for tick: int in 130:
		await get_tree().physics_frame
		for pin: Pin in bows:
			for leaf: RigidBody3D in bows[pin].leaves:
				if absf(leaf.rotation.z) > 1.5:
					opened[leaf] = true
				elif opened.has(leaf) and absf(leaf.rotation.z) < 0.0001:
					returned[leaf] = true
			if pin.state == Pin.State.HOLDER:
				continue
			# The slop is Jolt's, so measure the three sections that Jolt collides.
			var depths := Overlap.depths(pin, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT, true)
			for body: CollisionObject3D in depths:
				if body is RigidBody3D and body in bows[pin].leaves:
					continue
				if depths[body] > Overlap.allowed():
					overlaps[body.get_path()] = [tick, depths[body]]
	assert_true(overlaps.is_empty(), str(overlaps))
	for bow: RefCounted in bows.values():
		assert_true(bow.shut())
		for leaf: RigidBody3D in bow.leaves:
			assert_true(opened.has(leaf), "Opened " + leaf.name)
			assert_true(returned.has(leaf), "Spring returned " + leaf.name)
			# The spring rests within its dead band (split_bow.gd, step).
			assert_almost_eq(leaf.rotation.z, 0.0, 0.0002, "Still shut " + leaf.name)
	for lane: int in 4:
		var deck := hall.cycles[lane].deck
		for station: int in range(1, 11):
			assert_same(deck.holder_pin(station), deck.pins[station - 1])
