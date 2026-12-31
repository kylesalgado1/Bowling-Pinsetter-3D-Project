extends RefCounted
## Housings of the ten pin stations beside the belt lanes. Each one holds the rod of its
## retaining bow, the stop for the arriving pin and the side plate behind it. Base first the
## sole meets the stop, head first the crown does. The pin lies in
## the open slot above the pinholder. Shapes and sizes are estimates.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const Pocket := preload("res://scripts/bowling/distributor_pocket.gd")
const BLACK := Color("1d1f20")
const WHITE := Color("d9d7cc")
const SHELF := 0.850 # upper face of the frame's cross bars
const SIDE := PinDeck.PIN_RADIUS_M + 0.006 # plate behind the pin, from the middle of the slot
const POST := 0.0775 # upright plate outside the bow's rod
const STOP_LOW := 0.955
const STOP_HIGH := 1.110
const NEAR := -0.042 # edge of the stop next to the belts
const HEAD_STOP := -0.391
const HEAD_LOW := 0.885 # a crown can dip below the sole of its pin
const LEVER := 0.101
const SHARED := 0.047 # outer edge of the stop of station 8
const POST_AHEAD := 0.012 # front post of an outer station, ahead of the sole
const CHEEK := 0.040
static var _parts := {}
var _bows: Array[Pocket] = []


func mount(deck: PinDeck) -> void:
	if deck._station_points.size() != 10:
		return
	for spot: int in range(1, 11):
		var station := deck._part(StringName("distributor.pin_station.%02d" % spot)) as MeshInstance3D
		var lever := deck._part(StringName("table.pin_release_lever.%02d" % spot))
		station.global_position.x = deck._center_x + Layout.slot_x(spot)
		# On the side of the belts, where the pins of the next row do not fall past it.
		deck.driver.mount_hinge(lever, Vector3(-Layout.SLOT_HAND[spot] * LEVER, lever.position.y, lever.position.z))
		_fit(deck, station, _housing.bind(deck, spot))
		_bows.append(Pocket.new(deck, spot))
		deck._station_points[spot - 1] = _bows[-1].center
	_fit(deck, deck._part(&"distributor.guide_tab") as MeshInstance3D, _tabs.bind(deck))
	_fit(deck, deck._part(&"distributor.pin_slider") as MeshInstance3D, _sliders.bind(deck))


func reset() -> void:
	for bow: Pocket in _bows:
		bow.reset()


func step(delta: float, jammed: Dictionary[int, bool]) -> void:
	for bow: Pocket in _bows:
		bow.step(delta, jammed.has(bow.spot))


## The four lanes share each mesh and its collision shapes.
static func _fit(deck: PinDeck, part: MeshInstance3D, build: Callable) -> void:
	var body := part.get_node(NodePath(String(part.name) + "__col")) as StaticBody3D
	var key := String(part.name)
	if not _parts.has(key):
		var metal := Metal.new()
		metal.origin = part.global_position - Vector3.RIGHT * deck._center_x
		build.call(metal)
		_parts[key] = [metal.finish(), metal.shapes]
	part.mesh = _parts[key][0]
	part.set_surface_override_material(0, null)
	for old: Node in body.get_children():
		if old is CollisionShape3D:
			old.free()
	var pieces := Metal.new()
	pieces.shapes = _parts[key][1]
	pieces.mount(body)
	var steel := PhysicsMaterial.new()
	steel.friction = 0.10
	steel.bounce = 0.5
	steel.absorbent = true
	body.physics_material_override = steel


## Middle of the slot at the sole of its pin, in the plan of the table.
static func _place(deck: PinDeck, spot: int) -> Vector3:
	return Vector3(Layout.slot_x(spot), -Layout.drop(spot), deck.spots[spot].origin.z + Layout.SOLE)


## An axis-aligned plate. x is measured from the slot, positive away from the belts.
static func _slab(metal: Metal, at: Vector3, hand: float, low: Vector3, high: Vector3, tint := BLACK) -> void:
	var middle := (low + high) * 0.5
	metal.box(at + Vector3(hand * middle.x, middle.y, middle.z), high - low, tint)


static func _sheet(metal: Metal, at: Vector3, hand: float, face: Array[Vector3], through: Vector3) -> void:
	var points := PackedVector3Array()
	for p: Vector3 in face:
		points.append(at + Vector3(hand * p.x, p.y, p.z))
	metal.panel(points, Vector3(hand * through.x, through.y, through.z), BLACK)


