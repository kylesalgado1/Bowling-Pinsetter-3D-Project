extends RefCounted
## Two counterbalanced leaves support the pin under its belly and head.
## Each spindle has one free rotational degree of freedom. The frame
## takes the bearing reactions, Jolt resolves all cargo and tool contacts.
const AXLE := 0.071
const OPEN := 1.53
const SHUT := 0.09 # radians, more than a waiting pin deflects the leaves
const TORQUE := 5.6
const STIFFNESS := 45.0
const DAMPING := 0.60
const INERTIA := 0.0025
const Y := PinDeck.BELT_TOP - 0.003
var leaves: Array[RigidBody3D] = []
var center: Vector3
var spot: int
var opening := false
var feeler: RigidBody3D
var _flap: MeshInstance3D
var _stop: float
const FLAP_INERTIA := 0.00085


func _init(deck: PinDeck, position: int, source: MeshInstance3D, flap: MeshInstance3D) -> void:
	spot = position
	_flap = flap
	_stop = deck._flap_angle
	feeler = RigidBody3D.new()
	feeler.name = "Feeler%02d" % spot
	feeler.mass = 0.14
	feeler.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	feeler.center_of_mass = Vector3.ZERO
	feeler.inertia = Vector3.ONE * FLAP_INERTIA
	feeler.axis_lock_linear_x = true
	feeler.axis_lock_linear_y = true
	feeler.axis_lock_linear_z = true
	feeler.axis_lock_angular_y = true
	feeler.axis_lock_angular_z = true
	feeler.gravity_scale = 0.0
	feeler.collision_layer = PhysicsLayers.PIN_CONTACT
	feeler.collision_mask = PhysicsLayers.PINS | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
	feeler.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(flap))
	deck.add_child(feeler)
	feeler.global_transform = flap.global_transform
	for old: CollisionObject3D in flap.find_children("*", "CollisionObject3D", true, false):
		old.collision_layer = 0
		old.collision_mask = 0
	var col := CollisionShape3D.new()
	col.shape = flap.mesh.create_convex_shape()
	feeler.add_child(col)
	deck._flap_bodies.append(feeler.get_rid())
	center = deck._station_points[spot - 1]
	center.y = Y
	var finish := source.mesh.surface_get_material(0)
	# Replace the old single solid crosspiece. Preserve the registered
	# mount so picking and inspection can identify either moving half.
	source.visible = false
	for old: CollisionObject3D in source.find_children("*", "CollisionObject3D", true, false):
		old.collision_layer = 0
		old.collision_mask = 0
	for side: int in [-1, 1]:
		var arm := RigidBody3D.new()
		arm.name = "Bow%02d%s" % [spot, "L" if side < 0 else "R"]
		arm.mass = 0.48
		arm.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		arm.center_of_mass = Vector3.ZERO
		arm.inertia = Vector3(0.007, 0.007, INERTIA)
		arm.axis_lock_linear_x = true
		arm.axis_lock_linear_y = true
		arm.axis_lock_linear_z = true
		arm.axis_lock_angular_x = true
		arm.axis_lock_angular_y = true
		arm.gravity_scale = 0.0
		arm.angular_damp = 0.5
		arm.collision_layer = PhysicsLayers.PIN_CONTACT
		arm.collision_mask = PhysicsLayers.PINS | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
		arm.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(source))
		arm.physics_material_override = PhysicsMaterial.new()
		arm.physics_material_override.friction = 0.23
		arm.physics_material_override.bounce = 0.65
		arm.physics_material_override.absorbent = true
		deck.add_child(arm)
		arm.global_position = center + Vector3.RIGHT * (side * AXLE)
		leaves.append(arm)
		# The two halves of the green belt open on the original spindles.
		# Leave clearance between their inside edges at the end stops.
		var rubber := deck.transfers.rubber
		_bar(arm, Vector3(-side * 0.034, 0.003, 0), Vector3(0.064, 0.012, 0.378), rubber)
		deck.transfers.belt.mount_transfer(arm)


static func _bar(body: PhysicsBody3D, p: Vector3, size: Vector3, finish: Material) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = p
	body.add_child(col)
	var mesh := BoxMesh.new()
	mesh.size = size
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.material_override = finish
	col.add_child(visual)


func supported(pin: Pin) -> bool:
	if not pin.contact_monitor:
		return false
	for body: Node3D in pin.get_colliding_bodies():
		if body is RigidBody3D and body in leaves:
			return true
	return false


## Both leaves are back under the track.
func shut() -> bool:
	return not opening and (leaves[1].rotation.z - leaves[0].rotation.z) * 0.5 < SHUT


func reset() -> void:
	opening = false
	feeler.rotation.x = 0.0
	feeler.angular_velocity = Vector3.ZERO
	for arm: RigidBody3D in leaves:
		arm.rotation = Vector3.ZERO
		arm.angular_velocity = Vector3.ZERO


func step(delta: float) -> void:
	# Lost motion in the cam lets the bow continue once the feeler
	# reaches its stop. A passing pin can also push the blade directly.
	var deflection := (leaves[1].rotation.z - leaves[0].rotation.z) * 0.5
	var demand := clampf(40.0 * deflection, 0.0, _stop)
	var angle := feeler.rotation.x
	var error := demand - angle
	var omega := feeler.angular_velocity.x
	if absf(error) > 0.0001 or absf(omega) > 0.001:
		var k := 18.0 if angle < 0.0 or angle > _stop else 3.4
		var damping := 2.0 * sqrt(k * FLAP_INERTIA) + k * delta
		var torque := (k * error - damping * omega) / (1.0 + delta * damping / FLAP_INERTIA)
		feeler.apply_torque(Vector3.RIGHT * torque)
	_flap.rotation.x = angle
	for i: int in 2:
		var arm := leaves[i]
		var limit := (OPEN if i == 1 else -OPEN) if opening else 0.0
		var gap := limit - arm.rotation.z
		var speed := arm.angular_velocity.z
		if absf(gap) < 0.0002 and absf(speed) < 0.001:
			continue
		# Implicit spring at the hinge. A restrained leaf stalls against
		# the obstruction and can be backdriven even with the coil on.
		var drag := DAMPING + STIFFNESS * delta
		var moment := (STIFFNESS * gap - drag * speed) / (1.0 + delta * drag / INERTIA)
		arm.apply_torque(Vector3.BACK * clampf(moment, -TORQUE, TORQUE))
