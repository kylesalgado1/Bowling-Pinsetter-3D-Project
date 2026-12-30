class_name Pin
extends RigidBody3D
## One bowling pin (a prop, not a registry component: the registry notes say pins move through
## the machine). Regulation dimensions and weight come from assets/dimensions.json (USBC); the
## mesh and guided-motion envelope come from assets/models/pin.glb.
##
## Jolt integrates each pin through the pit, elevator, distributor,
## holder and tongs. A transfer changes reservations and joint ownership
## without changing the body pose or zeroing its momentum.

## HELD: in the mechanic's hand (HandGrab): not free, not carried by the machine; PinDeck leaves it
## alone until it is dropped back as a free pin.
## OUT_OF_PLAY stays physical where it settled beyond its own lane.
## ELEVATOR is reserved for the EJ obstruction, separate from the normal lift.
enum State { DECK, PIT, PATH, DISTRIBUTOR, HOLDER, GRIPPED, HELD, SHARK, OUT_OF_PLAY, ELEVATOR }

const GLB_PATH: String = "res://assets/models/pin.glb"
const PinSupport := preload("res://scripts/bowling/pin_support.gd")
## pin.weight (USBC, assets/dimensions.json).
const MASS_KG: float = 1.5875733
## pin.center_of_gravity_height above the base (USBC, assets/dimensions.json).
const COG_HEIGHT_M: float = 0.1468437
const HEIGHT_M: float = 0.381
## Principal moments in kg·m². Integrate thin circular slices of the
## dimensions.json pin contour with a linear density gradient fitted to
## MASS_KG and COG_HEIGHT_M. A single convex envelope would fill the neck.
const MOMENTS := Vector3(0.0133001, 0.00194355, 0.0133001)
## Height and radius in metres, from pin_contour in assets/dimensions.json.
## Include the rounded sole and the spherical cap used by build_pin.py.
const PROFILE: Array[Vector2] = [
	Vector2(0.0, 0.02579), Vector2(0.002, 0.02923), Vector2(0.01905, 0.03592),
	Vector2(0.05715, 0.04961), Vector2(0.08573, 0.05728), Vector2(0.11430, 0.06053),
	Vector2(0.14923, 0.05795), Vector2(0.18415, 0.04703), Vector2(0.21908, 0.03139),
	Vector2(0.23813, 0.02496), Vector2(0.254, 0.02282), Vector2(0.27623, 0.02375),
	Vector2(0.29845, 0.02659), Vector2(0.32068, 0.03056), Vector2(0.34290, 0.03235),
	Vector2(0.355, 0.03172), Vector2(0.369, 0.02515), Vector2(0.378, 0.01361),
	Vector2(HEIGHT_M, 0.0),
]
## The widest ring of the head in PROFILE.
const HEAD_HEIGHT_M := 0.3429
static var _contact_shapes: Array[ConvexPolygonShape3D] = []
static var _maker_marks: MultiMesh
## gameplay_assumption: pin-to-pin and pin-to-lane contact values (no source in the documents).
const FRICTION: float = 0.35
const BOUNCE: float = 0.45
## A pin is standing when its axis is within this angle of vertical (gameplay_assumption).
const STANDING_TILT_DEG: float = 12.0

var state: State = State.DECK:
	set(value):
		state = value
		if max_contacts_reported != CONTACTS:
			max_contacts_reported = CONTACTS
		can_sleep = value not in [State.DISTRIBUTOR, State.SHARK, State.PATH]
		if value in [State.PIT, State.PATH, State.DISTRIBUTOR, State.SHARK, State.OUT_OF_PLAY]:
			collision_layer = PhysicsLayers.PINS
			collision_mask = TRANSIT_MASK
			if value in [State.PATH, State.DISTRIBUTOR, State.SHARK]:
				collision_mask |= SADDLE

