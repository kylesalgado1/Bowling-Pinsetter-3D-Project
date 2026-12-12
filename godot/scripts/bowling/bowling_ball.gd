class_name BowlingBall
extends RigidBody3D
## A bowling ball (SPEC section 5): real ball-pin collisions through the physics engine, and a
## lane-contact friction model that gives the skid, hook and roll phases of a delivery.
##
## Lane friction (gameplay_assumption: oil pattern and coefficients have no source in the
## documents): the contact point slides with v_c = v + w x r (r from the centre to the contact);
## sliding friction mu * m * g opposes it, applied at the contact (so it also changes the spin).
## The front OIL_LENGTH_M of the lane is oiled (low mu), the back end dry (higher mu): a ball with
## side rotation skids straight on the oil and hooks on the dry back end, then rolls.
## The engine's own contact friction with the lane is off (friction 0) so it is not counted twice.

const WEIGHTS_LB: Array[int] = [6, 8, 10, 12, 14, 16]
## ball.diameter (USBC, assets/dimensions.json).
const DIAMETER_M: float = 0.217043
const RADIUS_M: float = DIAMETER_M / 2.0
## ball.weight_<n>lb (USBC, assets/dimensions.json), kg.
const MASS_BY_WEIGHT: Dictionary = {6: 2.7215542, 8: 3.628739, 10: 4.5359237, 12: 5.4431084, 14: 6.3502932, 16: 7.2574779}
## gameplay_assumption: a typical house pattern of about 40 ft (12.2 m) of oil.
const OIL_LENGTH_M: float = 12.19
const MU_OIL: float = 0.04
const MU_DRY: float = 0.20
const GRAVITY: float = 9.81
## The ball counts as touching the lane when its centre is this close to radius above it.
const CONTACT_TOLERANCE_M: float = 0.006
const CONTACT_OFFSET: Vector3 = Vector3.DOWN * RADIUS_M

var weight_lb: int = 14
## World height of the lane surface (Blender z = 0 → Godot y = 0, ASSET_CONTRACT section 2).
var lane_surface_y: float = 0.0
## Lateral half-width of the playing surface (lane.width / 2): outside it the ball is in a gutter.
var lane_half_width: float = 0.52705
## The foul line's z (Godot) and the pit edge's z: the lane runs toward -z.
var foul_line_z: float = 0.0
var pit_edge_z: float = -19.1563625

var _mesh_root: Node3D = null
var _launch: Dictionary = {}


static func create(weight: int) -> BowlingBall:
	var ball: BowlingBall = BowlingBall.new()
	ball.name = "Ball"
	ball.continuous_cd = true
	ball.can_sleep = true
	ball.collision_layer = PhysicsLayers.BALL
	ball.collision_mask = PhysicsLayers.WORLD | PhysicsLayers.PINS
	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = 0.0
	material.bounce = 0.05
	ball.physics_material_override = material
	var shape: CollisionShape3D = CollisionShape3D.new()
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = RADIUS_M
	shape.shape = sphere
	ball.add_child(shape)
	ball.set_weight(weight)
	return ball


## Changes the ball (mass and look). Only while the ball rests on the rack.
func set_weight(weight: int) -> void:
	if not MASS_BY_WEIGHT.has(weight):
		push_error("BowlingBall: no %d lb ball" % weight)
		return
	weight_lb = weight
	mass = float(MASS_BY_WEIGHT[weight])
	if _mesh_root != null:
		_mesh_root.queue_free()
	var scene: Node3D = (load("res://assets/models/ball_%dlb.glb" % weight) as PackedScene).instantiate() as Node3D
	for body: Node in scene.find_children("*", "CollisionObject3D", true, false):
		body.get_parent().remove_child(body)
		body.free()
	_mesh_root = scene
	add_child(scene)
	set_meta(ComponentRegistry.META_PROP, "ball_%dlb" % weight)


func ball_id() -> StringName:
	return StringName("ball_%dlb" % weight_lb)


