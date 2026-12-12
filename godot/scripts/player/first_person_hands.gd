class_name FirstPersonHands
extends Node3D
## The mechanic's gloved hands in the first-person view (a child of PlayerController's eye). Built
## from primitive meshes (palm, fingers, thumb, cuff, sleeve); no colliders, never picked.
##
## Poses: idle, low at the bottom of the view; reaching / holding, the right hand forward under the
## held item (HandGrab calls set_holding). During a mantle the gloves plant on the deck lip,
## then the forearms pivot at the wrists. Shown only in the mechanic role and while the camera rig
## follows the eye (hidden during a close-up, where the camera is away from the body).
##
## No clipping into walls: the hands are drawn as a view model, VIEW_SCALE of their size at
## VIEW_SCALE of their apparent distance. From the eye that looks exactly like full-size hands at
## the apparent distance. This keeps the hands close to the camera while preserving their
## apparent contact with the ledge. Sizes, colours and poses are gameplay_assumption.

const VIEW_SCALE: float = 0.32
## Apparent (full-size) hand places relative to the eye: x right, y up, -z forward (metres).
const IDLE_RIGHT: Vector3 = Vector3(0.22, -0.31, -0.46)
const IDLE_LEFT: Vector3 = Vector3(-0.24, -0.33, -0.48)
const REACH_LEFT: Vector3 = Vector3(-0.2, -0.3, -0.5)
## Pose smoothing (1/s).
const POSE_RATE: float = 10.0
const GLOVE_COLOR: Color = Color(0.78, 0.5, 0.16)
const CUFF_COLOR: Color = Color(0.22, 0.23, 0.25)
const SLEEVE_COLOR: Color = Color(0.16, 0.24, 0.38)

## True while the hand holds an item (HandGrab).
var holding: bool = false
## Eye-local apparent position of the held item (where the right hand goes).
var hold_point: Vector3 = Vector3(0.0, -0.1, -0.5)
## Both hands on a large carried part (set_holding).
var two_hands: bool = false
var grip_span: float = 0.4

var right: Node3D = null
var left: Node3D = null
var _right_pose: Transform3D = Transform3D.IDENTITY
var _left_pose: Transform3D = Transform3D.IDENTITY
var _stride_phase: float = 0.0
var _right_forearm: Node3D
var _left_forearm: Node3D


func _ready() -> void:
	right = _build_hand("RightHand", 1.0)
	left = _build_hand("LeftHand", -1.0)
	_right_forearm = _build_forearm(right)
	_left_forearm = _build_forearm(left)
	_right_pose = _idle_pose(IDLE_RIGHT, 1.0)
	_left_pose = _idle_pose(IDLE_LEFT, -1.0)
	_apply()


## Holding pose on/off; `point` is the held item's eye-local position. `two_handed`: both hands
## grip a large part (the rear elevator guard, the step ladder) at `point` +- half `span` across.
func set_holding(on: bool, point: Vector3 = Vector3(0.0, -0.1, -0.5), two_handed: bool = false, span: float = 0.4) -> void:
	holding = on
	hold_point = point
	two_hands = on and two_handed
	grip_span = span


## The right hand's apparent (full-size) eye-local position now.
func right_apparent_position() -> Vector3:
	return _right_pose.origin


func _process(delta: float) -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	visible = _should_show(player)
	if not visible:
		return
	var weight: float = 1.0 - exp(-POSE_RATE * delta)
	# Keep relaxed fingertips low in the frame as the vertical field of view changes.
	var depth: float = clampf(tan(deg_to_rad(30.0)) / tan(deg_to_rad(player.eye.fov * 0.5)), 0.84, 1.45)
	var step_speed: float = player.velocity.length() if player.is_on_floor() else 0.0
	_stride_phase = fmod(_stride_phase + step_speed * delta * PI, TAU)
	var swing: float = sin(_stride_phase) * minf(step_speed, 4.0) * 0.01
	var right_goal: Transform3D = _idle_pose(Vector3(IDLE_RIGHT.x, IDLE_RIGHT.y, IDLE_RIGHT.z * depth + swing), 1.0)
	var left_goal: Transform3D = _idle_pose(Vector3(IDLE_LEFT.x, IDLE_LEFT.y, IDLE_LEFT.z * depth - swing), -1.0)
	var mantle: float = player.mantle_progress()
	var bend: float = 0.0
	var right_contact: float = 0.0
	var left_contact: float = 0.0
	if holding and two_hands:
		# One hand each side of the part, palms in, fingers forward (gameplay_assumption: the pose).
		var half: float = clampf(grip_span * 0.5, 0.12, 0.3)
		right_goal = Transform3D(Basis.from_euler(Vector3(0.2, 0.0, -PI / 2.0)), hold_point + Vector3(half, -0.02, 0.05))
		left_goal = Transform3D(Basis.from_euler(Vector3(0.2, 0.0, PI / 2.0)), hold_point + Vector3(-half, -0.02, 0.05))
	elif holding:
		# Under the held item, palm up (rolled half a turn), fingers forward and tilted up a little.
		var at: Vector3 = hold_point + Vector3(0.03, -0.075, 0.07)
		right_goal = Transform3D(Basis.from_euler(Vector3(0.3, 0.1, PI)), at)
		left_goal = _idle_pose(REACH_LEFT, -1.0)
	elif mantle >= 0.0:
		# Brace one hand slightly before the other. Keep both planted during the pull,
		# then lift them off as the body shifts forward over the edge.
		left_contact = smoothstep(0.0, 0.18, mantle) * (1.0 - smoothstep(0.60, 0.81, mantle))
		right_contact = smoothstep(0.04, 0.22, mantle) * (1.0 - smoothstep(0.65, 0.86, mantle))
		var grip: Vector3 = player.mantle_grip()
		bend = clampf(atan2(player.eye.global_position.y - grip.y - 0.22, 0.24), -0.45, 1.05)
		left_goal = _brace(left_goal, grip, -1.0, left_contact)
		right_goal = _brace(right_goal, grip, 1.0, right_contact)
		# Reach and release already ease with climb progress. Extra smoothing would
		# make the gloves slide across the tread as the player looks around.
		weight = 1.0
	elif player.ladder_progress() >= 0.0:
		# A short step up from the aisle. Spread the hands slightly for balance.
		var balance: float = sin(player.ladder_progress() * PI)
		right_goal.origin += Vector3(0.06, 0.04, 0.0) * balance
		left_goal.origin += Vector3(-0.06, 0.04, 0.0) * balance
	_right_forearm.rotation.x = -bend * right_contact
	_left_forearm.rotation.x = -bend * left_contact
	_right_pose = _right_pose.interpolate_with(right_goal, weight)
	_left_pose = _left_pose.interpolate_with(left_goal, weight)
	_apply()