static func _housing(metal: Metal, deck: PinDeck, spot: int) -> void:
	var at := _place(deck, spot)
	var hand := float(Layout.SLOT_HAND[spot])
	var foot := SHELF - at.y
	var head := Layout.head_first(spot)
	var far := HEAD_STOP - 0.002 if head and spot != 4 else -0.250
	_slab(metal, at, hand, Vector3(POST - 0.002, foot, far), Vector3(POST + 0.002, foot + 0.034, 0.005))
	# Pins on their way into slots 4 and 10 pass close behind stations 2 and 6.
	var rear := -0.150 if spot in [2, 6] else -0.2435
	# The crown of the pin in slot 4 lies right beside the sole of the pin in slot 8. The stop
	# of station 8 is therefore fixed to the side plate of station 4, without a post of its own.
	var shared := spot == 8
	# Head first the bow holds the pin further back. Its rod reaches out behind the second post.
	for z: float in ([rear] if shared else [-0.010, -0.176 if head else rear]):
		_slab(metal, at, hand, Vector3(0.060, foot, z - 0.002), Vector3(POST + 0.002, 0.975, z + 0.002))
	var front := -0.050 if shared else -0.010
	_slab(metal, at, hand, Vector3(SIDE - 0.0015, 0.965, rear + 0.0015), Vector3(SIDE + 0.0015, 1.075, front))
	if shared:
		metal.wall(at + Vector3(hand * SIDE, 0.0, front), at + Vector3(hand * SHARED, 0.0, 0.0), at.y + 0.965, at.y + 1.075, BLACK, 0.003)
		_slab(metal, at, hand, Vector3(NEAR, STOP_LOW, 0.0), Vector3(SHARED, STOP_HIGH, 0.004))
		return
	if spot == 4:
		var next := _place(deck, 8)
		var bend := Vector3(at.x + hand * SIDE, 0.0, at.z - 0.208)
		var plate := Vector3(next.x + Layout.SLOT_HAND[8] * SHARED, 0.0, next.z + 0.002)
		_slab(metal, at, hand, Vector3(SIDE - 0.0015, 0.965, next.z + 0.004 - at.z), Vector3(SIDE + 0.0015, 1.075, rear + 0.0015))
		metal.wall(bend, plate, at.y + STOP_LOW, at.y + 1.075, BLACK, 0.003)
	if not head:
		_slab(metal, at, hand, Vector3(NEAR, STOP_LOW, 0.0), Vector3(0.0685, STOP_HIGH, 0.004))
		_slab(metal, at, hand, Vector3(0.0685, foot, 0.0), Vector3(POST + 0.002, 1.020, 0.004))
		return
	_slab(metal, at, hand, Vector3(0.0685, foot, POST_AHEAD), Vector3(POST + 0.002, 0.975, POST_AHEAD + 0.004))
	# The stop reaches in beside the cords, just outside the bellies that ride past, and below
	# them, where a crown can dip under its lane.
	var face := HEAD_STOP - 0.002
	_sheet(metal, at, hand, [Vector3(NEAR, 1.048, face), Vector3(-0.072, 1.012, face),
		Vector3(-0.072, HEAD_LOW + 0.012, face), Vector3(NEAR, HEAD_LOW + 0.012, face)], Vector3(0.0, 0.0, 0.004))
	_slab(metal, at, hand, Vector3(-0.112, HEAD_LOW + 0.012, face), Vector3(-0.072, 0.960, HEAD_STOP + 0.002))
	if spot == 4:
		# The side plate of station 8 stands where this stop would go on.
		var edge := Layout.slot_x(8) + Layout.SLOT_HAND[8] * (SIDE + 0.0015) - at.x
		_slab(metal, at, hand, Vector3(NEAR, HEAD_LOW, HEAD_STOP - 0.002), Vector3(edge, STOP_HIGH, HEAD_STOP + 0.002))
		return
	_slab(metal, at, hand, Vector3(NEAR, HEAD_LOW, HEAD_STOP - 0.002), Vector3(0.0685, STOP_HIGH, HEAD_STOP + 0.002))
	_slab(metal, at, hand, Vector3(0.0685, foot, HEAD_STOP - 0.002), Vector3(POST + 0.002, 1.020, HEAD_STOP + 0.002))
	# The side plate bends in towards the stop, so that the crown cannot slide off along it.
	metal.wall(at + Vector3(hand * SIDE, 0.0, -0.2435), at + Vector3(hand * CHEEK, 0.0, HEAD_STOP), at.y + 0.935, at.y + 1.045, BLACK, 0.003)


## Bent upper edges of the side plates.
static func _tabs(metal: Metal, deck: PinDeck) -> void:
	for spot: int in range(1, 11):
		var at := _place(deck, spot)
		var hand := float(Layout.SLOT_HAND[spot])
		var top := PackedVector3Array()
		var rear := -0.125 if spot in [2, 6] else -0.200
		for p: Vector3 in [Vector3(SIDE, 1.075, -0.060), Vector3(SIDE, 1.075, rear),
				Vector3(SIDE + 0.010, 1.089, rear + 0.010), Vector3(SIDE + 0.010, 1.089, -0.070)]:
			top.append(at + Vector3(hand * p.x, p.y, p.z))
		metal.plate(top, 0.003, BLACK)


static func _sliders(metal: Metal, deck: PinDeck) -> void:
	for spot: int in range(1, 11):
		var at := _place(deck, spot)
		_slab(metal, at, float(Layout.SLOT_HAND[spot]), Vector3(POST + 0.002, SHELF - at.y + 0.006, -0.150),
			Vector3(POST + 0.008, SHELF - at.y + 0.026, -0.110), WHITE)
