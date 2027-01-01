extends RigidBody3D
## A shovel pivots about the roller carried by the chain. The axle
## constrains translation. The guide, gravity and load supply the torque.
const Pan := preload("res://scripts/bowling/elevator_pan.gd")
const INERTIA := 0.006 # estimated about the shaft, kg m²
const FOLLOWER := 0.040
const STIFFNESS := 220.0 # N m/rad at the guide track
const DAMPING := 2.0 * sqrt(INERTIA * STIFFNESS)
const LIMIT := 5.10 # N m, finite roller force
# The roller and the flight share one body. The two chain strands
# pull on the shaft through compliant bushes. A pin trapped against
# the frame can deflect the shaft and load the drive.
const BUSH_K := 12500.0 # N/m
const BUSH_D := 208.0 # N s/m
const STRAND_LIMIT := 105.0 # N at the axle
const LOW_RAMP_END_M := 0.105
const BACKUP_START_M := 0.120 # Roller clears the ramp by 15 mm.
# The comb lever must engage by full clutch slip. Beyond that point
# a braced axle can stop advancing before it ever reaches the lever.
const TRIP_STRETCH_M := 0.006
const BACKUP_DAMPING_S := 0.20
const BACKUP_LIMIT := 5.0 # N m at the low guide, estimated.
var preload_fraction := 0.0
var _bearing: Vector3
var _previous: Vector3
var traction := 0.0
var _backup_pressure := 0.0
var _visual: MeshInstance3D
var _level: Basis
var _cam: float
var _ejector: float
var _top: float
var _back: float
var _bottom: float
var _radius: float
static var _steel: PhysicsMaterial
static var _tooth: BoxShape3D
static var _bead: ConvexPolygonShape3D


func mount(lift: ElevatorDrive, flight: Dictionary, cam: float, ejector: float) -> void:
	_visual = flight.node
	_level = Basis(Vector3.RIGHT, -deg_to_rad(flight.rest_angle)) * flight.rest.basis
	_radius = lift._radius
	_top = lift._length * 0.5 - PI * _radius
	_back = lift._length * 0.5
	_bottom = _back + _top
	_cam = cam
	_ejector = ejector
	name = "Pivot_" + String(_visual.name)
	set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(_visual))
	for old: StaticBody3D in _visual.find_children("*", "StaticBody3D", true, false):
		old.collision_layer = 0
		old.collision_mask = 0
	collision_layer = PhysicsLayers.PIN_CONTACT
	collision_mask = PhysicsLayers.PINS | PhysicsLayers.BALL | PhysicsLayers.HELD_PIN | PhysicsLayers.LOOSE
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.BACK * 0.023 # mass of the teeth forward of the shaft
	mass = 1.85
	max_contacts_reported = 8
	inertia = Vector3(INERTIA, 0.04, 0.04)
	axis_lock_linear_x = true
	axis_lock_angular_y = true
	axis_lock_angular_z = true
	# The steel contact dissipates most of the pin's normal rebound.
	# A lower sliding resistance lets a glancing second pin roll away.
	if _steel == null:
		_steel = PhysicsMaterial.new()
		_steel.friction = 0.22
		_steel.bounce = 0.42
		_steel.absorbent = true
	physics_material_override = _steel
	_teeth()
	initialize(_visual.global_transform)


## The original closed triangle mesh cannot be used for a moving body.
## Match each finger and rolled lip independently, leaving the comb open.
func _teeth() -> void:
	if _tooth == null:
		_tooth = BoxShape3D.new()
		_tooth.size = Vector3(Pan.TOOTH_PITCH - Pan.SLOT, 0.006, 0.057)
		_tooth.margin = 0.0001
		var points := PackedVector3Array()
		for sign_x: int in [-1, 1]:
			for i: int in 16:
				var arc := Vector2.from_angle(i * PI / 8.0) * 0.008
				points.append(Vector3(sign_x * _tooth.size.x * 0.5, arc.y, arc.x))
		_bead = ConvexPolygonShape3D.new()
		_bead.points = points
		_bead.margin = 0.0001
	var base := BoxShape3D.new()
	base.size = Vector3(0.45, 0.006, 0.012)
	_solid(base, Vector3(0, 0, 0.010))
	for i: int in range(1 - Pan.HALF_TEETH, Pan.HALF_TEETH):
		_solid(_tooth, Vector3(i * Pan.TOOTH_PITCH, 0, 0.0445))
		_solid(_bead, Vector3(i * Pan.TOOTH_PITCH, 0, 0.073))


func _solid(solid: Shape3D, at: Vector3) -> void:
	var shape := CollisionShape3D.new()
	shape.shape = solid
	shape.position = at
	add_child(shape)


func initialize(pose: Transform3D) -> void:
	_bearing = pose.origin
	_previous = _bearing
	traction = 0.0
	_backup_pressure = 0.0
	global_transform = Transform3D(pose.basis * _level.inverse(), pose.origin)
	_visual.global_transform = pose
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	sleeping = false


## The pose in which a wedged pin holds this shovel back: turned to this
## angle, the hub this far from its bearing.
func lean_on(angle: float, offset: Vector3) -> void:
	global_transform = Transform3D(Basis(Vector3.RIGHT, angle), _bearing + offset)


