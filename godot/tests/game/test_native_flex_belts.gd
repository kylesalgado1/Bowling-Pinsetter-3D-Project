extends GutTest
## Exercise the same grid used for traction and for the rendered upper runs.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Overlap := preload("res://tests/game/pin_overlap.gd")
const DT := 1.0 / 120.0
const BAND := Vector3(0.0, -0.32, -19.74143)
## Outboard cord of the left inner lane, beside slot 5.
const CORD := Vector3(Layout.LANES[1] - Layout.GAP, Layout.INNER_TOP, -18.72252)
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)

var before: Array
var solver: RefCounted


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	solver = GsPhysics.create(&"GsBelt")
	if OS.get_environment("BOWLINGSIM_CPP") == "0" or OS.get_environment("BOWLINGSIM_NATIVE") == "0":
		assert_null(solver)
		return
	assert_not_null(solver)
	var points := PackedVector3Array()
	var widths := PackedFloat32Array()
	for run: int in range(1, 7):
		points.append_array(Layout.ends(run))
		widths.append(2.0 * Layout.gap(run))
	solver.configure(0.0, -19.28534, -20.19752, Layout.OUTER_FRONT, Layout.INNER_FRONT, Layout.REAR_Z, Layout.IDLER_Z,
			points[10], points[11])
	solver.route(points, widths, Layout.REAR_Z)


func after_each() -> void:
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


## Middle of a front turn's outer cord.
func _turn(run: int) -> Vector3:
	var ends := Layout.ends(run)
	return (ends[0] + ends[1]) * 0.5 + (ends[1] - ends[0]).normalized().cross(Vector3.UP) * Layout.TURN_GAP


func _load(point: Vector3, pit: bool, force: float, drag := 0.0, tension := 2, hz := 120) -> Vector4:
	for tick: int in roundi(hz / 4.0):
		solver.deposit(point, pit, force, drag)
		solver.step(1.0 / hz, 0.76, 1.4, tension, 0.0, 9.8)
	return solver.reading(point, pit)


func test_inner_cord_bears_the_turn_and_stays_on_both_rollers() -> void:
	if solver == null:
		return
	var above_fin := Vector3(CORD.x, CORD.y, -19.54876)
	var loaded := _load(above_fin, false, 16.0)
	assert_gt(loaded.x, 0.001)
	assert_almost_eq(loaded.z, 1.4, 0.001)
	for z: float in [Layout.IDLER_Z, Layout.REAR_Z]:
		assert_almost_eq(solver.reading(Vector3(CORD.x, CORD.y, z), false).x, 0.0, 0.00001)


func test_sheet_spreads_weight_and_recovers_when_the_drive_is_stopped() -> void:
	if solver == null:
		return
	var rest := _load(BAND, true, 0.0)
	var loaded := _load(BAND, true, 68.0)
	var adjacent: Vector4 = solver.reading(BAND + Vector3.RIGHT * 0.18, true)
	assert_gt(loaded.x, adjacent.x)
	assert_gt(adjacent.x, rest.x)
	assert_gt(loaded.y, rest.y)
	var original := PackedVector3Array([Vector3.ZERO, Vector3.FORWARD * 0.45609])
	var bent: PackedVector3Array = solver.deform(original, BAND, true)
	assert_eq(original[0], Vector3.ZERO)
	assert_almost_eq(bent[0].y, -loaded.x, 0.000001)
	assert_almost_eq(bent[1].y, 0.0, 0.000001)
	solver.step(DT, 0.0, 0.0, 2, 0.0, 9.8)
	var recovering: Vector4 = solver.reading(BAND, true)
	assert_eq(recovering.z, 0.0)
	assert_lt(recovering.x, loaded.x)
	for tick: int in 45:
		solver.step(DT, 0.0, 0.0, 2, 0.0, 9.8)
	assert_almost_eq(solver.reading(BAND, true).x, rest.x, 0.00001)


func test_individual_cords_and_crossover_stretch_with_load() -> void:
	if solver == null:
		return
	var high := _load(CORD, false, 16.0)
	var neighbour: Vector4 = solver.reading(CORD + Vector3.RIGHT * 2.0 * Layout.GAP, false)
	assert_gt(high.x, neighbour.x)
	assert_gt(high.y, neighbour.y)
	var sag := _load(_turn(6), false, 16.0)
	assert_gt(sag.x, high.x)
	assert_gt(sag.y, high.y)
	for hz: int in [60, 240]:
		solver.reset()
		var compared := _load(_turn(6), false, 16.0, 0.0, 2, hz)
		assert_almost_eq(compared.x, sag.x, 0.00001)
		assert_almost_eq(compared.y, sag.y, 0.01)


