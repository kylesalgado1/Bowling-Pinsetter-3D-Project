extends RefCounted
## A mechanic turns the shoulders parallel to the confined route. The camera
## can still look around. Dimensions are gameplay assumptions in metres.
enum Mode { NORMAL, CATWALK, PAIRED }
const DEPTH: float = 0.30
## Elbows tucked in beside the shared drive. Keep full shoulder span,
## standing height, and the normal capsule outside the manual stance.
const TUCKED_DEPTH: float = 0.23
const SHOULDERS: float = 0.52
const SPEED: float = 1.05
const CROUCHED_SPEED: float = 0.75

## The two paths meet at right angles. Each intermediate shoulder orientation
## gets a clearance test before use. Camera yaw never enters the calculation.
const TURN_STEPS: int = 18
const TURN_TIME: float = 0.15
var mode: Mode = Mode.NORMAL
var turn: float = 0.0
## Remember crossing the throat. This lets the mechanic toggle at the
## landing and look around without winding up back in a normal stance.
var entered: bool = false
var _shapes: Dictionary = {}


## Rounded cross sections and a beveled sole, cached by height and turn step.
func shape_for(posture: Mode, height: float, step: int = -1) -> Shape3D:
	if step < 0:
		step = end_step(posture)
	# A mechanic already turned between the posts can lie on one side.
	# Unfolding there into the usual 40 cm crawl capsule would hit the
	# frame. Keep the existing low capsule on the lane and at the lip.
	var round_body: bool = posture == Mode.NORMAL or (height <= PlayerController.CRAWL_HEIGHT and posture == Mode.CATWALK)
	if round_body:
		step = -1
	var depth: float = TUCKED_DEPTH if posture == Mode.PAIRED else DEPTH
	var key: Vector3 = Vector3(step, height, depth)
	if _shapes.has(key):
		return _shapes[key]
	if height == PlayerController.SweepCrossing.HEIGHT:
		# Flatten the crawling profile over the sweep, with shoulders
		# aligned to the plank even when the mechanic looks around.
		var tucked := ConvexPolygonShape3D.new()
		var rings := PackedVector3Array()
		for row: int in range(-4, 5):
			var angle := row * PI / 8.0
			for column: int in 12:
				var theta := column * TAU / 12.0
				rings.append(Vector3(PlayerController.CRAWL_RADIUS * cos(angle) * cos(theta),
					height * 0.5 * sin(angle), height * 0.5 * cos(angle) * sin(theta)))
		tucked.margin = 0.002
		tucked.points = rings
		_shapes[key] = tucked
		return tucked
	if round_body:
		var capsule: CapsuleShape3D = CapsuleShape3D.new()
		capsule.radius = PlayerController.CRAWL_RADIUS if height <= PlayerController.CRAWL_HEIGHT else PlayerController.CAPSULE_RADIUS
		capsule.height = height
		_shapes[key] = capsule
		return capsule
	var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
	var points: PackedVector3Array = PackedVector3Array()
	var half: float = height * 0.5
	var facing: Basis = Basis(Vector3.UP, (PI * 0.5) * step / TURN_STEPS)
	for ring: Vector3 in [Vector3(depth / 2 - 0.013, -half, 0.17), Vector3(depth / 2, -half + 0.10, 0.21),
			Vector3(depth / 2, half - 0.28, SHOULDERS / 2), Vector3(0.11, half, 0.11)]:
		for i: int in 12:
			var angle: float = TAU * i / 12.0
			var pt: Vector3 = Vector3(ring.x * cos(angle), ring.y, ring.z * sin(angle))
			points.append(facing * pt)
	hull.margin = 0.002
	hull.points = points
	_shapes[key] = hull
	return hull


static func end_step(posture: Mode) -> int:
	return TURN_STEPS if posture == Mode.CATWALK else 0


## The landings are places to prepare for entry or turn back. The whole
## connected route, including its intersections, is a single confined area.
static func on_landing(deck: ServiceAisle.Catwalk, feet: Vector3) -> bool:
	if feet.y < deck.DECK_Y - 0.08:
		return false
	# Once the leading shoulder passes the first post the mechanic has
	# entered. Brushing the cabinet on the open landing is not an entry.
	if feet.z < deck.GALLERY_REAR_Z + ServiceAisle.Catwalk.Passage.LANDING_LENGTH - SHOULDERS * 0.5:
		return true
	# Only the end with the side steps has a landing. The opposite
	# overhang is still narrow when the player turns back toward lane 04.
	return feet.x < deck.ladder_x + deck.WIDTH


## Choose an axis from the actual tread footprint and world motion. The slot
## below its edge is also a confined space when approached from under the lane.
func desired(deck: ServiceAisle.Catwalk, feet: Vector3, motion: Vector3) -> Mode:
	var near_deck: bool = feet.y >= deck.DECK_Y - 0.08
	if feet.z < deck.GALLERY_REAR_Z - 0.1 or feet.z >= deck.mask_z:
		return Mode.NORMAL
	if feet.x < deck.ladder_x - DEPTH * 0.5 or feet.x > deck.right_x + deck.LANDING_INSET + DEPTH * 0.5:
		return Mode.NORMAL
	if not near_deck:
		if feet.z >= deck.FRONT_Z and deck.over_span(feet.x) and feet.y >= deck.floor_y - DEPTH:
			return Mode.CATWALK
		return Mode.NORMAL
	if feet.y > deck.DECK_Y + 0.08:
		return Mode.NORMAL
	for plate: ServiceAisle.Catwalk.Passage in deck.passages:
		if absf(feet.x - plate.center_x) > plate.width * 0.5:
			continue
		# On approach to a junction, start turning while both profiles fit.
		if feet.z < plate.front_z + DEPTH * 0.35 or (motion.z < -0.2 and absf(motion.z) > absf(motion.x)):
			return Mode.PAIRED
	if feet.z >= deck.REAR_Z:
		return Mode.CATWALK
	return Mode.NORMAL
