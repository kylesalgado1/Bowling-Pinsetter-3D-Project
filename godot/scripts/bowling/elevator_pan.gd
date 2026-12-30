extends Node3D
## Bridge, roller guides and shutter at the end of the pit belt.
## Coordinates refer to the top of the sheet at the elevator's lower tangent. Travel is -Z.
# The comb fingers carry the belly until the teeth of a rising
# shovel pass between them. All measurements are relative to the
# upper surface of the conveyor at the rear roller.
const Link := preload("res://scripts/mechanics/shaft_link.gd")
const Surfaces := preload("res://scripts/game/surface_library.gd")
const TOOTH_PITCH := 0.036
const HALF_TEETH := 6
const SLOT := 0.010
const START_Z := 0.108
const END_Z := 0.023
const DROP := 0.007
# Lower guard access, measured up from the comb. The release linkage
# raises the inner shutter behind the fixed upper plate (estimates).
const SILL_HEIGHT := 0.085
const ACCESS_TOP := 0.350
const GUIDE_TOP := 1.690
const GUIDE_SIZE := Vector3(0.444, GUIDE_TOP, 0.004)
const GUIDE_CENTER := Vector3(0, GUIDE_TOP * 0.5, -0.079)
const WIDTH := 0.392
const APRON_END_Z := 0.032
const BAND_HALF_WIDTH := 0.720
const GAUGE := 0.0015
const SLOPE := atan(DROP / (START_Z - END_Z))
const NORMAL := Vector3(0, cos(SLOPE), -sin(SLOPE))
# The cushion leaves 130 mm above the sheet for a 121 mm belly.
const FOOT_RISE := 0.0065
const FOOT_DEPTH := 0.038 # includes half the 6 mm upright
const TOE := Vector2(0.020, 0.009)

static var _steel: Material
static var _paint: Material
var _contact: StaticBody3D
var _ramp: StaticBody3D
var _belt: RefCounted
var feet: StaticBody3D
var _guide: CollisionShape3D
var _shutter: Link
var _transfer: StaticBody3D
var _edge: RigidBody3D
var _sign: float


func mount(anchor: Vector3) -> void:
	global_position = anchor
	# Keep physics body creation after the lane pair's imported hardware.
	_build.call_deferred()


func is_surface(rid: RID) -> bool:
	return rid == support() or (_ramp != null and rid == _ramp.get_rid())


func support() -> RID:
	return _contact.get_rid() if _contact != null else RID()


func _build() -> void:
	_contact = StaticBody3D.new()
	_contact.name = "PanContact"
	_contact.collision_layer = PhysicsLayers.PIN_CONTACT
	_contact.collision_mask = 0
	_contact.physics_material_override = PhysicsMaterial.new()
	_contact.physics_material_override.friction = 0.035
	add_child(_contact)
	if _steel == null:
		_steel = Surfaces.part("machined_steel")
		_paint = Surfaces.part("painted_steel")

	var start := Vector3(0, 0, START_Z)
	var end := Vector3(0, -DROP, END_Z)
	_belt = (get_parent() as PinDeck).belts
	var lead := StaticBody3D.new()
	lead.name = "Infeed"
	lead.collision_layer = PhysicsLayers.PIN_CONTACT
	lead.collision_mask = 0
	lead.physics_material_override = PhysicsMaterial.new()
	add_child(lead)
	_plate("FeedRamp", (start + end) * 0.5, WIDTH, start.distance_to(end), Basis(Vector3.RIGHT, -SLOPE), lead)
	_ramp = lead
	_belt.motor.mount(lead, start.direction_to(end), 0.08, 3.5)
	var span := BAND_HALF_WIDTH - WIDTH * 0.5
	for side: float in [-1.0, 1.0]:
		var x := side * (BAND_HALF_WIDTH - span * 0.5)
		var label := "Left" if side < 0 else "Right"
		var top := Vector3(x, 0, (START_Z + APRON_END_Z) * 0.5)
		_plate(label + "Apron", top, span, START_Z - APRON_END_Z, Basis.IDENTITY)
		# Recess the painted channel behind the folded edge, clear of the
		# passing shovel and the pin rolling in from the deflector.
		var rail := Vector3(x + side * 0.026, -GAUGE - 0.008, APRON_END_Z + 0.009)
		_box(label + "ApronRail", Transform3D(Basis.IDENTITY, rail), Vector3(span - 0.060, 0.016, 0.014), _paint)
	_deflector_feet()
	_comb()
	_guide_rails()


