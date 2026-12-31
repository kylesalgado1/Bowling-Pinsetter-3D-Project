extends RefCounted
## Steel frame of the pin table around its belt lanes. Every cross bar opens below a slot, and
## the brackets for shafts, rails and stations stand on the bars between two slots. The frame's
## place in the machine follows the operation manual (OSM 47-902735-000 pp. 1-13 and 5-27).
## Its sections are estimates.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const Turn := preload("res://scripts/bowling/distributor_turn.gd")
const Hardware := preload("res://scripts/bowling/belt_hardware.gd")
const STEEL := Color("5d6468")
const BLACK := Color("232627")
const LEFT_X := -0.580
const RIGHT_X := 0.620 # clear of the right outer lane
const BACK_Z := -19.4975
const FRONT_Z := -17.5375
const FLOOR := 0.835
const CHORD := 0.030
const BAR_AT := -0.170 # of a row's cross bar, behind the soles of that row
const SLOT_CLEAR := PinDeck.PIN_RADIUS_M + 0.006
const RAISED := 0.040 # piece of the second bar that leaves room to pull the pin out of holder 5
static var _frames := {}


static func mount(deck: PinDeck) -> void:
	var frame := deck._part(&"distributor.assembly") as MeshInstance3D
	if frame == null or deck.spots.size() != 11:
		return
	var body := frame.get_node("distributor_assembly__col") as StaticBody3D
	var key := frame.mesh.get_instance_id()
	if not _frames.has(key):
		var steel := Metal.new()
		var plates := Metal.new()
		steel.origin = frame.global_position - Vector3.RIGHT * deck._center_x
		plates.origin = steel.origin
		_ring(steel)
		_bars(steel, deck)
		_shafts(steel)
		for side: float in [-1.0, 1.0]:
			Turn.build(plates, side)
		Turn.divider(plates)
		_corners(plates)
		_frames[key] = [plates.finish(steel.finish(), 0.30, 0.42), steel.shapes, plates.shapes]
	frame.mesh = _frames[key][0]
	for surface: int in frame.get_surface_override_material_count():
		frame.set_surface_override_material(surface, null)
	for old: Node in body.get_children():
		if old is CollisionShape3D:
			old.free()
	var steel := Metal.new()
	steel.shapes = _frames[key][1]
	steel.mount(body)
	# The plates over which a pin slides have their own polished surface.
	var slick := StaticBody3D.new()
	slick.name = "GuidePlates"
	slick.collision_layer = body.collision_layer
	slick.collision_mask = body.collision_mask
	slick.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(body))
	var polish := PhysicsMaterial.new()
	polish.friction = 0.05
	polish.bounce = 0.5
	polish.absorbent = true
	slick.physics_material_override = polish
	frame.add_child(slick)
	var plates := Metal.new()
	plates.shapes = _frames[key][2]
	plates.mount(slick)


## Middle of the opening in the cross bar below this slot, level with the bar's lower face.
static func opening(deck: PinDeck, spot: int) -> Vector3:
	var column := deck.spots[spot].origin
	return Vector3((column.x + deck._center_x + Layout.slot_x(spot)) * 0.5, FLOOR, column.z + Layout.SOLE + BAR_AT)


static func _ring(steel: Metal) -> void:
	var middle := (BACK_Z + FRONT_Z) * 0.5
	var length := FRONT_Z - BACK_Z
	for x: float in [LEFT_X, RIGHT_X]:
		var side := signf(x)
		for y: float in [FLOOR, 1.015]:
			steel.box(Vector3(x, y + CHORD * 0.5, middle), Vector3(CHORD, CHORD, length), STEEL)
		for z: float in [-17.5525, Layout.OUTER_FRONT, -18.4100, -18.7600, -19.2350, BACK_Z + 0.015]:
			steel.box(Vector3(x, 0.940, z), Vector3(CHORD, 0.150, CHORD), STEEL)
		# Hangers on the rails of the machine's side frames.
		for at: Array in [[-17.6450, 0.024], [-19.1975, 0.040]]:
			steel.box(Vector3((x - side * 0.015 + side * 0.791) * 0.5, 0.820, at[0]),
				Vector3(0.791 - absf(x) + 0.015, 0.030, at[1]), STEEL)
			steel.bolt(Vector3(side * 0.745, FLOOR, at[0]), Vector3.UP, 0.007)
	for z: float in [FRONT_Z - 0.015, -17.6375, -17.7475, Layout.INNER_FRONT, BACK_Z + 0.015]:
		steel.box(Vector3((LEFT_X + RIGHT_X) * 0.5, FLOOR + 0.0075, z), Vector3(RIGHT_X - LEFT_X, 0.015, CHORD), STEEL)


## One bar below each row of slots, with its supports for the belt rails.
static func _bars(steel: Metal, deck: PinDeck) -> void:
	for row: int in 4:
		var first := row * (row + 1) / 2 + 1
		var z := deck.spots[first].origin.z + Layout.SOLE + BAR_AT
		var gaps: Array[Vector2] = []
		for spot: int in range(first, first + row + 1):
			var column := deck.spots[spot].origin.x - deck._center_x
			var slot := Layout.slot_x(spot)
			gaps.append(Vector2(minf(column, slot) - SLOT_CLEAR, maxf(column, slot) + SLOT_CLEAR))
		gaps.sort()
		var start := LEFT_X
		gaps.append(Vector2(RIGHT_X, RIGHT_X))
		for gap: Vector2 in gaps:
			var up := RAISED if row == 1 and start > LEFT_X and gap.x < RIGHT_X else 0.0
			steel.box(Vector3((start + gap.x) * 0.5, FLOOR + 0.0075 + up, z), Vector3(gap.x - start, 0.015, CHORD), STEEL)
			start = gap.y
		_rail_posts(steel, z, RAISED if row == 1 else 0.0)
	_rail_posts(steel, BACK_Z + 0.015)


