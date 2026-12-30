class_name CenterLighting
extends Node3D
## Every light of the building: suspended fluorescent battens over the hall and the machine room,
## emergency fittings, and small lamps that follow the machines' own trouble lights.
##
## A row of battens is one rectangular area light as long as the row, so the falloff and the
## reflections on the lanes, the balls and the steel come from the size of the fitting itself. Low
## quality swaps those for a few plain lamps. GraphicsSettings chooses which set burns.
## The fittings and their brightness are gameplay_assumption. Nothing here reads or drives a machine
## except the trouble light's lit state, which only colours the air around it.

const GROUP: StringName = &"center_lighting"
const BATTEN_M: float = 2.44
const PITCH_M: float = 2.56
const WARM := Color("ffe2c0")
const COOL := Color("e9efff")
## [z, height, battens, colour, power, reach, tilt in degrees towards -z, casts shadows from this quality up]
const HALL_ROWS: Array[Array] = [
	[10.60, 3.86, 4, WARM, 11.0, 8.0, 0.0, 9],
	[6.10, 3.86, 4, WARM, 11.0, 8.0, 0.0, 3],
	[1.52, 3.86, 4, WARM, 12.0, 8.5, 0.0, 9],
	[-3.05, 3.86, 4, WARM, 12.0, 8.5, 0.0, 9],
	[-7.62, 3.86, 4, WARM, 12.0, 8.5, 0.0, 9],
	[-12.19, 3.86, 4, WARM, 12.0, 8.5, 0.0, 9],
	[-14.75, 4.02, 4, WARM, 9.0, 6.0, 38.0, 9],
]
const SHOP_ROWS: Array[Array] = [
	[-18.35, 3.96, 4, COOL, 11.0, 7.5, 0.0, 1],
	[-21.65, 3.80, 4, COOL, 12.0, 8.0, 0.0, 2],
	[-24.90, 3.80, 4, COOL, 12.0, 8.0, 0.0, 9],
]

var rows: Array[AreaLight3D] = []
var plain: Array[OmniLight3D] = []
var probes: Array[ReflectionProbe] = []
var emergency: Array[SpotLight3D] = []
var beacons: Array[OmniLight3D] = []
var overhead_on: bool = true
var _shadow_from: Array[int] = []
var _tubes: StandardMaterial3D = null
var _heads: StandardMaterial3D = null
var _area_lights: bool = true
var _middle_x: float = 3.0


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> CenterLighting:
	return tree.get_first_node_in_group(GROUP) as CenterLighting


func build(building: CenterBuilding) -> void:
	name = "CenterLighting"
	_middle_x = CenterBuilding.center_for_index(CenterBuilding.NEIGHBOUR_LANES) * 0.5
	_tubes = CenterBuilding.Finishes.luminous(Color.WHITE, 5.5)
	_tubes.vertex_color_use_as_albedo = true
	var places: Array[Transform3D] = []
	var tints: Array[Color] = []
	for row: Array in HALL_ROWS + SHOP_ROWS:
		_row(row, places, tints)
	_battens(places, tints)
	_probe("HallProbe", AABB(Vector3(building.left_x, -0.1, building.masking.end.z), Vector3(building.right_x - building.left_x, CenterBuilding.CEILING_Y + 0.1, 4.9 - building.masking.end.z)))
	_probe("ConcourseProbe", AABB(Vector3(building.left_x, -0.1, 4.0), Vector3(building.right_x - building.left_x, CenterBuilding.CEILING_Y + 0.1, building.front_z - 4.0)))
	_probe("ShopProbe", AABB(Vector3(building.machine_room_left_x, -0.5, building.rear_z), Vector3(building.right_x - building.machine_room_left_x, CenterBuilding.CEILING_Y + 0.5, building.masking.position.z - building.rear_z)))
	_emergency(building)


