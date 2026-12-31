extends RefCounted
## Plan of the pin table. Four straight belt lanes run between the columns of pins. The two
## inner lanes carry the pins forward, base first. At the front a short pair of belts turns each
## pin that found no slot out and back onto an outer lane, which carries it past its own slots
## to the overflow chute. The manual names the lanes, crossovers, stations and chutes
## (OSM 47-902735-000 pp. 1-13 to 1-16), and these pages give no measurements, so every number is
## an estimate. The belts do not have the lengths printed on p. 8-7. x is measured from the lane
## centre, y and z in the rig.
const INNER_TOP := PinDeck.BELT_TOP
const OUTER_TOP := 1.002 # a step down, so that a turning pin settles between the cords
const TURN_TOP := 1.004
const LANES: Array[float] = [-0.3810, -0.0762, 0.2286, 0.5334]
const IDLER_Z := -19.6500 # the left inner lane starts beside the shark
const REAR_Z := -19.4175
const INNER_FRONT := -17.8600
const OUTER_FRONT := -18.0900
const TURN_START := Vector2(0.066, -17.7000) # outward of the inner lane, z
const TURN_LENGTH := 0.345
const TURN_ANGLE := deg_to_rad(33.0)
## Outside radius of the loops over their wheels, and half the space between two cords.
const INNER_R := 0.078
const OUTER_R := 0.067
const TURN_R := 0.030
const GAP := 0.025
const TURN_GAP := 0.018
const CORD_R := 0.006
## The two spots of each lane pair hang beside the belts. A pin in its slot lies with the axis
## this far from the middle of the lane, below the pins that ride past.
const SLOT := 0.108
const SOLE := 0.17453 # sole of a pin in the slot, ahead of its spot on the deck
const SLOT_LANE: Array[int] = [0, 1, 1, 2, 0, 1, 2, 0, 1, 2, 3]
const SLOT_HAND: Array[int] = [0, 1, -1, -1, 1, 1, 1, -1, -1, -1, -1]
## Slots in the order in which the pins of each side pass them.
const LEFT: Array[int] = [8, 5, 2, 1, 4, 7]
const RIGHT: Array[int] = [9, 6, 3, 10]


## Runs 1 to 6 as in GsBelt: left inner, right inner, left outer, right outer, left turn, right turn.
## Both ends on the loaded side, in the direction of travel.
static func ends(run: int) -> PackedVector3Array:
	var y := top(run)
	match run:
		1: return PackedVector3Array([Vector3(LANES[1], y, IDLER_Z), Vector3(LANES[1], y, INNER_FRONT)])
		2: return PackedVector3Array([Vector3(LANES[2], y, REAR_Z), Vector3(LANES[2], y, INNER_FRONT)])
		3: return PackedVector3Array([Vector3(LANES[0], y, OUTER_FRONT), Vector3(LANES[0], y, REAR_Z)])
		4: return PackedVector3Array([Vector3(LANES[3], y, OUTER_FRONT), Vector3(LANES[3], y, REAR_Z)])
	var side := -1.0 if run == 5 else 1.0
	var start := Vector3((LANES[1] if run == 5 else LANES[2]) + side * TURN_START.x, y, TURN_START.y)
	return PackedVector3Array([start, start + turn_direction(side) * TURN_LENGTH])


static func turn_direction(side: float) -> Vector3:
	return Vector3(side * sin(TURN_ANGLE), 0.0, -cos(TURN_ANGLE))


static func top(run: int) -> float:
	return INNER_TOP if run < 3 else (OUTER_TOP if run < 5 else TURN_TOP)


static func radius(run: int) -> float:
	return INNER_R if run < 3 else (OUTER_R if run < 5 else TURN_R)


static func gap(run: int) -> float:
	return GAP if run < 5 else TURN_GAP


## Height of the cords under a point of the table.
static func height(x: float, z: float) -> float:
	if z < OUTER_FRONT + OUTER_R and (x < (LANES[0] + LANES[1]) * 0.5 or x > (LANES[2] + LANES[3]) * 0.5):
		return OUTER_TOP
	return INNER_TOP if z < INNER_FRONT else TURN_TOP


static func head_first(spot: int) -> bool:
	return SLOT_LANE[spot] == 0 or SLOT_LANE[spot] == 3


static func lane_x(spot: int) -> float:
	return LANES[SLOT_LANE[spot]]


static func slot_x(spot: int) -> float:
	return lane_x(spot) + SLOT_HAND[spot] * SLOT


## How far the hardware of a slot sits below that of an inner lane.
static func drop(spot: int) -> float:
	return INNER_TOP - OUTER_TOP if head_first(spot) else 0.0