func drive_axle(point: Vector3) -> void:
	_bearing = point


# The roller has a few millimetres of working compliance before the
# drive clutch slips. A blocked pan cannot store a full pitch of travel.
func extension() -> float:
	if get_contact_count() == 0:
		return 0.0
	return _bearing.y - global_position.y


## The same lag past the top of the lifting run, along the chain's travel.
func lag(travel: Vector3) -> float:
	return (_bearing - global_position).dot(travel) if get_contact_count() > 0 else 0.0


func _pull(delta: float) -> void:
	var arm := global_basis * center_of_mass
	var velocity := linear_velocity - angular_velocity.cross(arm)
	var error := _previous - global_position
	var speed := (_bearing - _previous) / delta
	_previous = _bearing
	var force := BUSH_K * error + BUSH_D * (speed - velocity) - mass * get_gravity()
	traction = clampf(force.y, -STRAND_LIMIT, STRAND_LIMIT)
	# Force at the hub, offset from the pan's centre of mass. Jolt
	# integrates translation and the resulting moment together.
	apply_force(force.limit_length(STRAND_LIMIT), Vector3.ZERO)


## The lever rides the straight rail, the small high spot on the ejector
## and the two faces of the top cam. On the return there is no track
## between the upper drive shaft and the foot of the elevator.
func _guide(s: float) -> float:
	if s < _top:
		var arm := s - _cam
		var nose := maxf(0.0, 1.0 - absf(arm) / (0.068 if arm < 0.0 else 0.080))
		var lift := FOLLOWER * sin(deg_to_rad(37.0)) * nose
		var dx := absf(s - _ejector)
		if dx < 0.012:
			lift -= sqrt(0.0255 ** 2 - dx ** 2) - 0.0225
		# The chain-side rail lifts the outer rolled edge once clear of
		# the slotted pickup deck. The low side of the pan is against the
		# rear guide so gravity rolls the load into the pocket.
		var rise := smoothstep(0.032, 0.152, s)
		var fall := 1.0 - smoothstep(_cam - 0.200, _cam - 0.08, s)
		# As the faster sprocket takes up, a second cam puts more
		# preload on the follower earlier. An oblique pin can roll
		# in before it catches the shoe. A heavy load can still
		# overcome the follower and spill back onto the sheet.
		var steep := deg_to_rad(16.0) * smoothstep(0.018, LOW_RAMP_END_M, s)
		return asin(lift / FOLLOWER) - lerpf(deg_to_rad(6.0) * rise, steep, preload_fraction) * fall
	if s < _back + 0.10:
		return -minf(deg_to_rad(80.0), (s - _top) / (_back - _top) * deg_to_rad(50.0))
	if s < _bottom - 0.060:
		return INF
	var remaining := _bottom + PI * _radius / 3.0 - s
	return asin(clampf(remaining / (0.060 + PI * _radius / 3.0), 0.0, 1.0))


func step(s: float, dt: float, flipped: bool) -> void:
	_pull(dt)
	_visual.global_transform = Transform3D(global_basis * _level, global_position)
	var angle := rotation.x
	var omega := angular_velocity.x
	var stop := ElevatorDrive.FLIP_DEG * PI / 180.0 if flipped else _guide(s)
	var moment := -0.085 * omega
	if is_finite(stop):
		# The follower preload balances the empty pan at the rail.
		var preload_torque := mass * get_gravity().length() * center_of_mass.z * cos(stop)
		var drag := DAMPING + dt * STIFFNESS
		moment = (STIFFNESS * angle_difference(angle, stop) - drag * omega) / (1.0 + dt * drag / INERTIA) - preload_torque
	# The spring-loaded follower can leave its guide under an
	# opposing load. Weight rolls an overloaded pan out of the way.
	var capacity := _follower_capacity(s, extension(), dt)
	if absf(moment) > 0.00001:
		apply_torque(Vector3.RIGHT * clampf(moment, -capacity, capacity))


## Fraction of drive lost to slip as the loaded axle lags the chain.
static func clutch_slip(stretch: float) -> float:
	return smoothstep(0.0032, TRIP_STRETCH_M, stretch)


func _follower_capacity(s: float, stretch: float, dt: float) -> float:
	# The lower follower yields first. Under sustained pressure a
	# damped second spring loads the roller against the guide. It only
	# changes the available torque. The pin can still hold the pan down.
	_backup_pressure = lerpf(_backup_pressure, clutch_slip(stretch), dt / (BACKUP_DAMPING_S + dt))
	if s >= _cam - 0.200:
		return LIMIT
	var low := s < 0.60
	var capacity := lerpf(3.15 if low else LIMIT, 0.5, smoothstep(0.00335, 0.0055, stretch))
	# The second spring bears on the straight section of the guide.
	# Keep it clear while the teeth are still passing through the comb.
	if low and s >= BACKUP_START_M:
		capacity = lerpf(capacity, BACKUP_LIMIT, smoothstep(0.76, 0.96, _backup_pressure))
	return capacity