func _row(row: Array, places: Array[Transform3D], tints: Array[Color]) -> void:
	var count: int = row[2]
	var at := Vector3(_middle_x, row[1] as float, row[0] as float)
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(row[6] as float))
	for i: int in count:
		places.append(Transform3D(tilt, at + Vector3((float(i) - float(count - 1) * 0.5) * PITCH_M, 0.0, 0.0)))
		tints.append(row[3] as Color)
	var lamp := AreaLight3D.new()
	lamp.name = "Row%d" % rows.size()
	lamp.light_color = row[3] as Color
	lamp.light_energy = row[4] as float
	lamp.area_size = Vector2(float(count) * PITCH_M - 0.1, 0.22)
	lamp.area_range = row[5] as float
	lamp.light_specular = 1.0
	lamp.shadow_bias = 0.03
	lamp.shadow_blur = 1.4
	# The light leaves along the node's -z axis.
	lamp.transform = Transform3D(tilt * Basis(Vector3.RIGHT, -PI * 0.5), at - tilt.y * 0.06)
	add_child(lamp)
	rows.append(lamp)
	_shadow_from.append(row[7] as int)
	for side: float in [-0.5, 0.5]:
		var bulb := OmniLight3D.new()
		bulb.position = at + Vector3(side * float(count) * PITCH_M * 0.55, -0.45, 0.0)
		bulb.light_color = row[3] as Color
		bulb.light_energy = 1.7
		bulb.omni_range = 7.4
		bulb.light_specular = 0.3
		bulb.visible = false
		add_child(bulb)
		plain.append(bulb)


## One mesh for every batten: gear tray, two reflector wings, two tubes and the hangers.
func _battens(places: Array[Transform3D], tints: Array[Color]) -> void:
	var body := SurfaceTool.new()
	body.begin(Mesh.PRIMITIVE_TRIANGLES)
	_append(body, Vector3(BATTEN_M, 0.055, 0.075), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.028, 0.0)))
	for side: float in [-1.0, 1.0]:
		_append(body, Vector3(BATTEN_M, 0.004, 0.125), Transform3D(Basis(Vector3.RIGHT, side * 0.42), Vector3(0.0, 0.012, side * 0.092)))
		_append(body, Vector3(0.008, 0.62, 0.008), Transform3D(Basis.IDENTITY, Vector3(side * BATTEN_M * 0.36, 0.36, 0.0)))
		_append(body, Vector3(0.02, 0.05, 0.155), Transform3D(Basis.IDENTITY, Vector3(side * (BATTEN_M * 0.5 - 0.02), -0.012, 0.0)))
	var mesh: ArrayMesh = body.commit()
	mesh.surface_set_material(0, CenterBuilding.Surfaces.finish("enamel", Color("e6e2d8"), 0.0, 0.0, 0.18, 0.0))
	var glass := SurfaceTool.new()
	glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		var tube := CylinderMesh.new()
		tube.top_radius = 0.014
		tube.bottom_radius = 0.014
		tube.height = BATTEN_M - 0.07
		tube.radial_segments = 10
		tube.rings = 1
		glass.append_from(tube, 0, Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3(0.0, -0.022, side * 0.046)))
	glass.commit(mesh)
	mesh.surface_set_material(1, _tubes)
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = true
	many.mesh = mesh
	many.instance_count = places.size()
	for i: int in places.size():
		many.set_instance_transform(i, places[i])
		many.set_instance_color(i, tints[i])
	var fittings := MultiMeshInstance3D.new()
	fittings.name = "Battens"
	fittings.multimesh = many
	fittings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(fittings)


static func _append(tool: SurfaceTool, size: Vector3, at: Transform3D) -> void:
	var piece := BoxMesh.new()
	piece.size = size
	tool.append_from(piece, 0, at)


## Rendered once after the hall stands. Box projection keeps the room's own walls in the reflections.
func _probe(part: String, room: AABB) -> void:
	var probe := ReflectionProbe.new()
	probe.name = part
	probe.size = room.size
	probe.position = room.get_center()
	probe.origin_offset = Vector3(0.0, 1.7 - room.get_center().y, 0.0)
	probe.box_projection = true
	probe.interior = true
	probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.max_distance = room.size.length()
	probe.blend_distance = 0.6
	add_child(probe)
	probes.append(probe)