func _guide_rails() -> void:
	# The crossmember stands 55 mm in front of the pin centreline.
	# Inclined strips gently rotate a skewed end before it reaches it.
	# They begin above a pin that stands upright on the band (0.38 m).
	# Any lower, its head catches under them and it blocks the comb.
	var start := Vector3(0, 0.74, 0.205)
	var end := Vector3(0, 1.080, 0.052)
	var top := Vector3(0, 1.446, 0.052)
	var slope := start.direction_to(end)
	# Keep the entrance and the two outside strips smooth. A short
	# directional lining on the centre strip brakes a falling pin.
	var foot := start + slope * 0.040
	_belt.motor.mount_facing(_contact, to_global(foot), slope)
	var facing := StandardMaterial3D.new()
	facing.albedo_color = Color("434442")
	facing.roughness = 0.93
	var axis := Basis(Vector3.RIGHT, slope, Vector3.RIGHT.cross(slope))
	var length_m: float = _belt.motor.FACING_LENGTH_M
	var width_m: float = _belt.motor.FACING_WIDTH_M
	# Coat the inner surface of the 4 mm steel. Both share one contact face.
	var at := foot + slope * (length_m * 0.5) - axis.z * 0.002
	_box("GuideFacing", Transform3D(axis, at), Vector3(width_m, length_m, 0.0005), facing)
	for x: float in [-0.130, 0.0, 0.130]:
		# Round the lower corner of the 4 mm plate. A sharp corner
		# against a tilted pin base can flip the contact normal and
		# make Jolt separate the pin through its entire belly.
		_solid("Aligner", Transform3D(axis, (start + end) * 0.5 + Vector3.RIGHT * x),
			Vector3(0.12, start.distance_to(end), 0.004), _steel, _contact, false, 0.0004)
		_solid("Throat", Transform3D(Basis.IDENTITY, (end + top) * 0.5 + Vector3.RIGHT * x),
			Vector3(0.12, end.distance_to(top), 0.004), _steel, _contact)
	_edge_roll()
	var from := Vector3(0, 1.443, 0.053)
	var to := Vector3(0, 1.332, 0.197)
	var downhill := from.direction_to(to)
	var slide := Basis(Vector3.RIGHT, downhill.cross(Vector3.RIGHT), downhill)
	var channel := StaticBody3D.new()
	channel.name = "TransferLip"
	channel.physics_material_override = PhysicsMaterial.new()
	channel.physics_material_override.friction = 0.035
	channel.collision_layer = PhysicsLayers.PIN_CONTACT
	channel.collision_mask = 0
	add_child(channel)
	_plate("TransferLip", (from + to) * 0.5, 0.092, from.distance_to(to), slide, channel)
	_belt.motor.mount(channel, downhill, 0.70, 3.0)
	_transfer = channel


