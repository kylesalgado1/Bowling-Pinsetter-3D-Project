extends GutTest
## The same guided sphere must fit the real hardware, including the
## lane-side of the rack and the transition under the approach.

var hall: BowlingLane


func before_each() -> void:
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(3)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


## Two finishes in one plane flicker. The steel lining of the slot must stand in front of the wood.
func test_the_lining_of_the_approach_slot_stands_in_front_of_the_wood() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	for number: int in [1, 3]:
		var rim := building.find_child("ReturnTrack%02d" % number, true, false).get_node("WindowRim") as MeshInstance3D
		var left := building.find_child("ApronLeft%dMesh" % number, true, false) as MeshInstance3D
		var right := building.find_child("ApronRight%dMesh" % number, true, false) as MeshInstance3D
		var middle: float = (rim.global_transform * rim.get_aabb()).get_center().x
		var lining: PackedFloat32Array = PackedFloat32Array()
		for corner: Vector3 in rim.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			lining.append(absf((rim.global_transform * corner).x - middle))
		lining.sort()
		assert_gt(middle - (left.global_transform * left.get_aabb()).end.x, lining[0] + 0.0003, "left of lane %d" % number)
		assert_gt((right.global_transform * right.get_aabb()).position.x - middle, lining[0] + 0.0003, "right of lane %d" % number)


func test_each_transition_runs_on_twin_rods_into_one_fixed_lift() -> void:
	var space := hall.get_world_3d().direct_space_state
	for channel: PairReturn in hall.ball_return.channels:
		var id := ComponentRegistry.mounted_id(&"ball_return.transition_track", channel.first)
		var tip := ComponentRegistry.node_of(id).global_position
		var lift := channel.track.lift
		assert_almost_eq(lift[0].x, tip.x, 0.0001)
		assert_gt(lift[0].z - tip.z, 20.0)
		for side: float in [-1.0, 1.0]:
			for fraction: float in [0.0001, 0.35, 0.75, 0.99]:
				var z := lerpf(tip.z, lift[0].z, fraction)
				var rod := Vector3(channel.axis_x + side * 0.040, tip.y, z)
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
					rod + Vector3.UP * 0.05, rod, PhysicsLayers.WORLD))
				assert_false(hit.is_empty(), "missing rail at %s" % rod)
				if not hit.is_empty():
					assert_eq(hit.collider.get_parent().name, &"ReturnRods")
					assert_almost_eq(hit.position.y, rod.y + 0.008, 0.001)
			var slot := channel.track.seat + Vector3.BACK * side * BallReturn.RACK_PITCH_M
			var route := channel.route(int(side > 0), channel.door_entry(int(side > 0)), slot)
			assert_almost_eq(route[PairReturn.TRACK_POINT], Vector3(tip.x, lift[0].y, tip.z), Vector3.ONE * 0.0001)
			assert_eq(route.slice(PairReturn.TRACK_POINT + 1, -1), lift)
			assert_eq(route[-1], slot)
		assert_almost_eq(channel.track.seat.x, channel.axis_x, 0.0001)
		assert_gt(lift[-1].y, 0.44)


func test_rear_drum_supports_both_sides_of_the_ball_up_to_the_grip_rails() -> void:
	var space := hall.get_world_3d().direct_space_state
	for channel: PairReturn in hall.ball_return.channels:
		var path := channel.route(0, channel.door_entry(0), channel.track.seat)
		var drum := path[PairReturn.DRUM_POINT]
		for point: Vector3 in [drum, drum + Vector3.BACK * 0.15, drum + Vector3.BACK * 0.3]:
			for side: float in [-1.0, 1.0]:
				var direction := Vector3(side * 0.65, -0.76, 0.10 if point == drum else 0.0).normalized()
				var ray := PhysicsRayQueryParameters3D.create(point, point + direction * 0.15, PhysicsLayers.WORLD)
				var hit := space.intersect_ray(ray)
				assert_false(hit.is_empty())
				if not hit.is_empty():
					assert_almost_eq(point.distance_to(hit.position), BowlingBall.RADIUS_M, 0.0015)


func test_no_solid_floor_or_hood_crosses_the_return_path() -> void:
	var space := hall.get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = BowlingBall.RADIUS_M - 0.0015
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.collision_mask = PhysicsLayers.WORLD
	for channel: PairReturn in hall.ball_return.channels:
		var end := channel.track.seat + Vector3(0, BallReturn.RAIL_GRADE, 1) * 2 * BallReturn.RACK_PITCH_M
		var route := channel.route(0, channel.door_entry(0), end)
		var bad: Dictionary = {}
		for i: int in range(PairReturn.TRACK_POINT + 1, route.size()):
			var a := route[i - 1]
			var b := route[i]
			var count := ceili(a.distance_to(b) / 0.015)
			for step: int in count:
				var p := a.lerp(b, float(step + 1) / count)
				query.transform = Transform3D(Basis.IDENTITY, p)
				for hit: Dictionary in space.intersect_shape(query):
					var nameplate := (hit.collider as Node).get_parent().name
					if not bad.has(nameplate):
						bad[nameplate] = [p, p]
					bad[nameplate][1] = p
		assert_true(bad.is_empty(), "pair %d, channel penetration %s" % [channel.first, bad])


func test_ball_rolls_continuously_through_pickup_and_brakes_on_rack() -> void:
	var feed := hall.ball_return
	var channel := feed.channels[1]
	var ball := BowlingBall.create(12)
	hall.add_child(ball)
	ball.global_position = channel.track.lift[0] - Vector3.BACK * 0.2
	feed.restore_loose(channel.first, ball, {"side": 1, "reached": PairReturn.TRACK_POINT,
		"speed": 3.0, "outlet": channel.track.seat.z})
	var fastest := 0.0
	var final_speed := 0.0
	var climb := 0.0
	var turn := 0.0
	var reversals := 0
	# Allow for the last few ticks of brake contact before the rack
	# switch releases a rolling ball. Keep measuring every step.
	for i: int in 5 * Engine.physics_ticks_per_second / 2:
		var before := ball.global_position
		var basis := ball.global_basis
		await get_tree().physics_frame
		var delta := ball.global_position - before
		if delta.z < -0.0001:
			reversals += 1
		climb += delta.y
		turn += basis.get_rotation_quaternion().angle_to(ball.global_basis.get_rotation_quaternion())
		final_speed = delta.length() * Engine.physics_ticks_per_second
		fastest = maxf(fastest, final_speed)
		if not feed.guides(ball):
			break
	assert_false(feed.guides(ball))
	assert_eq(reversals, 0)
	assert_gt(climb, 0.62)
	assert_gt(turn, TAU * 2)
	assert_lt(fastest, 3.1)
	assert_lt(final_speed, BallReturn.AT_REST_SPEED_M_S)
	assert_lt(absf(ball.angular_velocity.x), 0.6)
	assert_false(ball.freeze, "the returning spare is a dynamic sphere")
	assert_almost_eq(ball.global_position.z, channel.track.seat.z + 2 * BallReturn.RACK_PITCH_M, 0.020,
		"brakes within the rubber guide, leaving clearance from the previous slot")
