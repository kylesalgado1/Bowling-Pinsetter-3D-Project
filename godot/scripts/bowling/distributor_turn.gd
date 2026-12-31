extends RefCounted
## Front corners of the pin table. A pin that passed every slot of its inner lane leaves the
## cords sole first, coasts over a folded plate and meets an oblique stop. The stop throws the
## sole inward, the head slides down the plate onto the diagonal cords, and these draw the pin
## out and back, head first, into the outer lane. Turn plates, pin guides and pin stops are
## listed in the parts manual (47-902712-000 p. 2J). Their shape here is an estimate.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const PLATE := Color("232627")
const WALL := Color("1a1c1d")
const LOW := 1.0000
const HIGH := 1.1350
const FRONT := -17.4150
const CENTER := 0.0762 # the divider stands midway between the two inner lanes
const CREST := 1.0205
const VALLEY := 1.0010
## Local plan of one corner: x outward from the inner lane, z as in the rig.
const DIVIDER := -0.148
const TOUCH := Vector3(0.026, 0.0, -17.53)
const STOP := deg_to_rad(30.0)
const LANE_WALL := 0.3048 + 0.064
const RAIL_END := -18.66
const DIVIDER_END := -17.950
const RIDGE := -0.030 # upper edge of the folded plate, beside the inner lane
const FOLD_Z := -17.830
const EAVE := Vector2(-0.040, -18.030) # rear end of the plate between the inner lane and the divider
const BED_END := -18.140 # rear edge of the plate between the inner lane and the diagonal
## Slopes towards the cords. A pin that comes to lie on a plate slides back on to them.
const FALL := 0.35
const BACK_FALL := 0.03
const RIDGE_FALL := 0.20
const BED_FALL := 0.07
## Bent-up edge, along the diagonal from its start, at this distance from its middle.
const FIN := Vector2(0.24, 0.44)
const FIN_OFF := 0.085
const FIN_TOP := 1.070