## Spot (1-10) this pin is assigned to while held or set; 0 when none.
var spot: int = 0
const GROUP := &"bowling_pins"
const FREE_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.PINS | PhysicsLayers.BALL | PhysicsLayers.PIN_CONTACT | PhysicsLayers.HELD_PIN
## The table steel shares space with the scoring rack at detection.
## The receiver pads have a dedicated contact layer for descending pins.
const SADDLE := 1 << 18
const TRANSIT_MASK := FREE_MASK | PhysicsLayers.SHARK_FIN | PhysicsLayers.CARRIED_PIN | PhysicsLayers.LOOSE
## A loose service pin has no assigned holder. It should strike the table,
## the pins in its holders, and loose parts even during a stopped stroke.
const SERVICE_MASK: int = FREE_MASK | PhysicsLayers.TABLE | PhysicsLayers.CARRIED_PIN | PhysicsLayers.LOOSE
var _query := PhysicsShapeQueryParameters3D.new()
var _hull: CollisionShape3D
var _support: PinSupport
var holder_jaws: RefCounted
## Growth of the radius per metre of height where the holder pads touch, on the slope under the
## head. Taken at the arm pivots, 299.5 mm above the sole. The pads bear up to 11 mm lower.
var neck_slope := outline(0.2995).y
var _riding := false
## Nominal support stations from the belly and neck of the contour.
const HOLDER_GRIP := 0.1143
const TONG_GRIP := 0.254
## Estimated transverse angular impulse limits in N·m·s at the grip.
## Tongs lock mechanically. A routine bump should leave a pin captured.
const HOLDER_LIMIT := 0.85
const TONG_LIMIT := 1.25
## The table's own imported shell encloses its load by design. Other
## bodies still limit the deflection of a pin in its holder or tongs.
const SUPPORT_MASK := FREE_MASK | PhysicsLayers.CARRIED_PIN | PhysicsLayers.LOOSE \
	| PhysicsLayers.SHARK_ROD | PhysicsLayers.SHARK_FIN
# Each rolled bead is a separate solid. Allow the elevator to report a side guide as well as
# contacts along all eleven teeth. A pin at the gate of the distributor touches or nearly touches
# about 37 points. A belt pulls only through a listed one, so a full list would stop the pin.
const CONTACTS := 56

## The gripper joint attaches here, in its carrier’s local space.
var carrier_node: Node3D = null
var carrier_offset: Transform3D = Transform3D.IDENTITY
## Pins pulled from any carrier use the shark's physical return path.
## Only contact with a receiving belt hands one back to its machine.
var shark_return: bool = false


static func create(index: int) -> Pin:
	var pin: Pin = Pin.new()
	pin.name = "Pin%02d" % index
	pin.add_to_group(GROUP)
	fit_body(pin)
	# The first child is the conservative envelope used by belt sweeps.
	pin._hull = pin.get_child(0) as CollisionShape3D
	pin._query.shape = pin._hull.shape
	pin._query.exclude = [pin.get_rid()]
	pin.collision_layer = PhysicsLayers.PINS
	pin.collision_mask = FREE_MASK
	pin.max_contacts_reported = CONTACTS
	pin.contact_monitor = true
	pin.set_meta(ComponentRegistry.META_PROP, "pin")
	return pin


## Use the same profile, inertia and contact material for deck pins and
## single-pin debris. A loose prop's origin is its midpoint, a deck pin's
## origin is its base.
static func fit_body(pin: RigidBody3D, centered: bool = false) -> void:
	var offset := Vector3.DOWN * HEIGHT_M * 0.5 if centered else Vector3.ZERO
	pin.mass = MASS_KG
	pin.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	pin.center_of_mass = offset + Vector3.UP * COG_HEIGHT_M
	pin.inertia = MOMENTS
	pin.continuous_cd = true
	pin.can_sleep = true
	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = FRICTION
	material.bounce = BOUNCE
	pin.physics_material_override = material
	var scene: Node3D = (load(GLB_PATH) as PackedScene).instantiate() as Node3D
	if pin is Pin:
		# Retain the one-piece envelope for cast_motion and guided motion
		# only. Enabling it for impacts would fill the neck of the pin.
		var hull := scene.find_children("*", "CollisionShape3D", true, false)[0] as CollisionShape3D
		var envelope := CollisionShape3D.new()
		envelope.shape = hull.shape
		envelope.transform = _global_in(scene, hull)
		envelope.disabled = true
		pin.add_child(envelope)
	add_profile(pin, offset)
	for body: Node in scene.find_children("*", "CollisionObject3D", true, false):
		body.get_parent().remove_child(body)
		body.free()
	scene.position += offset
	pin.add_child(scene)
	keep_stripes_visible(scene)
	# One tiny, two-sided print makes the spin of the otherwise uniform
	# barrel visible. Keep the imported shell and its light finishes intact.
	if _maker_marks == null:
		_maker_marks = _build_marks()
	var marks := MultiMeshInstance3D.new()
	marks.name = "MakerMarks"
	marks.multimesh = _maker_marks
	marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(marks)