## Twin-head fittings that take over when the overhead rows are switched off.
func _emergency(building: CenterBuilding) -> void:
	_heads = CenterBuilding.Finishes.luminous(Color("fff3da"), 0.0)
	var case_finish: Material = CenterBuilding.Surfaces.finish("plastic", Color("d8d3c4"), 0.0, 0.0, 0.2, 0.2)
	var charged: StandardMaterial3D = CenterBuilding.Finishes.luminous(Color("35c46a"), 2.0)
	var places: Array[Transform3D] = [
		Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(building.left_x + 0.05, 2.75, -1.8)),
		Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(building.right_x - 0.05, 2.75, -9.0)),
		Transform3D(Basis(Vector3.UP, PI), Vector3(2.6, 2.75, building.front_z - 0.05)),
		Transform3D(Basis.IDENTITY, Vector3(1.4, 2.62, building.rear_z + 0.05)),
		Transform3D(Basis.IDENTITY, Vector3(6.4, 2.62, building.rear_z + 0.05)),
	]
	for place: Transform3D in places:
		var fitting := Node3D.new()
		fitting.name = "EmergencyLight"
		fitting.transform = place
		add_child(fitting)
		_solid(fitting, Vector3(0.0, 0.0, 0.0), Vector3(0.30, 0.13, 0.09), case_finish)
		_solid(fitting, Vector3(0.11, -0.035, 0.047), Vector3(0.012, 0.012, 0.006), charged)
		for side: float in [-1.0, 1.0]:
			var head := MeshInstance3D.new()
			var cup := CylinderMesh.new()
			cup.top_radius = 0.052
			cup.bottom_radius = 0.040
			cup.height = 0.05
			cup.radial_segments = 18
			cup.material = case_finish
			head.mesh = cup
			head.transform = Transform3D(Basis(Vector3.UP, side * 0.5) * Basis(Vector3.RIGHT, PI * 0.5 + 0.42), Vector3(side * 0.09, 0.115, 0.03))
			head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			fitting.add_child(head)
			var lens := MeshInstance3D.new()
			var disc := CylinderMesh.new()
			disc.top_radius = 0.045
			disc.bottom_radius = 0.045
			disc.height = 0.004
			disc.radial_segments = 18
			disc.material = _heads
			lens.mesh = disc
			lens.position = Vector3(0.0, 0.026, 0.0)
			lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			head.add_child(lens)
		var beam := SpotLight3D.new()
		beam.light_color = Color("fff0d2")
		beam.light_energy = 5.0
		beam.spot_range = 11.0
		beam.spot_angle = 58.0
		beam.spot_angle_attenuation = 0.8
		beam.visible = false
		beam.transform = Transform3D(Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, -0.5), Vector3(0.0, 0.12, 0.10))
		fitting.add_child(beam)
		emergency.append(beam)


static func _solid(parent: Node3D, at: Vector3, size: Vector3, finish: Material) -> void:
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.material = finish
	part.mesh = box
	part.position = at
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)


## The trouble light over each machine throws its own red onto the frame while it is lit.
func follow_beacons(at: Array[Vector3]) -> void:
	for place: Vector3 in at:
		var glow := OmniLight3D.new()
		glow.name = "TroubleGlow%d" % (beacons.size() + 1)
		glow.position = place
		glow.light_color = Color("ff2a18")
		glow.light_energy = 1.6
		glow.omni_range = 1.7
		glow.omni_attenuation = 1.4
		glow.visible = false
		add_child(glow)
		beacons.append(glow)


func set_beacon(lane_index: int, lit: bool) -> void:
	if lane_index < beacons.size() and beacons[lane_index].visible != lit:
		beacons[lane_index].visible = lit


## Off: only the emergency fittings, the machines' own lamps and the flashlight are left.
func set_overhead(on: bool) -> void:
	overhead_on = on
	_tubes.emission_energy_multiplier = 5.5 if on else 0.0
	_tubes.albedo_color = Color.WHITE if on else Color(0.55, 0.56, 0.55)
	_heads.emission_energy_multiplier = 0.0 if on else 7.0
	for beam: SpotLight3D in emergency:
		beam.visible = not on
	_burn()
	refresh_probes()


## `quality` is GraphicsSettings.Preset, 0 (low) to 3 (ultra).
func apply_quality(quality: int) -> void:
	_area_lights = quality > 0
	for i: int in rows.size():
		rows[i].shadow_enabled = quality >= _shadow_from[i]
	for probe: ReflectionProbe in probes:
		probe.enable_shadows = quality >= 2
	_burn()
	refresh_probes()


func refresh_probes() -> void:
	for probe: ReflectionProbe in probes:
		# Any change of a property makes a probe that updates once render again.
		probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
		probe.update_mode = ReflectionProbe.UPDATE_ONCE


func _burn() -> void:
	for lamp: AreaLight3D in rows:
		lamp.visible = overhead_on and _area_lights
	for bulb: OmniLight3D in plain:
		bulb.visible = overhead_on and not _area_lights
