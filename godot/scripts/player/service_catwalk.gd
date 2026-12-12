extends StaticBody3D
## The original control-side span, now bolted to the side frames directly below the four
## Nexgen boxes. The narrow red planks at this position are moving sweep.board parts.
## Their raised position fits under the tread and their drop path stays unobstructed.
## The layout, mountings and access steps are gameplay_assumption.

const Passage = preload("res://scripts/player/maintenance_passage.gd")
## The continuous tread leaves a permanent slot for a turned body along
## the masking panel. The marking is a direction cue, never an entry trigger.
const WIDTH: float = 0.38
const GALLERY_REAR_Z: float = -20.50
const DROP_OFFSET: float = -0.30
const THICKNESS: float = 0.052
## The 0.548 m underside clears the parked sweep and its convex collision hull at this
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
## Shift the entire span toward lane four to keep the centre of the left aisle clear.
const END_OVERHANG: float = 0.70
const LATERAL_OFFSET: float = 0.125
const FALLBACK_FRAME: AABB = AABB(Vector3(-0.796, 0.52, -20.078), Vector3(1.592, 1.0, 2.73))

var mask_z: float
var passages: Array[Passage] = []
var ladder_x: float
var ladder_z: float
var right_x: float
var floor_y: float

var _red: StandardMaterial3D
var _steel: StandardMaterial3D
var _tread: ShaderMaterial


func build(aisle: ServiceAisle) -> void:
	collision_layer = PhysicsLayers.WORLD
	collision_mask = 0
	floor_y = aisle.floor_top_y
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	if frame.size == Vector3.ZERO:
		frame = FALLBACK_FRAME
	# The continuous deck is fixed to the building bays. Its brackets and
	# markings follow the individual machines inside those bays.
	var last: float = CenterBuilding.LANE_PITCH_M * CenterBuilding.NEIGHBOUR_LANES
	var left: float = frame.position.x - END_OVERHANG + LATERAL_OFFSET
	var right: float = last - frame.position.x + END_OVERHANG + LATERAL_OFFSET
	ladder_x = left
	ladder_z = FRONT_Z - WALK_INSET
	right_x = right - LANDING_INSET
	_red = ServiceAisle._material(Color("c4453f"), 0.5)
	_red.metallic = 0.4
	_steel = ServiceAisle._material(Color("40454a"), 0.55)
	_steel.metallic = 0.56
	_tread = ShaderMaterial.new()
	_tread.shader = preload("res://shaders/catwalk_tread.gdshader")
	_tread.set_shader_parameter(&"bounds", Vector4(left, REAR_Z, right, FRONT_Z))
	_tread.set_shader_parameter(&"width_m", WIDTH)
	_tread.set_shader_parameter(&"exit_z", RUNG_Z)

	_tread.set_shader_parameter(&"pair_pitch", CenterBuilding.PAIR_PITCH_M)
	_tread.set_shader_parameter(&"partner_spacing", CenterBuilding.PARTNER_SPACING_M)
	_tread.set_shader_parameter(&"arrow_offset", DROP_OFFSET)
	var mask: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	mask_z = mask.position.z if mask.size != Vector3.ZERO else CenterBuilding.FALLBACK_MASKING.position.z
	_deck(Rect2(left, REAR_Z, right - left, WIDTH))
	for lane: int in range(CenterBuilding.NEIGHBOUR_LANES + 1):
		var center: float = CenterBuilding.center_for_index(lane)
		_number(center, lane + 1)
	_ladder()


