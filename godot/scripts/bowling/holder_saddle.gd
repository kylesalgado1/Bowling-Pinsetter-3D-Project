extends RefCounted
const Link := preload("res://scripts/mechanics/shaft_link.gd")
## Passive receiver between a slot of the pin table and its holder. The
## shaft brings a V bed under the slot. Two tangent faces support each of
## the belly and crown. The guides are fixed to the frame, so they do not
## follow the descending table through the lane. A pin falls with some way
## toward its belts, whose slack side runs just above the guides there.
const ANGLE := deg_to_rad(28.0)
const PAD := 0.006
const CHUTE := deg_to_rad(58.0)
const FLARE := 0.10 # rad, lead-in for the crown
const NEAR := 0.040 # edge of the guides next to the belts, from the column
const FAR := 0.058
static var _material: StandardMaterial3D
static var _rubber: PhysicsMaterial


static func _body(parent: Node3D, moving: bool, component: StringName) -> PhysicsBody3D:
	var body: PhysicsBody3D = Link.new() if moving else StaticBody3D.new()
	body.name = "HolderSaddle" if moving else "SoleAndCrownGuide"
	body.collision_layer = Pin.SADDLE
	body.collision_mask = 0
	body.set_meta(ComponentRegistry.META_COMPONENT, component)
	body.set("physics_material_override", _rubber)
	parent.add_child(body)
	if body is Link:
		body.install(3.2, 0.05, Transform3D.IDENTITY)
	return body


static func _rail(body: Node3D, size: Vector3, rotation: Basis, face: Vector3) -> void:
	var block := BoxShape3D.new()
	block.size = size
	var shape := CollisionShape3D.new()
	shape.shape = block
	shape.transform = Transform3D(rotation, face - rotation.y * size.y * 0.5)
	body.add_child(shape)
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _material
	var facing := MeshInstance3D.new()
	facing.mesh = mesh
	facing.transform = shape.transform
	body.add_child(facing)


## `hand` is the side of the column that faces away from the belts.
static func mount(deck: PinDeck, holder: Node3D, seat: Transform3D, hand: float) -> void:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.albedo_color = Color("404842")
		_material.roughness = 0.91
		_rubber = PhysicsMaterial.new()
		_rubber.bounce = 0.48
		_rubber.absorbent = true
		_rubber.friction = 0.06
	var component := ComponentRegistry.component_of(holder)
	var trough := _body(holder, true, component)
	var frame := _body(deck, false, component)
	frame.global_transform = holder.global_transform
	for section: int in [5, 14]:
		var ring := Pin.PROFILE[section]
		var center := seat * (Vector3.UP * ring.x)
		var width := 0.071 if section == 5 else 0.041
		var span := 0.166 if section == 5 else 0.070
		for side: int in [-1, 1]:
			var axis := Basis(Vector3.BACK, side * ANGLE)
			var face := center - axis.y * ring.y
			face += axis.x * (side * width * 0.5 - face.x) / axis.x.x
			_rail(trough, Vector3(width / cos(ANGLE), PAD, span), axis, face)
	# The two cheeks flank the narrow crown below the return belts.
	# They keep a glancing drop from kicking the head out of the bed.
	for side: int in [-1, 1]:
		var tall := 0.180 if side * hand > 0.0 else 0.120
		var cheek := Basis(Vector3.BACK, side * (PI * 0.5 - FLARE))
		var throat := Vector3(side * (0.036 + tall * 0.5 * tan(FLARE)), 0.057 + tall * 0.5, -0.149)
		_rail(frame, Vector3(tall / cos(FLARE), PAD, 0.160), cheek, throat)
	# At rest the incline is tangent to the head. Its normal has a
	# forward component, so a descending crown pushes the sole into
	# the padded front stop without forcing a fixed entry trajectory.
	var slide := Basis(Vector3.RIGHT, CHUTE)
	var rear := seat.origin
	var minimum := INF
	for ring: Vector2 in Pin.PROFILE:
		var point := seat * (Vector3.UP * ring.x) - Vector3.UP * ring.y
		if slide.y.dot(point) < minimum:
			rear = point
			minimum = slide.y.dot(point)
	rear -= slide.y * 0.0004
	var shift := Vector3.RIGHT * hand * (FAR - NEAR) * 0.5
	_rail(frame, Vector3(NEAR + FAR, PAD, 0.230), slide, rear - slide.z * 0.102 + shift)
	_rail(frame, Vector3(NEAR + FAR, PAD, 0.270), Basis(Vector3.RIGHT, -PI * 0.5), seat.origin + Vector3.UP * 0.0675 + shift)