func test_a_slack_loaded_pair_slips_before_its_neighbour_and_must_spin_back_up() -> void:
	if solver == null:
		return
	assert_almost_eq(_load(CORD, false, 16.0, 22.0).z, 1.4, 0.001)
	var stalled := _load(CORD, false, 16.0, 22.0, 1)
	assert_eq(stalled.z, 0.0)
	assert_almost_eq(stalled.w, 1.4, 0.001)
	assert_lt(solver.grip(CORD, false), 0.5)
	assert_almost_eq(solver.reading(CORD + Vector3.RIGHT * (Layout.LANES[2] - Layout.LANES[1]), false).z, 1.4, 0.001)
	assert_gt(solver.scroll_speed(), 0.0)
	assert_lt(solver.scroll_speed(), 1.4)
	solver.step(DT, 0.76, 1.4, 1, 0.0, 9.8)
	var released: Vector4 = solver.reading(CORD, false)
	assert_gt(released.z, 0.0)
	assert_lt(released.z, 1.4)
	assert_almost_eq(_load(CORD, false, 0.0, 0.0, 1).z, 1.4, 0.001)
	assert_eq(_load(CORD, false, 0.0, 0.0, 0).z, 0.0)


## A contour on the outer cord of the left inner run. Isolate the
## pair to keep the adjacent bow and ejector from taking its weight.
func _drop_on_cord(deck: PinDeck, clearance: float) -> Pin:
	const CORD_LAYER := 1 << 30
	var cord := deck._part(&"distributor.belt").get_node("CordRun1") as StaticBody3D
	cord.collision_layer |= CORD_LAYER
	var pin := deck.pins[1]
	var along := Basis(Vector3.RIGHT, -PI * 0.5)
	var bearing := CORD + Vector3(deck._center_x, PinDeck.PIN_RADIUS_M + clearance, 0.0)
	pin.spot = 0
	pin.release_at(Transform3D(along, bearing - along * MID), Pin.State.DISTRIBUTOR)
	pin.collision_layer = 0
	pin.collision_mask = CORD_LAYER
	return pin


func test_all_four_rigs_bear_live_loads_and_one_can_stop_in_isolation() -> void:
	if solver == null:
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(30)
	assert_eq(hall.views.size(), 4)
	var baseline: Array[float] = []
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var surface := BAND + Vector3.RIGHT * deck._center_x
		assert_gt(deck._pit_speed(surface), 0.0)
		_drop_on_cord(deck, 0.0)
	await wait_physics_frames(12)
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var surface := BAND + Vector3.RIGHT * deck._center_x
		assert_has(deck.pins[1].get_colliding_bodies(), deck._part(&"distributor.belt").get_node("CordRun1"))
		assert_gt(deck.belts.maximum(false).x, 0.0011)
		baseline.append(deck.belts.reading(surface, true).x)
		var axis := Basis(Vector3.BACK, PI * 0.5)
		surface.y = deck._band_support(axis.y) + 0.004
		deck.pins[0].release_at(Transform3D(axis, surface - axis * MID), Pin.State.PIT)
	hall.views[1].driver.distributor_condition.tension = 0
	hall.views[2].driver.distributor_condition.tension = 1
	await wait_physics_frames(8)
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var center := deck.pins[0].to_global(MID)
		assert_gt(deck.belts.reading(center, true).x, baseline[view.number - 1] + 0.0001)
		if view.number == 2:
			assert_eq(deck._pit_speed(center), 0.0)
			assert_eq(deck._distributor_speed(deck.pins[1]), 0.0)
		else:
			assert_gt(deck._pit_speed(center), 0.0)
			assert_gt(deck._distributor_speed(deck.pins[1]), 0.0)
		var mu := deck._distributor_friction(deck.pins[1])
		if view.number == 3:
			assert_between(mu, 0.1, 0.13)
		elif view.number != 2:
			assert_almost_eq(mu, Pin.FRICTION, 0.001)
	ComponentRegistry.clear()