## The pinsetter is registered after the aisle. Use the actual paired
## assembly bounds once all four machines have been instantiated.
func build_passages() -> void:
	if not passages.is_empty():
		return
	# Only lane 01 is registered. Read each scenery frame in world space
	# as the two sides of a lane pair are no longer mirror images.
	var frames: Array[AABB] = [ComponentRegistry.world_aabb(&"pinsetter.assembly")]
	for neighbour: Node3D in CenterBuilding.find(get_tree()).neighbours:
		var mesh: MeshInstance3D = neighbour.find_child("pinsetter_assembly", true, false) as MeshInstance3D
		frames.append(mesh.global_transform * mesh.get_aabb())
	for frame: AABB in frames:
		_mount(frame.position.x + 0.02, frame.end.z)
		_mount(frame.end.x - 0.02, frame.end.z)
	for gap: int in range(1, frames.size()):
		var passage: Passage = Passage.new()
		passage.name = "MaintenancePassage%d" % gap
		add_child(passage)
		passage.build(gap, frames[gap - 1], frames[gap], GALLERY_REAR_Z, REAR_Z, DECK_Y, THICKNESS, _tread, _steel)
		passages.append(passage)


## Access follows the whole fixed lip. Actual hand and foot contacts decide
## reach around the panel supports and the gaps between lane centres.
func over_span(x: float) -> bool:
	return x >= ladder_x + LANDING_INSET and x <= right_x


## The two rungs at the left end face the flat section of the service aisle.
func at_ladder(feet: Vector3, forward: Vector3) -> bool:
	var gap: float = ladder_x - feet.x
	return absf(feet.z - RUNG_Z) <= WIDTH * 0.5 + 0.04 and absf(feet.y - floor_y) < 0.08 \
		and gap > 0.2 and gap <= 0.91 and forward.x > 0.6


func route_hint(feet: Vector3, forward: Vector3) -> String:
	if forward.z > 0.5 and absf(feet.y - DECK_Y) < 0.05 and feet.z >= REAR_Z and feet.z <= FRONT_Z + 0.12 and over_span(feet.x):
		return "Walk toward the blue panel or sidestep off the edge to descend"
	if absf(feet.y - DECK_Y) < 0.04 and absf(feet.z - RUNG_Z) < WIDTH * 0.55 \
			and feet.x < ladder_x + WIDTH and forward.x < -0.6:
		return "Walk over the arrows to drop to the aisle"
	return ""


func ladder_path(feet: Vector3) -> PackedVector3Array:
	var base: Vector3 = Vector3(ladder_x - 0.4, feet.y, RUNG_Z)
	var top: Vector3 = Vector3(base.x, DECK_Y + 0.02, RUNG_Z)
	return PackedVector3Array([feet, base, top, Vector3(ladder_x + LANDING_INSET, DECK_Y + 0.005, ladder_z)])


func _deck(area: Rect2) -> void:
	var center: Vector3 = Vector3(area.get_center().x, DECK_Y - THICKNESS * 0.5, area.get_center().y)
	var size: Vector3 = Vector3(area.size.x, THICKNESS, area.size.y)
	_box(center, size, _tread, true)


## Short brackets on the ends of the 40 mm frame tubes stay outside the moving sweep.
func _mount(x: float, frame_z: float) -> void:
	var underside: float = DECK_Y - THICKNESS
	var end: float = FRONT_Z - 0.025
	_box(Vector3(x, underside - 0.02, (frame_z + end) * 0.5), Vector3(0.04, 0.04, end - frame_z), _red, true)
	_box(Vector3(x, underside + 0.026, frame_z + 0.006), Vector3(0.046, 0.052, 0.012), _red, true)
	for dz: float in [0.05, WIDTH - 0.05]:
		_box(Vector3(x, DECK_Y, REAR_Z + dz), Vector3(0.021, 0.002, 0.021), _steel)


func _number(x: float, lane: int) -> void:
	var label: Label3D = Label3D.new()
	label.text = "%02d" % lane
	label.font_size = 72
	label.pixel_size = WIDTH * 0.32 / label.font_size
	label.outline_size = 0
	label.modulate = Color("ffe5c6")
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
	sign.modulate = Color("fff0ce")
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
		var box: BoxShape3D = BoxShape3D.new()
		box.size = size
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = box
		shape.transform = part.transform
		add_child(shape)