## A post between the two return cords of each lane carries the rails below the loaded cords.
static func _rail_posts(steel: Metal, z: float, raised := 0.0) -> void:
	for lane: int in 4:
		var foot := 0.850 + (raised if lane == 1 else 0.0)
		var drop := Layout.INNER_TOP - (Layout.OUTER_TOP if lane == 0 or lane == 3 else Layout.INNER_TOP)
		var top := 0.976 - drop
		steel.box(Vector3(Layout.LANES[lane], (foot + top) * 0.5, z), Vector3(0.018, top - foot, 0.012), STEEL)
		steel.box(Vector3(Layout.LANES[lane], top + 0.003, z), Vector3(0.066, 0.006, 0.020), STEEL)


static func _shafts(steel: Metal) -> void:
	var axle := Layout.INNER_TOP - Layout.INNER_R
	# Pillow blocks of the front and rear shafts on the side members.
	for at: Vector3 in [Vector3(LEFT_X + 0.0125, axle, -17.5775), Vector3(LEFT_X + 0.0125, axle, Layout.REAR_Z),
			Vector3(RIGHT_X - 0.0250, axle, Layout.REAR_Z)]:
		steel.box(at, Vector3(0.030, 0.050, 0.040), BLACK)
	steel.box(Vector3(0.5700, axle, -17.5775), Vector3(0.030, 0.050, 0.040), BLACK)
	steel.box(Vector3(0.5950, axle, -17.5775), Vector3(0.022, 0.020, 0.030), STEEL)
	# Carriers of the middle shaft.
	for x: float in [-0.1330, 0.2854]:
		steel.box(Vector3(x, 0.9025, Layout.INNER_FRONT), Vector3(0.005, 0.105, 0.045), BLACK)
		steel.rod(Vector3(x - 0.007, axle, Layout.INNER_FRONT), Vector3(x + 0.007, axle, Layout.INNER_FRONT), 0.021, BLACK, 18)
	# Stub shafts for the front wheels of the outer lanes.
	for lane: int in [0, 3]:
		var side := -1.0 if lane == 0 else 1.0
		var member := LEFT_X if lane == 0 else RIGHT_X
		var hub := Vector3(Layout.LANES[lane], Layout.OUTER_TOP - Layout.OUTER_R, Layout.OUTER_FRONT)
		var foot := hub
		foot.x = member - side * 0.015
		steel.rod(foot, hub - Vector3.RIGHT * side * 0.042, 0.0125, Hardware.STEEL, 18)
		steel.rod(hub - Vector3.RIGHT * side * 0.050, hub - Vector3.RIGHT * side * 0.038, 0.019, Hardware.STEEL, 18)
		steel.box(foot - Vector3.RIGHT * side * 0.006, Vector3(0.012, 0.055, 0.055), BLACK)
	# Upright carriers beside each diagonal, with the bearings of its two shafts.
	for side: float in [-1.0, 1.0]:
		var ends := Layout.ends(5 if side < 0.0 else 6)
		var along := ends[0].direction_to(ends[1])
		var across := along.cross(Vector3.UP)
		for face: float in [-1.0, 1.0]:
			var shift := across * (face * 0.050)
			steel.wall(ends[0] - along * 0.030 + shift, ends[1] + along * 0.030 + shift, 0.850, 0.993, BLACK)
			for end: Vector3 in ends:
				var bearing := end + Vector3.DOWN * Layout.TURN_R + shift
				steel.rod(bearing - across * 0.006, bearing + across * 0.006, 0.0165, STEEL, 16)
	# The two front wheels beside the shark run on stub axles.
	var idler := Vector3(Layout.LANES[1], axle, Layout.IDLER_Z)
	steel.rod(Vector3(-0.201, axle, Layout.IDLER_Z), idler + Vector3.RIGHT * 0.036, 0.005, Hardware.STEEL)
	steel.rod(Vector3(-0.201, axle, Layout.IDLER_Z), Vector3(-0.189, axle, Layout.IDLER_Z), 0.016, STEEL)
	# Bracket of the idler gear.
	steel.box(Vector3(0.0180, 0.8860, -17.6500), Vector3(0.006, 0.072, 0.034), STEEL)


## Flat plates between the turn and the side members.
static func _corners(plates: Metal) -> void:
	for side: float in [-1.0, 1.0]:
		var lane := Layout.LANES[1] if side < 0.0 else Layout.LANES[2]
		var edge := (LEFT_X + 0.015) if side < 0.0 else (RIGHT_X - 0.015)
		# The motor's belt comes down through the left front corner.
		var front := -0.488 if side < 0.0 else edge
		plates.plate(PackedVector3Array([Vector3(lane + side * 0.158, 0.998, -17.6556), Vector3(edge, 0.998, -17.6556),
			Vector3(edge, 0.998, -17.9900), Vector3(lane + side * 0.372, 0.998, -17.9900)]), 0.005, BLACK)
		plates.plate(PackedVector3Array([Vector3(lane + side * 0.168, 0.998, FRONT_Z), Vector3(front, 0.998, FRONT_Z),
			Vector3(front, 0.998, -17.6556), Vector3(lane + side * 0.168, 0.998, -17.6556)]), 0.005, BLACK)
	# Front apron below the plates.
	plates.box(Vector3(0.0762, 0.9900, Turn.FRONT + 0.002), Vector3(0.640, 0.038, 0.004), BLACK)