func test_a_flying_pin_only_loads_the_cord_when_its_lower_contour_touches() -> void:
	if solver == null:
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	# The cord first settles under the pins that wait on it. It is steady after 56 ticks.
	await wait_physics_frames(72)
	var deck := hall.deck
	var pin := _drop_on_cord(deck, 0.08)
	var rest := deck.belts.reading(CORD, false)
	var peak := rest.x
	var seen := false
	for tick: int in 36:
		await get_tree().physics_frame
		var loaded := deck.belts.reading(CORD, false)
		if not pin.get_colliding_bodies().is_empty():
			seen = true
		if not seen:
			assert_almost_eq(loaded.x, rest.x, 0.00002)
		else:
			peak = maxf(peak, loaded.x)
	assert_true(seen)
	assert_gt(peak, rest.x + 0.0001)
	# The load has moved on, but after 36 ticks the tail of the 381 mm
	# pin can still straddle the probe. Check the initial rebound now,
	# then check full recovery as soon as the trailing end clears it.
	var residual := deck.belts.reading(CORD, false).x - rest.x
	assert_lt(absf(residual), 0.15 * (peak - rest.x), "the cord has rebounded at least 85%")
	for tick: int in 12:
		if pin.to_global(2.0 * MID).z > CORD.z:
			break
		await get_tree().physics_frame
	assert_gt(pin.to_global(2.0 * MID).z, CORD.z, "the pin must pass the probe")
	assert_almost_eq(deck.belts.reading(CORD, false).x, rest.x, 0.00002, "the cord recovers behind the passing load")
	ComponentRegistry.clear()


func test_pin_and_ball_with_clear_air_below_them_do_not_load_the_pit() -> void:
	if solver == null:
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(36)
	var deck := hall.deck
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var point := BAND + Vector3.RIGHT * 0.36
	var ball := BowlingBall.create(16)
	hall.add_child(ball)
	var under_pin := deck.belts.reading(BAND, true).x
	var under_ball := deck.belts.reading(point, true).x
	pin.release_at(Transform3D(axis, BAND + Vector3.UP * (PinDeck.PIN_RADIUS_M + 0.010) - axis * MID), Pin.State.PIT)
	ball.global_position = point + Vector3.UP * (BowlingBall.RADIUS_M + 0.010)
	# Advance just the belt. Both bodies stay 10 mm above the pulley datum.
	for step: int in 30:
		deck.belts.step(DT)
	assert_almost_eq(deck.belts.reading(BAND, true).x, under_pin, 0.00002)
	assert_almost_eq(deck.belts.reading(point, true).x, under_ball, 0.00002)
	ComponentRegistry.clear()


## Cast against WORLD just above the target. This also catches a stale, flat
## copy of the imported collider sitting in front of the deflected surface.
func _hit(deck: PinDeck, p: Vector3, pit: bool) -> float:
	var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.004,
		p + Vector3.DOWN * 0.015, PhysicsLayers.WORLD)
	var hit := deck.get_world_3d().direct_space_state.intersect_ray(ray)
	var component := &"ball_return.transport_band" if pit else &"distributor.belt"
	assert_eq(ComponentRegistry.component_of(hit.get("collider")), ComponentRegistry.mounted_id(component, deck._number))
	if hit.is_empty():
		return -1.0
	assert_gt(hit.normal.y, 0.96)
	return p.y - hit.position.y


func test_rendered_cords_and_their_rails_clear_the_falling_pin() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	var deck := hall.deck
	# Query the visible triangles independently of the native collision
	# ribbons so a flat return run or a forgotten rail cannot go unnoticed.
	const VISUALS := 1 << 24
	for id: StringName in [&"distributor.belt", &"distributor.belt_rail"]:
		var part := deck._part(id) as MeshInstance3D
		var body := StaticBody3D.new()
		body.name = id
		body.collision_layer = VISUALS
		body.collision_mask = 0
		var collider := CollisionShape3D.new()
		# Without a window the belt keeps its imported mesh. Build the drawn one.
		var drawn: Mesh = part.mesh if id != &"distributor.belt" else deck.belts._feed_mesh.cords.profile(part, deck).build()
		collider.shape = drawn.create_trimesh_shape()
		body.add_child(collider)
		hall.add_child(body)
		body.global_transform = part.global_transform
	await wait_physics_frames(60)
	var falling: Array[Pin] = []
	for n: int in range(1, 11):
		falling.append(deck.next_pin(n))
	var deepest: Array[float] = []
	deepest.resize(10)
	deepest.fill(0.0)
	deck.receive_rack()
	for tick: int in 120:
		await get_tree().physics_frame
		for i: int in 10:
			for depth: float in Overlap.depths(falling[i], VISUALS, true).values():
				deepest[i] = maxf(deepest[i], depth)
		if deck.loaded_count() == 10:
			break
	assert_eq(deck.loaded_count(), 10)
	for n: int in range(1, 11):
		assert_lt(deepest[n - 1], Overlap.allowed(), "station %02d clears the drawn belts and rails as it falls" % n)
	ComponentRegistry.clear()