## Friction coefficient at a lane z (oil up front, dry back end).
func mu_at(z: float) -> float:
	return MU_OIL if (foul_line_z - z) < OIL_LENGTH_M else MU_DRY


func on_lane() -> bool:
	var p: Vector3 = global_position
	return absf(p.x) <= lane_half_width and p.z <= foul_line_z + 5.0 and p.z >= pit_edge_z \
		and absf(p.y - (lane_surface_y + RADIUS_M)) <= CONTACT_TOLERANCE_M


## Releases the ball from the bowler's hand: it becomes a free body at `at` with these
## velocities, applied through the physics state on the next step (setting them on a body that was
## just carried kinematically lets the server keep the carry's motion).
func launch(at: Vector3, velocity: Vector3, spin: Vector3) -> void:
	_launch = {"at": at, "velocity": velocity, "spin": spin}
	global_position = at
	freeze = false
	sleeping = false
	linear_velocity = velocity
	angular_velocity = spin


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not _launch.is_empty():
		state.transform = Transform3D(state.transform.basis, _launch["at"])
		state.linear_velocity = _launch["velocity"]
		state.angular_velocity = _launch["spin"]
		_launch = {}
		return
	if freeze or not on_lane():
		return
	var impulse: Vector3 = _lane_impulse(global_position.z, state.linear_velocity, state.angular_velocity, state.step)
	if impulse != Vector3.ZERO:
		state.apply_impulse(impulse, CONTACT_OFFSET)


func _lane_impulse(z: float, velocity: Vector3, spin: Vector3, step: float) -> Vector3:
	var contact_velocity: Vector3 = velocity + spin.cross(CONTACT_OFFSET)
	contact_velocity.y = 0.0
	var slip: float = contact_velocity.length()
	if slip < 0.01:
		return Vector3.ZERO
	var mu: float = mu_at(z)
	var force_magnitude: float = mu * mass * GRAVITY
	# Do not overshoot pure rolling within one step: the impulse needed to stop the slip of a solid
	# sphere is (2/7) m * slip (linear 1/m and rotational r^2/I = 5/2m combined).
	var max_impulse: float = (2.0 / 7.0) * mass * slip
	var impulse_magnitude: float = minf(force_magnitude * step, max_impulse)
	return -contact_velocity / slip * impulse_magnitude


## Estimate the ground track on the flat lane, stopping at the first edge or the head pin.
## No collision queries, pin predictions or writes to the rigid body. Use the same skid/roll
## impulse as live play, with a solid sphere's I = 2/5 m r² and the world's default damping.
func preview_path(at: Vector3, velocity: Vector3, spin: Vector3, head_pin_z: float) -> PackedVector3Array:
	const STEP: float = 1.0 / 60.0
	var linear_scale: float = 1.0 - STEP * float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
	var angular_scale: float = 1.0 - STEP * float(ProjectSettings.get_setting("physics/3d/default_angular_damp"))
	var inverse_inertia: float = 2.5 / (mass * RADIUS_M * RADIUS_M)
	at.y = lane_surface_y
	var points: PackedVector3Array = PackedVector3Array([at])
	for tick: int in 480: # Bound the preview to eight seconds, even for a stalled ball.
		var impulse: Vector3 = _lane_impulse(at.z, velocity, spin, STEP)
		velocity = (velocity + impulse / mass) * linear_scale
		spin = (spin + CONTACT_OFFSET.cross(impulse) * inverse_inertia) * angular_scale
		var next: Vector3 = at + velocity * STEP
		if next.z <= head_pin_z:
			points.append(at.lerp(next, inverse_lerp(at.z, next.z, head_pin_z)))
			break
		if absf(next.x) >= lane_half_width:
			var edge: float = signf(next.x) * lane_half_width
			points.append(at.lerp(next, inverse_lerp(at.x, next.x, edge)))
			break
		if tick % 3 == 0:
			points.append(next)
		at = next
	return points
