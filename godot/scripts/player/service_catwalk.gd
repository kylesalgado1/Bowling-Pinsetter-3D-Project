extends StaticBody3D
## GS-X standing platforms (OSM Safety pp. 10–11, OM pp. 31–32). Each pair
## has a rear ladder and a narrow tread on the shared accelerator. A bridge
## joins the front platforms across the division. Layout and brackets are
## gameplay approximations unless specified below.

const Passage = preload("res://scripts/player/maintenance_passage.gd")
## The continuous tread leaves a permanent slot for a turned body along
## the masking panel. The marking is a direction cue, never an entry trigger.
const WIDTH: float = 0.38
const GALLERY_REAR_Z: float = -20.50
const DROP_OFFSET: float = -0.30
const THICKNESS: float = 0.052
## The 0.548 m underside clears the parked sweep at this
## setback. The 0.605 m transformer bottom remains above the walking surface.
const DECK_Y: float = 0.60
const REAR_Z: float = -17.232
const FRONT_Z: float = REAR_Z + WIDTH
## Keep both rung shoes inside the tread footprint. The final step angles
## toward the clear walking line in front of the electrical connections.
const RUNG_Z: float = REAR_Z + WIDTH * 0.5
const SHOE_DEPTH: float = 0.060
const LADDER_HALF_WIDTH: float = (WIDTH - SHOE_DEPTH) * 0.5
const WALK_INSET: float = 0.08
const LANDING_INSET: float = 0.26
const LADDER_DURATION_S: float = 0.58
## Parts catalog 47-902712-000 pp. 50N–51N, item 3, paired walkway
## 47-085943-001. The short aisle access extension is a game addition.
const PAIR_LENGTH: float = 3.380
const AISLE_EXTENSION: float = 0.61

var mask_z: float
var passages: Array[Passage] = []
var ladder_x: float
var ladder_z: float
var right_x: float
var floor_y: float

var _red: Material
var _steel: Material
var _tread: ShaderMaterial


func build(aisle: ServiceAisle) -> void:
	collision_layer = PhysicsLayers.WORLD
	collision_mask = 0
	floor_y = aisle.floor_top_y
	var left: float = _pair_midpoint(1) - PAIR_LENGTH * 0.5 - AISLE_EXTENSION
	var right: float = _pair_midpoint(CenterBuilding.NEIGHBOUR_LANES) + PAIR_LENGTH * 0.5
	ladder_x = left
	ladder_z = FRONT_Z - WALK_INSET
	right_x = right - LANDING_INSET
	const Surfaces = CenterBuilding.Surfaces
	_red = Surfaces.part("painted_steel")
	_steel = Surfaces.part("catwalk_steel")
	_tread = ShaderMaterial.new()
	_tread.shader = preload("res://shaders/catwalk_tread.gdshader")
	for map: String in ["albedo", "normal", "orm"]:
		_tread.set_shader_parameter(map + "_map", load(Surfaces.FOLDER + "chequer_%s.%s" % [map, "webp" if map == "albedo" else "jpg"]))
	_tread.set_shader_parameter(&"wear_map", load(Surfaces.FOLDER + "wear.webp"))
	_tread.set_shader_parameter(&"tile_m", Surfaces.TILE_M["chequer"])
	_tread.set_shader_parameter(&"rim", Surfaces.OXBLOOD)
	_tread.set_shader_parameter(&"mark", Surfaces.BONE)
	_tread.set_shader_parameter(&"hazard", Surfaces.HAZARD)
	_tread.set_shader_parameter(&"ink", Surfaces.CHARCOAL)
	_tread.set_shader_parameter(&"bounds", Vector4(left, REAR_Z, right, FRONT_Z))
	_tread.set_shader_parameter(&"width_m", WIDTH)
	_tread.set_shader_parameter(&"exit_z", RUNG_Z)

	_tread.set_shader_parameter(&"pair_pitch", CenterBuilding.PAIR_PITCH_M)
	_tread.set_shader_parameter(&"partner_spacing", CenterBuilding.PARTNER_SPACING_M)
	_tread.set_shader_parameter(&"arrow_offset", DROP_OFFSET)
	var mask: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	mask_z = mask.position.z if mask.size != Vector3.ZERO else CenterBuilding.FALLBACK_MASKING.position.z
	_deck(left, right)
	for lane: int in range(CenterBuilding.NEIGHBOUR_LANES + 1):
		var center: float = CenterBuilding.center_for_index(lane)
		_number(center, lane + 1)
	_ladder()


static func _pair_midpoint(odd_number: int) -> float:
	return (CenterBuilding.center_for_index(odd_number - 1) + CenterBuilding.center_for_index(odd_number)) * 0.5