static func build(metal: Metal, side: float) -> void:
	var along := Layout.turn_direction(1.0)
	var out := Vector3(-along.z, 0.0, along.x)
	var start := Vector3(Layout.TURN_START.x, 0.0, Layout.TURN_START.y)
	# Oblique stop, from the outer corner to the divider.
	var inward := Vector3(-cos(STOP), 0.0, sin(STOP))
	var corner := TOUCH - inward * 0.05
	_wall(metal, side, corner, TOUCH + inward * ((TOUCH.x - DIVIDER) / cos(STOP)))
	# Outer wall, parallel to the diagonal cords and on along the outer lane.
	var head := start + out * 0.072 + along * 0.02
	var tail := start + out * 0.072 + along * 0.335
	var bend := Vector3(LANE_WALL, 0.0, Layout.OUTER_FRONT)
	_wall(metal, side, corner, head)
	_wall(metal, side, head, tail)
	_wall(metal, side, tail, bend)
	_wall(metal, side, bend, Vector3(LANE_WALL, 0.0, RAIL_END))
	# Front plate under the sole, cut along the cords.
	var cut := start - along * (Layout.TURN_R + 0.006)
	var inner := cut - out * (Layout.TURN_GAP + 0.008)
	var outer := cut + out * (Layout.TURN_GAP + 0.008)
	var height := func(x: float, z: float) -> Vector3:
		return Vector3(x, 1.009 + FALL * maxf(inner.x - x, 0.0) + BACK_FALL * (z - inner.z), z)
	_facet(metal, side, [height.call(DIVIDER, inner.z), height.call(inner.x, inner.z), height.call(inner.x, FRONT),
		height.call(DIVIDER, FRONT)])
	_facet(metal, side, [height.call(inner.x, inner.z), height.call(outer.x, outer.z), height.call(outer.x, FRONT),
		height.call(inner.x, FRONT)])
	_plate(metal, side, 1.009, [Vector2(outer.x, outer.z), Vector2(outer.x + 0.10, outer.z),
		Vector2(outer.x + 0.10, FRONT), Vector2(outer.x, FRONT)])
	# Lower plate beside the diagonal cords, for the head.
	var end := start + along * (Layout.TURN_LENGTH + 0.02) + out * (Layout.TURN_GAP + 0.009)
	_plate(metal, side, 0.998, [Vector2(outer.x, outer.z), Vector2(outer.x + 0.09, outer.z),
		Vector2(end.x + 0.09, end.z), Vector2(end.x, end.z)])
	# Folded turn plate. The belly crosses its crest, the head slides down to the cords.
	var fold := inner + along * ((FOLD_Z - inner.z) / along.z)
	_facet(metal, side, [Vector3(RIDGE, CREST, FOLD_Z), Vector3(fold.x, VALLEY, FOLD_Z), Vector3(RIDGE, CREST, inner.z)])
	_facet(metal, side, [Vector3(RIDGE, CREST, inner.z), Vector3(fold.x, VALLEY, FOLD_Z), Vector3(inner.x, VALLEY, inner.z)])
	var brow := CREST + RIDGE_FALL * (RIDGE - DIVIDER)
	_facet(metal, side, [Vector3(DIVIDER, brow, FOLD_Z), Vector3(RIDGE, CREST, FOLD_Z), Vector3(RIDGE, CREST, inner.z),
		Vector3(DIVIDER, brow, inner.z)])
	# On to the rear beside the inner lane, so that no pin drops between lane and divider.
	var eave := CREST + RIDGE_FALL * (RIDGE - EAVE.x)
	_facet(metal, side, [Vector3(DIVIDER - 0.004, brow, EAVE.y), Vector3(EAVE.x, eave, EAVE.y), Vector3(EAVE.x, eave, FOLD_Z),
		Vector3(DIVIDER - 0.004, brow, FOLD_Z)])
	# The plate between the inner lane and the diagonal. Its bent-up edge keeps the bellies on the diagonal.
	var back := start + along * (Layout.TURN_LENGTH + 0.02) - out * (Layout.TURN_GAP + 0.009)
	var bed := func(x: float, z: float) -> Vector3:
		return Vector3(x, VALLEY + BED_FALL * maxf((inner - Vector3(x, 0.0, z)).dot(out), 0.0), z)
	_facet(metal, side, [bed.call(fold.x, FOLD_Z), bed.call(back.x, back.z), bed.call(0.250, BED_END), bed.call(0.048, BED_END),
		bed.call(0.036, FOLD_Z)])
	var foot := start - out * FIN_OFF
	var from := foot + along * FIN.x
	var to := foot + along * FIN.y
	metal.panel(PackedVector3Array([_at(side, Vector3(from.x, 1.002, from.z)), _at(side, Vector3(to.x, 1.002, to.z)),
		_at(side, Vector3(to.x, FIN_TOP, to.z) - along * 0.02), _at(side, Vector3(from.x, FIN_TOP, from.z) + along * 0.045)]),
		Vector3(side * out.x, 0.0, out.z) * 0.003, PLATE)
	# Lead-in between the two cords of the inner lane.
	var ridge := lerpf(CREST, VALLEY, -RIDGE / (fold.x - RIDGE)) - 0.0005
	_facet(metal, side, [Vector3(-0.015, 1.003, FOLD_Z - 0.12), Vector3(0.015, 1.003, FOLD_Z - 0.12),
		Vector3(0.015, ridge, FOLD_Z), Vector3(-0.015, ridge, FOLD_Z)])


static func divider(metal: Metal) -> void:
	metal.wall(Vector3(CENTER, 0.0, DIVIDER_END), Vector3(CENTER, 0.0, FRONT - 0.012), LOW, HIGH, WALL, 0.0128)


static func _at(side: float, p: Vector3) -> Vector3:
	return Vector3((Layout.LANES[1] if side < 0.0 else Layout.LANES[2]) + side * p.x, p.y, p.z)


static func _wall(metal: Metal, side: float, p: Vector3, q: Vector3) -> void:
	metal.wall(_at(side, p), _at(side, q), LOW, HIGH, WALL)


static func _plate(metal: Metal, side: float, y: float, outline: Array[Vector2]) -> void:
	var top := PackedVector3Array()
	for p: Vector2 in outline:
		top.append(_at(side, Vector3(p.x, y, p.y)))
	metal.plate(top, 0.006, PLATE)


static func _facet(metal: Metal, side: float, outline: Array[Vector3]) -> void:
	var top := PackedVector3Array()
	for p: Vector3 in outline:
		top.append(_at(side, p))
	metal.plate(top, 0.004, PLATE)