func test_loaded_collision_and_recovery_on_each_mounted_run() -> void:
	if solver == null:
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(36)
	var points: Array[Vector3] = [BAND, Vector3(CORD.x, CORD.y, -19.54876)]
	for run: int in range(1, 7):
		var ends := Layout.ends(run)
		points.append(_turn(run) if run > 4 else ends[0].lerp(ends[1], 0.4) + Vector3.RIGHT * Layout.GAP)
	# Apply known loads on alternate machines, then reverse them. The other
	# side of the hall must see only self weight at the unloaded stations.
	for parity: int in 2:
		for view: PinsetterView in hall.views:
			var deck := view.deck
			deck.set_physics_process(false)
			for tick: int in 40:
				if view.number % 2 == parity:
					for point: Vector3 in points:
						deck.belts.solver.deposit(point + Vector3.RIGHT * deck._center_x, point == BAND, 60.0, 0.0)
				deck.belts.step(DT)
		await wait_physics_frames(2)
		for view: PinsetterView in hall.views:
			var deck := view.deck
			for point: Vector3 in points:
				var p := point + Vector3.RIGHT * deck._center_x
				var pit := point == BAND
				var sag := deck.belts.reading(p, pit).x
				var measured := _hit(deck, p, pit)
				assert_almost_eq(measured, sag, 0.00005, "lane %d, %s" % [view.number, point])
				if view.number % 2 == parity:
					assert_gt(measured, 0.003)
				else:
					assert_lt(measured, 0.0022, "the adjacent lane and the unloaded lane recover independently")
			var between := BAND + Vector3(deck._center_x + 0.091, 0.0, -0.03)
			assert_almost_eq(_hit(deck, between, true), deck.belts.reading(between, true).x, 0.00005)
			var tangent := Vector3(deck._center_x, BAND.y, -19.28534)
			assert_almost_eq(_hit(deck, tangent, true), 0.0, 0.00005)
			var gap := CORD + Vector3.RIGHT * (deck._center_x + Layout.GAP)
			var ray := PhysicsRayQueryParameters3D.create(gap + Vector3.UP * 0.001,
				gap + Vector3.DOWN * 0.005, PhysicsLayers.WORLD)
			assert_true(deck.get_world_3d().direct_space_state.intersect_ray(ray).is_empty(), "gap between cords")
	for view: PinsetterView in hall.views:
		view.deck.belts.reset()
	await wait_physics_frames(1)
	for view: PinsetterView in hall.views:
		var deck := view.deck
		for point: Vector3 in points:
			assert_almost_eq(_hit(deck, point + Vector3.RIGHT * deck._center_x, point == BAND), 0.0, 0.00005)
	ComponentRegistry.clear()


func test_free_pin_and_sphere_follow_the_loaded_sheet() -> void:
	if solver == null:
		return
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	var hall := BowlingLane.new()
	add_child_autofree(hall)
	await wait_physics_frames(25)
	var deck := hall.deck
	deck.set_physics_process(false)
	var pin := deck.pins[0]
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var slot := deck._band_slot(4)
	pin.spot = 0
	pin.release_at(Transform3D(axis, slot - axis * MID), Pin.State.PIT)
	# Keep a real dynamic ball in the pit without the automatic door guide.
	var ball := BowlingBall.create(16)
	hall.add_child(ball)
	hall.ball_return.set_physics_process(false)
	ball.global_position = BAND + Vector3(0.36, BowlingBall.RADIUS_M + 0.01, 0.0)
	ball.axis_lock_linear_x = true
	ball.axis_lock_linear_z = true
	for tick: int in 85:
		deck.belts.step(DT)
		await get_tree().physics_frame
	assert_false(pin.freeze)
	assert_has(pin.get_colliding_bodies(), deck.belts._sheet)
	assert_lt(pin.to_global(MID).z, slot.z - 0.15)
	var lowest := INF
	var down := Vector3.DOWN.slide(pin.global_basis.y).normalized()
	for ring: Vector2 in Pin.PROFILE:
		var foot := pin.to_global(Vector3.UP * ring.x) + down * ring.y
		var level := deck._band_y - deck.belts.reading(foot, true).x
		lowest = minf(lowest, foot.y - level)
	assert_almost_eq(lowest, 0.0, 0.002, "the free contour rests on the tilted loaded sheet")
	var bottom := ball.global_position.y - BowlingBall.RADIUS_M
	assert_lt(bottom, BAND.y - 0.003)
	assert_almost_eq(bottom, BAND.y - deck.belts.reading(ball.global_position, true).x, 0.0015)
	ComponentRegistry.clear()