func passage_for_gap(gap: int) -> Passage:
	for plate: Passage in passages:
		if plate.gap == gap:
			return plate
	return null


## The pinsetter is registered after the aisle. Use the actual paired
## assembly bounds once all four machines have been instantiated.
func build_passages() -> void:
	if not passages.is_empty():
		return
	# Fit against the live frame faces, independently of lane numbering.
	var frames: Array[AABB] = [ComponentRegistry.world_aabb(&"pinsetter.assembly")]
	for neighbour: Node3D in CenterBuilding.find(get_tree()).neighbours:
		var mesh: MeshInstance3D = neighbour.find_child("pinsetter_assembly", true, false) as MeshInstance3D
		frames.append(mesh.global_transform * mesh.get_aabb())
	for frame: AABB in frames:
		_mount(frame.position.x + 0.02, frame.end.z)
		_mount(frame.end.x - 0.02, frame.end.z)
	for gap: int in range(1, frames.size()):
		if not CenterBuilding.shares_accelerator(gap):
			_division(frames[gap - 1], frames[gap])
			continue
		var passage: Passage = Passage.new()
		passage.name = "MaintenancePassage%d" % gap
		add_child(passage)
		passage.build(gap, frames[gap - 1], frames[gap], GALLERY_REAR_Z, REAR_Z, DECK_Y, THICKNESS, _tread, _steel)
		passages.append(passage)


## The division between pairs has no ladder or accelerator. A metal cap
## closes the seam. The upright guard sits at its centre, between the wire
## routes on both machines (OM pp. 12, 28, division guards).
func _division(left: AABB, right: AABB) -> void:
	var x: float = (left.end.x + right.position.x) * 0.5
	var width: float = right.position.x - left.end.x
	var rear: float = maxf(left.position.z, right.position.z)
	var front: float = minf(left.end.z, right.end.z)
	var mid_z: float = (front + rear) * 0.5
	var length: float = front - rear
	var top: float = minf(left.end.y, right.end.y) + 0.30
	_box(Vector3(x, DECK_Y - THICKNESS * 0.5, (rear + REAR_Z) * 0.5),
		Vector3(width, THICKNESS, REAR_Z - rear), _steel, true)
	var guard: Material = CenterBuilding.Surfaces.part("bracket_grey")
	_box(Vector3(x, (DECK_Y + top) * 0.5, mid_z), Vector3(0.004, top - DECK_Y, length), guard, true)
	for z: float in [rear + 0.015, mid_z, front - 0.015]:
		_box(Vector3(x, (DECK_Y + top) * 0.5, z), Vector3(0.028, top - DECK_Y, 0.030), _steel, true)
	_box(Vector3(x, top + 0.012, mid_z), Vector3(0.032, 0.024, length), _steel, true)


## Access follows the whole fixed lip. Actual hand and foot contacts decide
## reach around the panel supports and the gaps between lane centres.
func over_span(x: float) -> bool:
	return x >= ladder_x + LANDING_INSET and x <= right_x


## The two rungs at the left end face the flat section of the service aisle.
func at_ladder(feet: Vector3, forward: Vector3) -> bool:
	var gap: float = ladder_x - feet.x
	return absf(feet.z - RUNG_Z) <= WIDTH * 0.5 + 0.04 and absf(feet.y - floor_y) < 0.08 \
		and gap > 0.2 and gap <= 0.91 and forward.x > 0.6


func at_front_edge(feet: Vector3) -> bool:
	if absf(feet.y - DECK_Y) >= 0.05 or feet.z < REAR_Z or feet.z > FRONT_Z + 0.12:
		return false
	# The side steps and the passage entrances above the accelerators
	# keep their own movement prompts. Descend over a lane.
	if feet.x < ladder_x + WIDTH or not over_span(feet.x):
		return false
	for plate: Passage in passages:
		if absf(feet.x - plate.center_x) <= plate.width * 0.5:
			return false
	return true


func route_hint(feet: Vector3, forward: Vector3) -> String:
	if forward.z > 0.5 and at_front_edge(feet):
		return "Walk toward the blue panel or sidestep off the edge to descend"
	if absf(feet.y - DECK_Y) < 0.04 and absf(feet.z - RUNG_Z) < WIDTH * 0.55 \
			and feet.x < ladder_x + WIDTH and forward.x < -0.6:
		return "Walk over the arrows to drop to the aisle"
	return ""