## Both palms face down, with the fingertips extending forward onto the tread.
## Convert each world grip into the eye's current frame, even during free look.
func _brace(rest: Transform3D, grip: Vector3, side: float, contact: float) -> Transform3D:
	var palm: Vector3 = grip + Vector3(side * 0.18, 0.022, 0.015)
	var plant: Transform3D = Transform3D(Basis(Vector3.UP, side * 0.10), palm)
	var pose: Transform3D = rest.interpolate_with(global_transform.affine_inverse() * plant, contact)
	# Arc up over the lip on approach and release.
	pose.origin += global_basis.inverse() * Vector3.UP * (0.08 * 4.0 * contact * (1.0 - contact))
	return pose


func _should_show(player: PlayerController) -> bool:
	if player == null or player.role != PlayerController.ROLE_MECHANIC:
		return false
	var rig: CameraRig = CameraRig.find(get_tree())
	return rig == null or not rig.is_focusing()


func _apply() -> void:
	if right == null:
		return
	right.transform = _view_model(_right_pose)
	left.transform = _view_model(_left_pose)


## An apparent pose drawn as the view model: same direction from the eye, VIEW_SCALE as far and as big.
static func _view_model(pose: Transform3D) -> Transform3D:
	return Transform3D(pose.basis.scaled(Vector3.ONE * VIEW_SCALE), pose.origin * VIEW_SCALE)


## Low in the view, fingers forward and slightly inward, palm down.
static func _idle_pose(at: Vector3, side: float) -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(0.25, -0.18 * side, -0.25 * side)), at)


## One gloved hand: local -z is where the fingers point, +y the back of the hand.
func _build_hand(hand_name: String, side: float) -> Node3D:
	var hand: Node3D = Node3D.new()
	hand.name = hand_name
	add_child(hand)
	var glove: StandardMaterial3D = _material(GLOVE_COLOR, 0.85)
	_box(hand, "Palm", Vector3(0.085, 0.03, 0.095), Vector3(0.0, 0.0, -0.01), glove)
	for i: int in 4:
		var x: float = (float(i) - 1.5) * 0.021
		var length: float = 0.075 if i == 1 or i == 2 else 0.064
		var finger: MeshInstance3D = _capsule(hand, "Finger%d" % (i + 1), 0.0095, length, glove)
		# Slightly curled: tilted down at the knuckle.
		finger.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0 - 0.25), Vector3(x, -0.006, -0.058 - length * 0.42))
	var thumb: MeshInstance3D = _capsule(hand, "Thumb", 0.011, 0.06, glove)
	thumb.transform = Transform3D(Basis.from_euler(Vector3(-PI / 2.0, 0.0, 0.0)).rotated(Vector3.UP, 0.7 * side), Vector3(-0.05 * side, -0.006, -0.03))
	return hand


func _build_forearm(hand: Node3D) -> Node3D:
	var arm: Node3D = Node3D.new()
	arm.name = "Forearm"
	arm.position.z = 0.035
	hand.add_child(arm)
	var cuff: MeshInstance3D = _cylinder(arm, "Cuff", 0.047, 0.07, _material(CUFF_COLOR, 0.9))
	cuff.transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.BACK * 0.035)
	var sleeve: MeshInstance3D = _cylinder(arm, "Sleeve", 0.052, 0.32, _material(SLEEVE_COLOR, 0.95))
	sleeve.transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.BACK * 0.225)
	return arm


static func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material


static func _box(parent: Node3D, part_name: String, size: Vector3, at: Vector3, material: StandardMaterial3D) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	return _add(parent, part_name, mesh, material, Transform3D(Basis.IDENTITY, at))


static func _capsule(parent: Node3D, part_name: String, radius: float, height: float, material: StandardMaterial3D) -> MeshInstance3D:
	var mesh: CapsuleMesh = CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 3
	return _add(parent, part_name, mesh, material, Transform3D.IDENTITY)


static func _cylinder(parent: Node3D, part_name: String, radius: float, height: float, material: StandardMaterial3D) -> MeshInstance3D:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 14
	return _add(parent, part_name, mesh, material, Transform3D.IDENTITY)


static func _add(parent: Node3D, part_name: String, mesh: Mesh, material: StandardMaterial3D, xform: Transform3D) -> MeshInstance3D:
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = part_name
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.transform = xform
	parent.add_child(instance)
	return instance
