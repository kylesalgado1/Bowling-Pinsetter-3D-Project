class_name Pin
extends RigidBody3D
## One bowling pin (a prop, not a registry component: the registry notes say pins move through
## the machine). Regulation dimensions and weight come from assets/dimensions.json (USBC); the
## mesh and convex collision come from assets/models/pin.glb.
##
## A pin is either free (a dynamic body on the deck, in the pit) or carried: frozen kinematic and
## placed every physics tick by its carrier (the pin path, a pin holder, a closed spotting tong).
## Track 2: the pit-to-holder transfers cannot be done by rigid bodies in this layout and must be
## carried on a path in Godot (assets/README.md "Open issues").

## HELD: in the mechanic's hand (HandGrab): not free, not carried by the machine; PinDeck leaves it
## alone until it is dropped back as a free pin.
enum State { DECK, PIT, PATH, DISTRIBUTOR, HOLDER, GRIPPED, HELD }

const GLB_PATH: String = "res://assets/models/pin.glb"
## pin.weight (USBC, assets/dimensions.json).
const MASS_KG: float = 1.5875733
## pin.center_of_gravity_height above the base (USBC, assets/dimensions.json).
const COG_HEIGHT_M: float = 0.1468437
const HEIGHT_M: float = 0.381
## gameplay_assumption: pin-to-pin and pin-to-lane contact values (no source in the documents).
const FRICTION: float = 0.35
const BOUNCE: float = 0.45
## A pin is standing when its axis is within this angle of vertical (gameplay_assumption).
const STANDING_TILT_DEG: float = 12.0

var state: State = State.DECK
## Spot (1-10) this pin is assigned to while held or set; 0 when none.
var spot: int = 0
## Carried pins follow carrier_node.global_transform * carrier_offset each physics tick.
## What a free pin collides with (not the table, not carried pins: PhysicsLayers).
const FREE_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.PINS | PhysicsLayers.BALL

var carrier_node: Node3D = null
var carrier_offset: Transform3D = Transform3D.IDENTITY


static func create(index: int) -> Pin:
	var pin: Pin = Pin.new()
	pin.name = "Pin%02d" % index
	pin.mass = MASS_KG
	pin.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	pin.center_of_mass = Vector3(0.0, COG_HEIGHT_M, 0.0)
	pin.continuous_cd = true
	pin.can_sleep = true
	pin.collision_layer = PhysicsLayers.PINS
	pin.collision_mask = FREE_MASK
	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = FRICTION
	material.bounce = BOUNCE
	pin.physics_material_override = material
	var scene: Node3D = (load(GLB_PATH) as PackedScene).instantiate() as Node3D
	for shape_node: Node in scene.find_children("*", "CollisionShape3D", true, false):
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = (shape_node as CollisionShape3D).shape
		shape.transform = _global_in(scene, shape_node as Node3D)
		pin.add_child(shape)
	for body: Node in scene.find_children("*", "CollisionObject3D", true, false):
		body.get_parent().remove_child(body)
		body.free()
	pin.add_child(scene)
	keep_stripes_visible(scene)
	pin.set_meta(ComponentRegistry.META_PROP, "pin")
	return pin


## The red collar is only 0.4 mm proud of the neck (build_pin.py). Independently
## simplifying the two meshes cuts the stripes into fragments, even at arm's length.
static func keep_stripes_visible(scene: Node3D) -> void:
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		mesh.lod_bias = 128.0


## True when the pin stands upright and still is a free body.
func is_upright() -> bool:
	return global_transform.basis.y.normalized().dot(Vector3.UP) >= cos(deg_to_rad(STANDING_TILT_DEG))


func is_free() -> bool:
	return state == State.DECK or state == State.PIT


## Makes the pin a carried, kinematic body that follows `node` with `offset`.
func carry(node: Node3D, offset: Transform3D, new_state: State) -> void:
	state = new_state
	carrier_node = node
	carrier_offset = offset
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	collision_layer = PhysicsLayers.CARRIED_PIN
	collision_mask = 0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	follow_carrier()


## Places a carried pin on its carrier now.
func follow_carrier() -> void:
	if carrier_node != null and is_instance_valid(carrier_node):
		global_transform = carrier_node.global_transform * carrier_offset


## Takes the pin into the mechanic's hand: kinematic, no collisions (the hand places it), no spot.
func hold() -> void:
	state = State.HELD
	spot = 0
	carrier_node = null
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


## Places a carried pin at a world transform (path carriers that have no node).
func place(world: Transform3D) -> void:
	global_transform = world


## Drops the pin as a free dynamic body at `world` (its base on the deck), at rest.
func release_at(world: Transform3D, new_state: State = State.DECK) -> void:
	carrier_node = null
	state = new_state
	global_transform = world
	collision_layer = PhysicsLayers.PINS
	collision_mask = FREE_MASK
	freeze = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	sleeping = false


func is_still(linear_limit: float = 0.03, angular_limit: float = 0.15) -> bool:
	return freeze or sleeping or (linear_velocity.length() < linear_limit and angular_velocity.length() < angular_limit)


static func _global_in(root: Node3D, node: Node3D) -> Transform3D:
	var transform_in_root: Transform3D = Transform3D.IDENTITY
	var current: Node = node
	while current != null and current != root:
		if current is Node3D:
			transform_in_root = (current as Node3D).transform * transform_in_root
		current = current.get_parent()
	return transform_in_root