func _edge_roll() -> void:
	_sign = 1.0 if (get_parent() as PinDeck)._number % 2 else -1.0
	_edge = RigidBody3D.new()
	_edge.name = "LipRoller"
	_edge.mass = 1.7
	_edge.collision_layer = PhysicsLayers.PIN_CONTACT
	_edge.collision_mask = 0
	_edge.axis_lock_linear_x = true
	_edge.axis_lock_linear_y = true
	_edge.axis_lock_linear_z = true
	_edge.axis_lock_angular_x = true
	_edge.axis_lock_angular_y = true
	_edge.gravity_scale = 0.0
	# Low enough that a ball at rest on the band reaches the closed panel without climbing it.
	_edge.position = Vector3(_sign * 0.724, -0.021, 0.400)
	var rubber := PhysicsMaterial.new()
	rubber.rough = true
	rubber.friction = 0.95
	rubber.absorbent = true
	rubber.bounce = Pin.BOUNCE
	_edge.physics_material_override = rubber
	var tire := CylinderShape3D.new()
	tire.radius = 0.023
	tire.height = 0.37
	tire.margin = 0.001
	var shape := CollisionShape3D.new()
	shape.shape = tire
	shape.rotation.x = PI / 2.0
	_edge.add_child(shape)
	var roll := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = tire.radius
	cylinder.bottom_radius = tire.radius
	cylinder.height = tire.height
	cylinder.material = _paint
	roll.mesh = cylinder
	roll.rotation.x = PI / 2.0
	_edge.add_child(roll)
	add_child(_edge)


## A folded return at the foot of each red flare. The shovel ramp's
## exclusion must never hide the kick surface from a physical pin.
func _deflector_feet() -> void:
	var deck := get_parent() as PinDeck
	if deck == null:
		return
	feet = StaticBody3D.new()
	feet.name = "DeflectorFeet"
	feet.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.mounted_id(PinDeck.ELEVATOR, deck._number))
	feet.collision_layer = PhysicsLayers.WORLD
	feet.collision_mask = 0
	feet.physics_material_override = PhysicsMaterial.new()
	feet.physics_material_override.friction = 0.08
	add_child(feet)
	for side: float in [-1.0, 1.0]:
		var label := "Left" if side < 0 else "Right"
		var mirror := Vector3(side, 1, 1)
		var inner := to_local(deck.spots[1].origin + mirror * PinDeck.DEFLECTOR_INNER)
		var outer := to_local(deck.spots[1].origin + mirror * PinDeck.DEFLECTOR_OUTER)
		# Close the gap below the upright with a narrow inset fold.
		outer.y = inner.y
		var edge := (outer - inner) * side
		var front := edge.cross(Vector3.UP).normalized()
		var heel := (inner + outer) * 0.5
		heel.y *= 0.5
		_solid(label + "Fold", Transform3D(Basis(edge.normalized(), Vector3.UP, front), heel),
			Vector3(edge.length(), inner.y + GAUGE, 0.004), _paint, feet)
		inner.y = 0.0003 # just clear of the flat apron
		outer.y = FOOT_RISE
		var across := inner.direction_to(outer) * side
		var slope := Basis(across, front.cross(across), front)
		var width := inner.distance_to(outer)
		var lip := (inner + outer) * 0.5 + front * FOOT_DEPTH
		_plate(label + "Foot", lip - front * (FOOT_DEPTH * 0.5), width, FOOT_DEPTH, slope, feet)
		# The leading edge dives under the moving sheet so a surplus
		# pin can roll back onto it without crossing a vertical step.
		var bevel := slope.rotated(across, TOE.angle())
		_plate(label + "Toe", lip + bevel.z * (TOE.length() * 0.5), width, TOE.length(), bevel, feet)


## A standing 4 mm sheet between two points of the floor plan, from height span.x to span.y.
func _upright(label: String, from: Vector3, to: Vector3, side: float, span: Vector2, body: PhysicsBody3D, use_faces: bool) -> void:
	var near := Vector3(side * from.x, 0.0, from.y)
	var far := Vector3(side * to.x, 0.0, to.y)
	var axis := near.direction_to(far) * side
	var middle := (near + far) * 0.5 + Vector3.UP * ((span.x + span.y) * 0.5)
	_solid(label, Transform3D(Basis(axis, Vector3.UP, axis.cross(Vector3.UP)), middle),
		Vector3(near.distance_to(far), span.y - span.x, 0.004), _paint, body, use_faces)


