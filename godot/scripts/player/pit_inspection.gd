extends "res://scripts/player/machine_inspection.gd"
## Look through either opening between the elevator and the side frame.
## All clearances are measured from the cushion pivot, in metres.
const ENTRY := 0.78
const SLOT_LEFT := 0.595
const SLOT_RIGHT := 0.650 # past the sock of the right chute, which hangs further out
const HEAD_RADIUS := 0.075
const RIM_DEPTH := 0.48

var _board: Node3D
var _side: float
var _yaw: float
var _pitch := deg_to_rad(-62.0)
var _clearance := PhysicsShapeQueryParameters3D.new()


func _init(board: Node3D, number: int, eye: Camera3D) -> void:
	super(eye, number, ENTRY)
	_board = board
	_side = signf(eye.global_position.x - board.global_position.x)
	_yaw = _side * deg_to_rad(78.0)
	var shape := SphereShape3D.new()
	shape.radius = HEAD_RADIUS
	_clearance.shape = shape
	_clearance.collision_mask = PhysicsLayers.WORLD | PhysicsLayers.TABLE | PhysicsLayers.WALK_DETAIL | PhysicsLayers.PIN_CONTACT


func available() -> bool:
	return is_instance_valid(_board) and _board.is_inside_tree()


func look(motion: Vector2) -> void:
	_yaw -= motion.x
	_pitch = clampf(_pitch - motion.y, deg_to_rad(-89.0), deg_to_rad(65.0))


## The head and forearm must fit between the board, frame and overflow pipe.
func clearance(eye: Camera3D, at: Vector3) -> float:
	_clearance.transform = Transform3D(Basis.IDENTITY, eye.global_position)
	_clearance.motion = at - eye.global_position
	if _clearance.motion.is_zero_approx():
		return 1.0
	var sweep := eye.get_world_3d().direct_space_state.cast_motion(_clearance)
	return sweep[0] if not sweep.is_empty() else 0.0


func _apply(eye: Camera3D, _delta: float) -> void:
	var origin := eye.get_parent_node_3d().global_transform * home
	# Duck under the crossbar before going over the top of the rubber.
	var rim := _board.global_position + Vector3(-SLOT_LEFT if _side < 0.0 else SLOT_RIGHT, -0.16, -0.12)
	var approach := minf(depth / RIM_DEPTH, 1.0)
	# Lower the head and line up with the slot before passing the controls.
	var at := rim.lerp(origin.origin, (1.0 - approach) * (1.0 - approach))
	at.z = lerpf(origin.origin.z, rim.z, approach)
	var over := clampf((depth - RIM_DEPTH) / (ENTRY - RIM_DEPTH), 0.0, 1.0)
	at += Vector3(0.0, -0.050, 0.420) * over
	at += Vector3(0.0, -0.055, 0.045) * maxf(0.0, (depth - ENTRY) / (1.0 - ENTRY))
	var facing := Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch)
	if clearance(eye, at) < 1.0:
		depth = 0.0
		return
	eye.global_transform = Transform3D(origin.basis.slerp(facing, smoothstep(0.0, ENTRY, depth)), at)