## The same three solids serve both a loose pin and one lodged in a door.
static func add_profile(pin: PhysicsBody3D, offset: Vector3) -> void:
	if _contact_shapes.is_empty():
		_contact_shapes.assign([_section(0, 8), _section(8, 10), _section(10, PROFILE.size() - 1)])
	for profile: ConvexPolygonShape3D in _contact_shapes:
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = profile
		shape.position = offset
		pin.add_child(shape)


## Dimensions of the ink drawing are in millimetres. Cut out the finger
## holes so that the white enamel underneath shows through.
static func _build_marks() -> MultiMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var finish := StandardMaterial3D.new()
	finish.vertex_color_use_as_albedo = true
	finish.roughness = 0.38
	surface.set_material(finish)
	surface.set_color(Color("102d50").srgb_to_linear())
	var points := PackedVector2Array()
	for i: int in 32:
		points.append(Vector2.from_angle(TAU * i / 32.0) * 11.5)
	var holes := PackedVector2Array([Vector2(-4, 3), Vector2(1, 5), Vector2(2, -2)])
	for hole: Vector2 in holes:
		for i: int in 10:
			points.append(hole + Vector2.from_angle(TAU * i / 10.0) * 1.95)
	points.append_array(PackedVector2Array([Vector2(-5, -4), Vector2(1, -8), Vector2(7, 1)]))
	var faces := Geometry2D.triangulate_delaunay(points)
	for i: int in range(0, faces.size(), 3):
		var a := points[faces[i]]
		var b := points[faces[i + 1]]
		var c := points[faces[i + 2]]
		var middle := (a + b + c) / 3.0
		if middle.distance_to(holes[0]) < 1.95 or middle.distance_to(holes[1]) < 1.95 or middle.distance_to(holes[2]) < 1.95:
			continue
		_stamp_triangle(surface, a, b, c)
	surface.set_color(Color("d62030").srgb_to_linear())
	var inner := Vector2.ZERO
	var outer := Vector2.ZERO
	for i: int in 25:
		var t := i / 24.0
		var arc := Vector2.from_angle(lerpf(-PI, -0.04, t))
		var width := 0.35 + 4.2 * sin(PI * t) * (1.4 - 0.8 * t)
		var next_inner := (arc * Vector2(18.5, 12.8)).rotated(0.35)
		var next_outer := next_inner + arc.rotated(0.35) * width
		if i > 0:
			_stamp_triangle(surface, inner, outer, next_inner)
			_stamp_triangle(surface, next_inner, outer, next_outer)
		inner = next_inner
		outer = next_outer
	surface.index()
	var marks := MultiMesh.new()
	marks.transform_format = MultiMesh.TRANSFORM_3D
	marks.mesh = surface.commit()
	marks.instance_count = 2
	marks.set_instance_transform(0, Transform3D.IDENTITY)
	marks.set_instance_transform(1, Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO))
	return marks


static func _stamp_triangle(surface: SurfaceTool, a: Vector2, b: Vector2, c: Vector2) -> void:
	# Match the smooth lathe in build_pin.py between the belly and taper.
	var clockwise := (b - a).cross(c - a) < 0.0
	for p: Vector2 in [a, b if clockwise else c, c if clockwise else b]:
		var y := 0.154 + p.y * 0.001
		var i := 5 if y < PROFILE[6].x else 6
		var t := inverse_lerp(PROFILE[i].x, PROFILE[i + 1].x, y)
		var r := cubic_interpolate(PROFILE[i].y, PROFILE[i + 1].y, PROFILE[i - 1].y, PROFILE[i + 2].y, t)
		var angle := p.x * 0.001 / r
		var radial := Vector3(sin(angle), 0.0, cos(angle))
		surface.set_normal((radial + Vector3.UP * (0.19 + (y - 0.149) * 7.0)).normalized())
		surface.add_vertex(radial * (r + 0.0004) + Vector3.UP * y)


## The belly, taper and crown are separate convex contacts sharing one
## rigid body. Adjacent sections meet at the same ring. Cache across racks.
static func _section(first: int, last: int) -> ConvexPolygonShape3D:
	const SIDES := 16
	var hull := ConvexPolygonShape3D.new()
	hull.margin = 0.003
	var native := GsPhysics.create(&"GsBodies")
	if native != null:
		hull.points = native.pin_hull(PackedVector2Array(PROFILE), first, last)
		return hull
	var points := PackedVector3Array()
	for station: int in range(first, last + 1):
		var ring := PROFILE[station]
		for side: int in SIDES:
			var angle := side * TAU / SIDES
			points.append(Vector3(cos(angle) * ring.y, ring.x, sin(angle) * ring.y))
			if ring.y == 0.0:
				break
	hull.points = points
	return hull