func ladder_path(feet: Vector3) -> PackedVector3Array:
	var base: Vector3 = Vector3(ladder_x - 0.4, feet.y, RUNG_Z)
	var top: Vector3 = Vector3(base.x, DECK_Y + 0.02, RUNG_Z)
	return PackedVector3Array([feet, base, top, Vector3(ladder_x + LANDING_INSET, DECK_Y + 0.005, ladder_z)])


## Separate visible lengths on one collision plane, so a shoulder turn
## over a joint never catches a coplanar edge.
func _deck(left: float, right: float) -> void:
	var y: float = DECK_Y - THICKNESS * 0.5
	var previous: float = left
	for gap: int in range(1, CenterBuilding.NEIGHBOUR_LANES + 1, 2):
		var x: float = _pair_midpoint(gap)
		var start: float = x - PAIR_LENGTH * 0.5
		_box(Vector3((previous + start) * 0.5, y, RUNG_Z), Vector3(start - previous, THICKNESS, WIDTH),
			_tread if gap == 1 else _steel)
		_box(Vector3(x, y, RUNG_Z), Vector3(PAIR_LENGTH, THICKNESS, WIDTH), _tread)
		previous = x + PAIR_LENGTH * 0.5
	_collider(Vector3((left + right) * 0.5, y, RUNG_Z), Vector3(right - left, THICKNESS, WIDTH))


## Short brackets on the ends of the 40 mm frame tubes stay outside the moving sweep.
func _mount(x: float, frame_z: float) -> void:
	var underside: float = DECK_Y - THICKNESS
	var end: float = FRONT_Z - 0.025
	# The last frame projects just beyond the end of the catalog walkway.
	# Use a bent flange so both bolt heads always seat inside the tread.
	var axis: float = minf(x, right_x + LANDING_INSET - 0.024)
	_box(Vector3(axis, underside - 0.02, (frame_z + end) * 0.5), Vector3(0.04, 0.04, end - frame_z), _red, true)
	_box(Vector3((axis + x) * 0.5, underside + 0.026, frame_z + 0.006), Vector3(0.04 + x - axis, 0.052, 0.012), _red, true)
	for dz: float in [0.05, WIDTH - 0.05]:
		_box(Vector3(axis, DECK_Y, REAR_Z + dz), Vector3(0.021, 0.002, 0.021), _steel)


func _number(x: float, lane: int) -> void:
	var label: Label3D = Label3D.new()
	label.text = "%02d" % lane
	label.font_size = 72
	label.pixel_size = WIDTH * 0.32 / label.font_size
	label.outline_size = 0
	label.modulate = CenterBuilding.Surfaces.BONE
	label.font = CenterFitout.STENCIL_FACE
	label.position = Vector3(x - DROP_OFFSET, DECK_Y + 0.001, RUNG_Z)
	label.rotation.x = -PI * 0.5
	add_child(label)


func _ladder() -> void:
	var x: float = ladder_x - 0.025
	var rise: float = DECK_Y - floor_y
	for side: float in [-1.0, 1.0]:
		var z: float = RUNG_Z + side * LADDER_HALF_WIDTH
		_box(Vector3(x, floor_y + rise * 0.5, z), Vector3(0.05, rise, 0.045), _red, true)
		_box(Vector3(x, floor_y + 0.014, z), Vector3(0.067, 0.028, SHOE_DEPTH), _steel)
	for offset: float in [0.27, 0.0]:
		var y: float = DECK_Y - offset - 0.018
		_box(Vector3(x, y, RUNG_Z), Vector3(0.05, 0.036, LADDER_HALF_WIDTH * 2.0), _red, true)
		_box(Vector3(x, y + 0.017, RUNG_Z), Vector3(0.042, 0.003, 2.0 * LADDER_HALF_WIDTH - 0.05), _steel)
	var sign: Label3D = Label3D.new()
	sign.text = "↑   CATWALK"
	sign.font_size = 48
	sign.pixel_size = 0.00090
	sign.outline_size = 0
	sign.modulate = CenterBuilding.Surfaces.BONE
	sign.font = CenterFitout.BOLD_FACE
	sign.position = Vector3(x - 0.035, DECK_Y - 0.15, RUNG_Z)
	sign.rotation.y = -PI * 0.5
	add_child(sign)
	_box(sign.position + Vector3.RIGHT * 0.011, Vector3(0.02, 0.11, 2.0 * LADDER_HALF_WIDTH - 0.04), _red, true)


func _box(at: Vector3, size: Vector3, material: Material, solid: bool = false) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var part: MeshInstance3D = MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	add_child(part)
	if solid:
		_collider(at, size)


func _collider(at: Vector3, size: Vector3) -> void:
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.shape = box
	shape.position = at
	add_child(shape)