## The incoming edge is flush with the belt. All sheet thickness lies below
## the running face, including at the joint between the aprons and ramp.
func _plate(label: String, top: Vector3, width: float, length: float, axis: Basis, body: PhysicsBody3D = null) -> void:
	var pose := Transform3D(axis, top - axis.y * (GAUGE * 0.5))
	var size := Vector3(width, GAUGE, length)
	_solid(label, pose, size, _paint if body else _steel, body if body else _contact)


func _solid(label: String, pose: Transform3D, size: Vector3, material: Material, body: PhysicsBody3D,
		use_faces := false, margin := 0.00005) -> CollisionShape3D:
	var face := _box(label, pose, size, material)
	if body is RigidBody3D:
		face.reparent(body, false)
	var shape := CollisionShape3D.new()
	if use_faces:
		shape.shape = face.mesh.create_trimesh_shape()
	else:
		var plate := BoxShape3D.new()
		plate.size = size
		plate.margin = margin
		shape.shape = plate
	shape.transform = pose
	body.add_child(shape)
	return shape


func _box(label: String, pose: Transform3D, size: Vector3, material: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = box
	part.transform = pose
	add_child(part)
	return part


## The rear guide keeps the pin out of the descending run. Its front
## face sits 17 mm behind the shaft, outside the 11.5 mm hub radius.
## Every tooth passes a steel finger with 2 mm clearance on each side.
func _comb() -> void:
	# The access shutter rides behind the sill and the upper guide.
	# Its moving face is a separate solid throughout the stroke.
	var upper := GUIDE_SIZE
	upper.y = GUIDE_TOP - ACCESS_TOP
	var center := Vector3(0, ACCESS_TOP + 0.5 * upper.y, GUIDE_CENTER.z)
	_guide = _solid("RearGuide", Transform3D(Basis.IDENTITY, center), upper, _steel, _contact)
	var lower := GUIDE_SIZE
	lower.y = SILL_HEIGHT + 0.050
	center.y = SILL_HEIGHT - 0.5 * lower.y
	_solid("RearSill", Transform3D(Basis.IDENTITY, center), lower, _steel, _contact)
	var shutter := GUIDE_SIZE
	shutter.y = ACCESS_TOP - SILL_HEIGHT
	center.y = (ACCESS_TOP + SILL_HEIGHT) * 0.5
	center.z -= 0.0002
	_shutter = Link.new()
	_shutter.name = "AccessShutter"
	_shutter.position = center
	_shutter.collision_layer = PhysicsLayers.PIN_CONTACT
	_shutter.collision_mask = 0
	_shutter.physics_material_override = _contact.physics_material_override
	_shutter.axis_lock_linear_x = true
	_shutter.axis_lock_linear_z = true
	_shutter.lock_rotation = true
	var panel := CollisionShape3D.new()
	var panel_shape := BoxShape3D.new()
	panel_shape.size = shutter
	panel_shape.margin = 0.0001
	panel.shape = panel_shape
	_shutter.add_child(panel)
	add_child(_shutter)
	var visible_plate := _box("Slide", Transform3D.IDENTITY, shutter, _steel)
	visible_plate.reparent(_shutter, false)
	_shutter.install(1.5, 0.042, _shutter.transform)
	var deck := get_parent() as PinDeck
	if deck != null and deck._controller != null:
		var view := deck._controller.machine_view(deck._number)
		if view != null and view.rear_guard != null:
			view.rear_guard.slide_changed.connect(_open_access)
			if not view.rear_guard.core_mounted():
				_open_access(1.0)
	for i: int in range(-HALF_TEETH, HALF_TEETH):
		var x := (i + 0.5) * TOOTH_PITCH
		var root := Vector3(x, -DROP, END_Z)
		var tip := Vector3(x, -0.015, -0.039)
		var side := tip.direction_to(root)
		_plate("RampFinger", (root + tip) * 0.5, SLOT - 0.004, root.distance_to(tip),
			Basis(Vector3.RIGHT, side.cross(Vector3.RIGHT), side))
	# The low flares run on beyond the red uprights to the side walls (OSM 5-15).
	# They close the gap behind the uprights so a glancing pin can roll back, and
	# no pin can hook its end there. They are plain steel. The clutch still feels
	# what leans on them. The 6 mm gap over the band (OSM 5-15) is left out. Pins
	# pass under the cushion to the shovels (OSM 1-6). On the side of the ball door
	# the flare stays behind the cushion, so that a pin beside the door can do so
	# there as well, behind a ball that waits.
	var door := 1.0 if (get_parent() as PinDeck)._number % 2 == 1 else -1.0
	# The protector ring of the ball door (OSM 5-8 and 5-9) stands beside the cushion
	# board, 5 mm from its end and 5 mm behind its front. Its height is an estimate.
	_solid("ProtectorRing", Transform3D(Basis.IDENTITY, Vector3(door * 0.7595, 0.275, 0.2325)),
		Vector3(0.059, 0.29, 0.004), _paint, feet)
	for side: float in [-1.0, 1.0]:
		var plate := StaticBody3D.new()
		plate.name = "LeftFlare" if side < 0.0 else "RightFlare"
		plate.set_meta(ComponentRegistry.META_COMPONENT, feet.get_meta(ComponentRegistry.META_COMPONENT))
		plate.collision_layer = PhysicsLayers.WORLD
		plate.collision_mask = 0
		add_child(plate)
		# Floor plan in metres: distance from the centreline, distance from the rear of the
		# pit, and the height of the flare up to there.
		var plan: Array[Vector3] = [Vector3(0.216, 0.049, 0.0), Vector3(0.690, 0.2334, 0.120), Vector3(0.752, 0.2575, 0.070)]
		var shoe: Array[Vector3] = [plan[0], Vector3(0.470, 0.148, 0.0)]
		if side == door:
			plan = [plan[0], Vector3(0.620, 0.123, 0.120), Vector3(0.7905, 0.127, 0.120)]
			shoe = plan
		# Use the actual faces of the 4 mm sheet. At a grazing angle a
		# convex contact can select the far edge and bury the pin in steel.
		for i: int in range(1, plan.size()):
			_upright("Flare%d" % i, plan[i - 1], plan[i], side, Vector2(0.0, plan[i].z), plate, true)
		# Smooth shoe behind the cushion closes the ledge over the flare.
		for i: int in range(1, shoe.size()):
			_upright("Shoe%d" % i, shoe[i - 1], shoe[i], side, Vector2(0.120, 0.480), feet, false)
		plate.physics_material_override = feet.physics_material_override.duplicate()
		_belt.motor.mount(plate, Vector3.LEFT * side, 0.0, 5.0)
		plate.physics_material_override.friction = feet.physics_material_override.friction


func _physics_process(_delta: float) -> void:
	if _belt == null:
		return
	var deck := get_parent() as PinDeck
	var speed := deck._pit_speed(global_position) if not deck.driver.paused and deck._drive_runs(PinDeck.ELEVATOR) else 0.0
	var feed := deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR) and not deck.driver.paused
	var upper := deck.belts.speed(_transfer.global_position, false, PinDeck.PATH_SPEED * deck._lift.drive_ratio())
	_belt.motor.drive(_transfer, upper * 0.52 if feed else 0.0)
	_edge.apply_torque(Vector3.BACK * clampf((_sign * speed * 23.0 - _edge.angular_velocity.z) * 0.04, -0.45, 0.45))
	# Downshift the short ramp while the outer rollers unload the
	# centre. Keep feeding toward the comb.
	_belt.motor.drive(_ramp, speed * (0.08 if _belt.motor.relief_engaged else 0.55))


## The latch pulls the shutter into a pocket in the guide. Only the
## exposed face bears on pins. Keep the steel sill below it on the comb.
func _open_access(fraction: float) -> void:
	# The lock rods set the bearing height. Pin load and inertia act
	# on the moving plate, including when the handle reverses.
	_shutter.seat.origin.y = (ACCESS_TOP + SILL_HEIGHT) * 0.5 + fraction * (ACCESS_TOP - SILL_HEIGHT)
