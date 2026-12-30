extends RigidBody3D
## The count switch has one rotational degree of freedom at the clamp.
## Jolt resolves pin impacts. A torsion spring returns the unloaded arm.

const PIVOT := Vector3(0.0, -0.040, -0.004)
const LENGTH := 0.374
const RADIUS := 0.008
const REST := -0.18 # the free tip sits 67 mm forward of the clamp
const RETURN_FREQUENCY := 18.0 # radians per second
## Estimated hinge limits and microswitch play, relative to the unloaded
## arm. A passing pin lifts this rig about 35 degrees at the inlet.
const MIN_LIFT := deg_to_rad(-5.0)
const MAX_LIFT := deg_to_rad(65.0)
const HELD_LIFT := deg_to_rad(25.0)
const CLOSE_AT := deg_to_rad(4.0)
const RELEASE_AT := deg_to_rad(2.0)

var held_up := false
var binding := false
var pressed := false
var _returning := false


func mount(housing: MeshInstance3D, component: StringName) -> void:
	_remove_fixed_rod(housing)
	name = "CountRod"
	set_meta(ComponentRegistry.META_COMPONENT, String(component))
	collision_layer = PhysicsLayers.SHARK_ROD | PhysicsLayers.PICKABLE
	collision_mask = PhysicsLayers.PINS | PhysicsLayers.HELD_PIN
	max_contacts_reported = 8
	contact_monitor = true
	# Lock the pivot, using the moment of inertia of a rod about its end.
	mass = 0.065
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	inertia = Vector3.ONE * mass * LENGTH * LENGTH / 3.0
	gravity_scale = 0.0
	# The spring has to unload even when the machine has stopped.
	can_sleep = false
	angular_damp_mode = DAMP_MODE_REPLACE
	angular_damp = 1.6 * RETURN_FREQUENCY
	position = PIVOT
	rotation.x = REST
	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = LENGTH
	var shape := CollisionShape3D.new()
	shape.shape = capsule
	shape.position = Vector3.DOWN * LENGTH * 0.5
	add_child(shape)
	var surface := CapsuleMesh.new()
	surface.radius = RADIUS
	surface.height = LENGTH
	var nylon := StandardMaterial3D.new()
	nylon.albedo_color = Color("faf9f2")
	nylon.roughness = 0.44
	surface.material = nylon
	var rod := MeshInstance3D.new()
	rod.mesh = surface
	shape.add_child(rod)
	housing.add_child(self)
	var hinge := HingeJoint3D.new()
	hinge.name = "RodHinge"
	housing.add_child(hinge)
	hinge.global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), global_position)
	hinge.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, MIN_LIFT)
	hinge.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, MAX_LIFT)
	hinge.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
	hinge.node_a = hinge.get_path_to(self)


static func _lift(orientation: Basis) -> float:
	# The four mounts share the world X hinge. Euler X folds at 90°.
	return wrapf(REST - atan2(orientation.y.z, orientation.y.y), -PI, PI)


func lift() -> float:
	return _lift(global_basis)


## A staged or restored queue starts with the switch already lifted.
## Start on the correct side of the incoming pin and let the spring
## find its surface. Live arrivals push the rod themselves.
func clear_for_load() -> void:
	rotation.x = REST - maxf(lift(), HELD_LIFT)
	angular_velocity = Vector3.ZERO
	# A staged load can be cleared before the first physics sample.
	_returning = true


## The hinge limit acts only once the arm has passed it, one step late. An arm that swings back
## hard would be far behind its stop by then. Let that step end on the stop instead.
func _physics_process(delta: float) -> void:
	var at := lift()
	var next := at - angular_velocity.x * delta
	if next < MIN_LIFT:
		angular_velocity.x = minf(angular_velocity.x, maxf(at - MIN_LIFT, 0.0) / delta)
	elif next > MAX_LIFT:
		angular_velocity.x = maxf(angular_velocity.x, minf(at - MAX_LIFT, 0.0) / delta)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var angle := _lift(state.transform.basis)
	var target := HELD_LIFT if binding else 0.0
	# The joint takes up reaction force at both stops. An obstruction
	# can still hold the arm against its spring or displace the blade.
	state.apply_torque(Vector3.RIGHT * inertia.x * RETURN_FREQUENCY * RETURN_FREQUENCY * (angle - target))


## The guide/linkage and binding rules already close the contact in the
## controller. Don't count their release stroke as a second obstruction.
## A pin that arrests the spring can still keep the arm closed. Ignore
## passing contact from the departing pin while the arm swings back.
func sample_contact() -> bool:
	var angle := lift()
	pressed = angle > RELEASE_AT if pressed else angle >= CLOSE_AT
	if held_up:
		_returning = true
	elif not pressed or (_returning and _stopped_by_pin()):
		_returning = false
	return pressed and not _returning


## Jolt can still report the previous step's contact after a pin has left
## the guide. Check the pin's current pose against this rod before reclosing.
func _stopped_by_pin() -> bool:
	if get_contact_count() == 0 or absf(angular_velocity.x) >= 0.1:
		return false
	for body: Node3D in get_colliding_bodies():
		var pin := body as Pin
		if pin == null or (pin.collision_layer & collision_mask) == 0:
			continue
		for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.SHARK_ROD, 0.003):
			if hit.collider == self:
				return true
	return false


func reset() -> void:
	pressed = false
	_returning = false
	held_up = false
	binding = false
	angular_velocity = Vector3.ZERO
	rotation.x = REST


## Only the rod projects below the clamp on the imported switch. Replace
## that geometry per machine, including its solid and interaction shapes.
static func _remove_fixed_rod(housing: MeshInstance3D) -> void:
	var faces := housing.mesh.get_faces()
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(housing.mesh.surface_get_material(0))
	for i: int in range(0, faces.size(), 3):
		if minf(faces[i].y, minf(faces[i + 1].y, faces[i + 2].y)) < -0.046:
			continue
		for j: int in 3:
			surface.add_vertex(faces[i + j])
	surface.generate_normals()
	housing.mesh = surface.commit()
	var shell := housing.mesh.create_trimesh_shape()
	shell.backface_collision = true
	for body: Node in housing.get_children():
		if body is PhysicsBody3D:
			for child: Node in body.get_children():
				if child is CollisionShape3D and child.shape is ConcavePolygonShape3D:
					child.shape = shell