## The red collar is only 0.4 mm proud of the neck (build_pin.py). Independently
## simplifying the two meshes cuts the stripes into fragments, even at arm's length.
static func keep_stripes_visible(scene: Node3D) -> void:
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		mesh.lod_bias = 128.0


## True when the pin stands upright and still is a free body.
func is_upright() -> bool:
	return global_transform.basis.y.normalized().dot(Vector3.UP) >= cos(deg_to_rad(STANDING_TILT_DEG))


func is_free() -> bool:
	return state == State.DECK or state == State.PIT or state == State.OUT_OF_PLAY


## Ordinary carriers. Pins trapped at the shark have their own repair handle.
func is_machine_carried() -> bool:
	return state in [State.PATH, State.DISTRIBUTOR, State.HOLDER, State.GRIPPED]


## Conservative occupancy query for switches and maintenance tools.
func contacts_at(pose: Transform3D, mask: int, margin: float = 0.0, support: RID = RID()) -> Array[Dictionary]:
	_query.transform = pose * _hull.transform
	_query.collision_mask = mask
	_query.margin = margin
	if support.is_valid():
		_query.exclude = [get_rid(), support]
	var hits := get_world_3d().direct_space_state.intersect_shape(_query, 16)
	# The envelope fills in the neck and taper. At a red plate that can
	# stop the pin short of the steel. Confirm against the same three
	# sections as a loose pin before accepting an elevator contact.
	if mask & PhysicsLayers.WORLD and not hits.is_empty():
		# The upright and its folded foot are separate contact bodies.
		var checked: Array[RID] = []
		for hit: Dictionary in hits:
			if hit.collider is RigidBody3D or checked.has(hit.rid):
				continue
			if ComponentRegistry.base_id(ComponentRegistry.component_of(hit.collider)) == &"elevator.assembly":
				checked.append(hit.rid)
				if not _profile_touches(pose, hit.rid):
					hits = hits.filter(func(h: Dictionary) -> bool: return h.rid != hit.rid)
	if support.is_valid():
		_query.exclude = [get_rid()]
	return hits


func _profile_touches(pose: Transform3D, target: RID) -> bool:
	_query.transform = pose
	_query.collision_mask = PhysicsLayers.WORLD
	var space := get_world_3d().direct_space_state
	for section: ConvexPolygonShape3D in _contact_shapes:
		_query.shape = section
		for hit: Dictionary in space.intersect_shape(_query, 16):
			if hit.rid == target:
				_query.shape = _hull.shape
				return true
	_query.shape = _hull.shape
	return false


## The hand steers the pin by its centre. Find the contact just beyond
## its 1 mm sweep clearance using the same hull as the return path.
func contact_normal(grip: Transform3D) -> Vector3:
	grip.origin -= grip.basis.y * (HEIGHT_M * 0.5)
	_query.transform = grip * _hull.transform
	_query.collision_mask = SERVICE_MASK
	_query.margin = 0.003
	var contact := get_world_3d().direct_space_state.get_rest_info(_query)
	return contact.get("normal", Vector3.ZERO)


## Only the tongs and closed holder jaws exert a gripping reaction.
## A transfer through a guide changes ownership but never pins the body.
func carry(node: Node3D, offset: Transform3D, new_state: State) -> void:
	detach(new_state)
	shark_return = false
	if node == null or state not in [State.HOLDER, State.GRIPPED]:
		return
	carrier_node = node
	carrier_offset = offset
	collision_layer = PhysicsLayers.CARRIED_PIN
	collision_mask = PhysicsLayers.WORLD | PhysicsLayers.BALL | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
	if not get_parent() is PinDeck:
		collision_mask |= PhysicsLayers.PINS
	var grip := HOLDER_GRIP if state == State.HOLDER else TONG_GRIP
	_support = PinSupport.new(self, grip, node, offset, state == State.HOLDER and get_parent() is PinDeck)
	_update_friction()


## The closed pads press square to the pin on the slope under its head.
## To slide out toward the sole the pin must wedge them apart against
## their springs and the friction. Back toward the neck it slides easier.
func _update_friction() -> void:
	if state != State.HOLDER:
		return
	var pressure := 48.0
	if holder_jaws != null:
		pressure = holder_jaws.force_n(0) + holder_jaws.force_n(1)
	var down := clampf(global_basis.y.y, -1.0, 1.0)
	var bed := mass * get_gravity().length() * sqrt(1.0 - down * down)
	var friction := physics_material_override.friction
	var out := pressure * tan(atan(friction) + atan(neck_slope))
	var back := pressure * maxf(0.0, tan(atan(friction) - atan(neck_slope)))
	# The joint's friction limit is the same both ways. The rest is lift.
	_support.set_friction((out + back) * 0.5 + friction * bed, (out - back) * 0.5)


