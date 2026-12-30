extends RefCounted
## Jolt constraint between the live pin and its mechanical support.
## Only the gripper is driven. The pin keeps its mass, inertia, pose,
## velocities and collision manifold through capture, swing and release.

const ROCK := 0.048 # mechanical clearance in the pads, radians
const STIFFNESS := 34.0 # N m / rad
const DAMPING := 1.1 # N m s / rad
const Link := preload("res://scripts/mechanics/shaft_link.gd")
var _mount: RigidBody3D
var _offset: Transform3D
var _joint: RID
var _grip: Vector3
var _sliding: bool
var _force := -1.0
var _lift := 0.0


# Tongs on the same crosshead share its inertia. The holders already
# have their own steel shell, so the jaw reaction loads that body.
static func _bearing(carrier: Node3D) -> RigidBody3D:
	if carrier is RigidBody3D:
		return carrier
	for child: Node in carrier.get_children():
		if child is Link and (child.name.ends_with("__col") or child.name == &"TongBeam"):
			return child
	var beam := Link.new()
	beam.name = "TongBeam"
	beam.collision_layer = 0
	beam.collision_mask = 0
	carrier.add_child(beam)
	beam.install(30.0, 2.4, Transform3D.IDENTITY)
	return beam


func _init(pin: RigidBody3D, height: float, carrier: Node3D, offset: Transform3D, sliding: bool) -> void:
	_grip = Vector3.UP * height
	_sliding = sliding
	_mount = _bearing(carrier)
	_offset = offset
	_joint = PhysicsServer3D.joint_create()
	var socket := Transform3D(Basis.IDENTITY, _grip)
	PhysicsServer3D.joint_make_generic_6dof(_joint, _mount.get_rid(), _offset * socket, pin.get_rid(), socket)
	for axis: Vector3.Axis in [Vector3.AXIS_X, Vector3.AXIS_Y, Vector3.AXIS_Z]:
		var travel := _sliding and axis == Vector3.AXIS_Y
		PhysicsServer3D.generic_6dof_joint_set_flag(_joint, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, not travel)
		PhysicsServer3D.generic_6dof_joint_set_param(_joint, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT, 0.0)
		PhysicsServer3D.generic_6dof_joint_set_param(_joint, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT, 0.0)
		PhysicsServer3D.generic_6dof_joint_set_flag(_joint, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, true)
		var limit := 0.0 if axis == Vector3.AXIS_Y else ROCK
		PhysicsServer3D.generic_6dof_joint_set_param(_joint, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT, -limit)
		PhysicsServer3D.generic_6dof_joint_set_param(_joint, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT, limit)
	if _sliding:
		PhysicsServer3D.generic_6dof_joint_set_param(_joint, Vector3.AXIS_Y, PhysicsServer3D.G6DOF_JOINT_LINEAR_MOTOR_TARGET_VELOCITY, 0.0)
		set_friction(0.0)


## Zero relative axial speed is possible only within the friction cone.
## Gravity and impacts can exceed the pad force and slide the pin out.
## The slope of the neck adds a steady lift toward the head.
func set_friction(newtons: float, lift := 0.0) -> void:
	_lift = lift
	if not _sliding or is_equal_approx(newtons, _force):
		return
	_force = newtons
	PhysicsServer3D.generic_6dof_joint_set_param(_joint, Vector3.AXIS_Y, PhysicsServer3D.G6DOF_JOINT_LINEAR_MOTOR_FORCE_LIMIT, newtons)
	PhysicsServer3D.generic_6dof_joint_set_flag(_joint, Vector3.AXIS_Y, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_MOTOR, newtons > 0.0)


## Travel through the pads, positive toward the sole.
func slip(pin: RigidBody3D) -> float:
	if not is_instance_valid(_mount):
		return INF
	var grip := _mount.global_transform * _offset
	return (grip * _grip - pin.to_global(_grip)).dot(grip.basis.y)


func advance(pin: RigidBody3D) -> void:
	if not is_instance_valid(_mount) or (pin.sleeping and _mount.sleeping):
		return
	# The reaction on the jaws is equal and opposite. All relative
	# motion here comes from the two actual bodies in the constraint.
	var axis := pin.global_basis.y
	if _sliding:
		# The bearing supports the transverse weight through the jaw pivot.
		# The motor feels this payload. Slip along the pin remains limited
		# by the forces in the two jaw springs.
		var support := -pin.get_gravity().slide(axis) * pin.mass
		var point := _mount.global_basis * (_offset * _grip)
		pin.apply_central_force(axis * _lift)
		_mount.apply_force(support - axis * _lift, point)
	var tilt := axis.cross(_mount.global_basis * _offset.basis.y)
	var rate := (_mount.angular_velocity - pin.angular_velocity).slide(axis)
	var moment := (STIFFNESS * tilt + DAMPING * rate).limit_length(4.5)
	if moment.length_squared() > 1.0e-10:
		pin.apply_torque(moment)
		_mount.apply_torque(-moment)


func release() -> void:
	if _joint.is_valid():
		PhysicsServer3D.free_rid(_joint)
		_joint = RID()
