extends StaticBody3D
## A single level plate spans each frame gap from the rear ladder to the
## front catwalk. The underside clears the shared accelerator housing by
## 30 mm and leaves the rear service mouth open below the landing.

const FRAME_JOINT: float = 0.005
## Allow for the partner's drive rim extending 12.4 mm beyond its frame.
## Keep the whole clear strip usable at standing height.
const PAIRED_SIDE_CLEARANCE: float = 0.005
const SIDE_CLEARANCE: float = 0.020
const MOUNT_INSET: float = 0.009
const TOE_HEIGHT: float = 0.075
const LANDING_LENGTH: float = 0.42
const TURN_LENGTH: float = 0.36
const LEAD_IN: float = 0.12

var center_x: float
var rear_z: float
var front_z: float
var width: float
var clear_width: float
var ladder_width: float
var paired: bool
var sections: Array[Rect2] = []


func build(gap: int, frame: AABB, neighbour: AABB, rear: float, front: float, top: float, thickness: float,
		tread: ShaderMaterial, steel: StandardMaterial3D) -> void:
	collision_layer = PhysicsLayers.WORLD
	collision_mask = 0
	rear_z = rear
	front_z = front
	var left: float = frame.end.x + FRAME_JOINT
	var right: float = neighbour.position.x - FRAME_JOINT
	center_x = (left + right) * 0.5
	width = right - left
	paired = CenterBuilding.shares_accelerator(gap)
	var clearance: float = PlayerController.Stance.TUCKED_DEPTH + 2.0 * PAIRED_SIDE_CLEARANCE if paired \
		else PlayerController.Stance.DEPTH + 2.0 * SIDE_CLEARANCE
	clear_width = minf(width, clearance)
	ladder_width = minf(RearLadder.MAX_WIDTH_M, width - 2.0 * MOUNT_INSET)
	var plate: Rect2 = Rect2(left, rear, width, front - rear)
	sections.append(plate)
	var mat: ShaderMaterial = tread.duplicate() as ShaderMaterial
	mat.set_shader_parameter(&"bounds", Vector4(left, rear, right, front))
	mat.set_shader_parameter(&"width_m", width)
	mat.set_shader_parameter(&"exit_z", -100.0)
	mat.set_shader_parameter(&"is_passage", true)
	var mid: Vector2 = plate.get_center()
	_solid(Vector3(mid.x, top - thickness * 0.5, mid.y), Vector3(width, thickness, plate.size.y), mat)
	for side: float in [-1.0, 1.0]:
		_toe_board(side, top, steel)
		var mount_x: float = center_x + side * (ladder_width - RearLadder.RAIL_SIZE_M) * 0.5
		_solid(Vector3(mount_x, top - thickness - 0.032, rear + 0.021),
			Vector3(RearLadder.RAIL_SIZE_M, 0.064, 0.042), steel)
		# Side cleats seat on the original frame tubes, clear of the channels.
		for t: float in [0.06, 0.42, 0.72]:
			var z: float = lerpf(frame.position.z, frame.end.z, t)
			var edge: float = center_x + side * width * 0.5
			_solid(Vector3(edge + side * FRAME_JOINT * 0.5, top - thickness + 0.012, z),
				Vector3(FRAME_JOINT, 0.024, 0.072), steel)
			_solid(Vector3(edge - side * 0.018, top - thickness - 0.009, z),
				Vector3(0.040, 0.018, 0.072), steel)


## Keep both ends of the tread full width. Short, lower sections at half
## the steel width ease the entry from the ladder and the turn at the front.
func _toe_board(side: float, top: float, steel: StandardMaterial3D) -> void:
	var depth: float = (width - clear_width) * 0.5
	var start: float = rear_z + LANDING_LENGTH
	var stop: float = front_z - TURN_LENGTH
	if depth <= 0.0 or stop - start <= 2.0 * LEAD_IN:
		return
	var outer: float = center_x + side * width * 0.5
	_solid(Vector3(outer - side * depth * 0.5, top + TOE_HEIGHT * 0.5, (start + stop) * 0.5),
			Vector3(depth, TOE_HEIGHT, stop - start - 2.0 * LEAD_IN), steel)
	for z: float in [start + LEAD_IN * 0.5, stop - LEAD_IN * 0.5]:
		_solid(Vector3(outer - side * depth * 0.25, top + TOE_HEIGHT * 0.25, z),
				Vector3(depth * 0.5, TOE_HEIGHT * 0.5, LEAD_IN), steel)


func _solid(at: Vector3, size: Vector3, material: Material) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var part: MeshInstance3D = MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	add_child(part)
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.shape = box
	shape.position = at
	add_child(shape)