func follow_carrier() -> void:
	if _support == null:
		return
	if not is_instance_valid(carrier_node):
		_drop_from_support()
		return
	var grip := HOLDER_GRIP if state == State.HOLDER else TONG_GRIP
	var limit := HOLDER_LIMIT if state == State.HOLDER else TONG_LIMIT
	if holder_jaws != null:
		limit = holder_jaws.retention(limit)
	if Engine.is_in_physics_frame() and _impact_at(grip).slide(global_basis.y).length() > limit:
		_drop_from_support()
		return
	_update_friction()
	_support.advance(self)


## A tray assignment is observational. Jolt resolves the moving contact.
func ride_shovel() -> void:
	if _riding:
		return
	detach(State.PATH)
	shark_return = false
	_riding = true


func fall_from_shovel() -> void:
	detach(State.PIT)


## Travel through the holder's pads in metres, positive toward the sole.
func holder_slip() -> float:
	return _support.slip(self) if _support != null else 0.0


## Radius of the pin at a height above its sole, and how fast it grows there.
static func outline(height: float) -> Vector2:
	for i: int in range(1, PROFILE.size()):
		var a := PROFILE[i - 1]
		var b := PROFILE[i]
		if height <= b.x:
			return Vector2(lerpf(a.y, b.y, inverse_lerp(a.x, b.x, height)), (b.y - a.y) / (b.x - a.x))
	return Vector2.ZERO


func _drop_from_support() -> void:
	var former_state := state
	var former_spot := spot
	spot = 0
	detach(State.DECK)
	shark_return = true
	var deck := get_parent() as PinDeck
	if deck != null:
		deck.on_pin_slipped(self, former_state, former_spot)


## Jolt already resolved this impact. Check the impulse at the grip
## for mechanical breakaway without applying it a second time.
func _impact_at(grip: float) -> Vector3:
	var info := PhysicsServer3D.body_get_direct_state(get_rid())
	if info == null or info.get_contact_count() == 0:
		return Vector3.ZERO
	var pivot := info.transform * (Vector3.UP * grip)
	var impulse := Vector3.ZERO
	for i: int in info.get_contact_count():
		var other := info.get_contact_collider_object(i) as RigidBody3D
		if other == null or other.freeze or other.sleeping:
			continue
		var arm := info.get_contact_local_position(i) - pivot
		impulse += arm.cross(info.get_contact_impulse(i))
	return impulse


func _clear_support() -> void:
	holder_jaws = null
	_riding = false
	carrier_node = null
	if _support != null:
		_support.release()
		_support = null


func _exit_tree() -> void:
	_clear_support()


## Retain actual Jolt velocity, spin and pose on release.
func detach(new_state: State) -> void:
	_clear_support()
	collision_layer = PhysicsLayers.PINS
	collision_mask = FREE_MASK
	state = new_state
	freeze = false
	sleeping = false


## The mechanic takes over the grip without changing the motion of the pin.
func grasp() -> void:
	if state == State.SHARK or state == State.OUT_OF_PLAY:
		shark_return = true
	detach(State.HELD)
	spot = 0
	collision_layer = PhysicsLayers.HELD_PIN
	collision_mask = SERVICE_MASK


## Park a fixture during setup. Live pickups use grasp().
func hold() -> void:
	grasp()
	freeze = true
	collision_layer = 0
	collision_mask = 0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


## Explicit setup, maintenance and checkpoint placement only.
func place(world: Transform3D) -> void:
	_clear_support()
	global_transform = world


## Drops the pin as a free dynamic body at `world` (its base on the deck), at rest.
func release_at(world: Transform3D, new_state: State = State.DECK) -> void:
	_clear_support()
	carrier_node = null
	collision_mask = SERVICE_MASK if state == State.HELD and spot == 0 else FREE_MASK
	state = new_state
	global_transform = world
	collision_layer = PhysicsLayers.PINS
	freeze = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	sleeping = false


## Clearance for a base-first drop into the sleeve. A pin can turn
## around its own axis in the hand without changing its fit.
static func at_sock(pose: Transform3D, entry: Transform3D) -> bool:
	return pose.origin.distance_to(entry.origin) < 0.002 and pose.basis.y.angle_to(entry.basis.y) < 0.006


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
