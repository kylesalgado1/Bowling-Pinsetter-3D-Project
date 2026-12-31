extends GutTest
## The way of the pins through the steel of the pin table: along the belts past the other slots,
## and down through the frame into the holders. The steel beside each opening is solid, and
## everything solid can be seen.
const Pocket := preload("res://scripts/bowling/distributor_pocket.gd")
const Overlap := preload("res://tests/game/pin_overlap.gd")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const STEEL := PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT
const TOUCH_M := 0.003
const SWING_M := 0.006
const GRID_M := 0.002
var previous: StringName
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(3)
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true


func after_each() -> void:
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


func _hits(pin: Pin, pose: Transform3D, body: PhysicsBody3D) -> bool:
	var hull := pin.get_child(0) as CollisionShape3D
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = hull.shape
	query.transform = pose * hull.transform
	query.collision_mask = PhysicsLayers.WORLD
	for hit: Dictionary in pin.get_world_3d().direct_space_state.intersect_shape(query, 128):
		if hit.collider == body:
			return true
	return false


## Every part into which a pin has sunk deeper than Jolt leaves two solid bodies. A falling pin
## moves 11 mm in a step and grazes the open bow, so bows and flaps may take a little more.
func _measure(pin: Pin, sunk: Dictionary[NodePath, float]) -> void:
	var depths := Overlap.depths(pin, STEEL, true)
	for body: CollisionObject3D in depths:
		var most := SWING_M if body is RigidBody3D else TOUCH_M
		if not body is Pin and depths[body] > maxf(most, sunk.get(body.get_path(), 0.0)):
			sunk[body.get_path()] = depths[body]


func test_the_bar_below_each_row_opens_below_a_slot_and_is_solid_beside_it() -> void:
	for view: PinsetterView in hall.views:
		var deck := view.deck
		var frame := deck._part(&"distributor.assembly").get_node("distributor_assembly__col") as StaticBody3D
		for spot: int in range(1, 11):
			var pin := deck.next_pin(spot)
			var label := "lane %d slot %02d" % [deck._number, spot]
			var parked := pin.global_transform
			var target := deck._holders[spot].global_transform * deck._holder_offsets[spot]
			var hits := 0
			for step: int in 49:
				if _hits(pin, parked.interpolate_with(target, step / 48.0), frame):
					hits += 1
			assert_eq(hits, 0, label + " opens to its holder")
			var level := parked
			level.origin.y += deck.transfers.opening(spot).y - pin.to_global(Vector3.UP * Pocket.BELLY).y
			for side: float in [-1.0, 1.0]:
				var beside := level
				beside.origin.x = deck.transfers.opening(spot).x + side * PinDeck.SPOT_SPACING_M * 0.25
				assert_true(_hits(pin, beside, frame), label + " has steel beside it")


func test_a_rack_falls_from_the_slots_through_the_frame_without_sinking_into_steel() -> void:
	await wait_physics_frames(60)
	var bows: Dictionary[Pin, RefCounted] = {}
	for view: PinsetterView in hall.views:
		for spot: int in range(1, 11):
			bows[view.deck.next_pin(spot)] = view.deck.transfers._stations._bows[spot - 1]
		view.deck.receive_rack()
	assert_eq(bows.size(), 40)
	var opened := {}
	var sunk: Dictionary[NodePath, float] = {}
	for tick: int in 200:
		await get_tree().physics_frame
		for pin: Pin in bows:
			if not bows[pin].shut():
				opened[bows[pin]] = true
			if pin.state != Pin.State.HOLDER:
				_measure(pin, sunk)
	assert_eq(opened.size(), 40)
	assert_true(sunk.is_empty(), str(sunk))
	for pin: Pin in bows:
		assert_eq(pin.state, Pin.State.HOLDER)
		assert_true(bows[pin].shut(), "its spring has shut the bow again")


func test_a_pin_rides_to_the_last_slot_of_a_side_without_sinking_into_steel() -> void:
	var deck := hall.deck
	var riders: Array[Pin] = []
	for spot: int in [7, 10]:
		riders.append(TestPhysicsWorld.open_slot(deck, spot))
	await wait_physics_frames(60)
	for i: int in 2:
		TestPhysicsWorld.ride(deck, riders[i], 2 * i - 1)
	var sunk: Dictionary[NodePath, float] = {}
	for tick: int in 720:
		await get_tree().physics_frame
		for pin: Pin in riders:
			_measure(pin, sunk)
	assert_true(sunk.is_empty(), str(sunk))
	assert_same(deck.next_pin(7), riders[0])
	assert_same(deck.next_pin(10), riders[1])


## Kyle's rule for the pin table: nothing invisible may hold back or lead a pin. A solid part has
## its corners where the steel that is drawn has them. The cords are drawn rounder than they collide.
func test_every_solid_part_of_the_pin_table_can_be_seen() -> void:
	var seen := {}
	for node: Node in hall.find_children("*", "MeshInstance3D", true, false):
		var drawn := node as MeshInstance3D
		if drawn.mesh != null and drawn.is_visible_in_tree() and drawn.layers != 0 and _of_table(drawn):
			for corner: Vector3 in drawn.mesh.get_faces():
				seen[Vector3i((drawn.global_transform * corner / GRID_M).round())] = true
	var checked := 0
	var hidden := {}
	for node: Node in hall.find_children("*", "CollisionShape3D", true, false):
		var solid := node as CollisionShape3D
		var body := solid.get_parent() as PhysicsBody3D
		if body == null or body.collision_layer & STEEL == 0 or not _of_table(body):
			continue
		var corners := PackedVector3Array()
		if solid.shape is BoxShape3D:
			var half := (solid.shape as BoxShape3D).size * 0.5
			for i: int in 8:
				corners.append(half * Vector3(-1 if i & 1 else 1, -1 if i & 2 else 1, -1 if i & 4 else 1))
		elif solid.shape is ConvexPolygonShape3D:
			corners = (solid.shape as ConvexPolygonShape3D).points
		else:
			corners = (solid.shape as ConcavePolygonShape3D).get_faces()
		checked += 1
		for corner: Vector3 in corners:
			var at := Vector3i((solid.global_transform * corner / GRID_M).round())
			var near := false
			for i: int in 27:
				near = near or seen.has(at + Vector3i(i % 3 - 1, i / 3 % 3 - 1, i / 9 - 1))
			if not near:
				hidden[body.get_path()] = solid.global_transform * corner
	assert_gt(checked, 400)
	assert_true(hidden.is_empty(), str(hidden))


## Everything a pin can meet between the shark and the chutes, except the cords. The plates behind the
## shark belong to the shark. A part without a component counts when it stands over the lanes.
func _of_table(node: Node) -> bool:
	var id := String(ComponentRegistry.component_of(node))
	if id.is_empty():
		var at := hall.deck.to_local((node as Node3D).global_position)
		return at.y > 0.83 and at.y < 1.25 and at.z > -19.5 and at.z < -17.5
	if id == "shark.assembly":
		return node is MeshInstance3D or node.name == "shark_assembly__col"
	return id.begins_with("distributor.") and not id.begins_with("distributor.belt@") and id != "distributor.belt"
