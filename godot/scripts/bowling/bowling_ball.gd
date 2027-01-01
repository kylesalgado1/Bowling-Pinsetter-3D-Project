class_name BowlingBall
extends RigidBody3D
## A bowling ball (SPEC section 5): real ball-pin collisions through the physics engine, and a
## lane-contact friction model that gives the skid, hook and roll phases of a delivery.
##
## Lane friction (gameplay_assumption: oil pattern and coefficients have no source in the
## documents): the contact point slides with v_c = v + w x r (r from the centre to the contact);
## sliding friction mu * m * g opposes it, applied at the contact (so it also changes the spin).
## The ball-only rolling surface has zero native friction so its oil can vary
## by board and distance. Jolt resolves gutters, other floors and impacts.

const GROUP := &"bowling_balls"
const WEIGHTS_LB: Array[int] = [6, 8, 10, 12, 14, 16]
## ball.diameter (USBC, assets/dimensions.json).
const DIAMETER_M: float = 0.217043
const RADIUS_M: float = DIAMETER_M / 2.0
## ball.weight_<n>lb (USBC, assets/dimensions.json), kg.
const MASS_BY_WEIGHT: Dictionary = {6: 2.7215542, 8: 3.628739, 10: 4.5359237, 12: 5.4431084, 14: 6.3502932, 16: 7.2574779}
## gameplay_assumption: a typical house pattern of about 40 ft (12.2 m) of oil.
const OIL_LENGTH_M: float = 12.19
const OIL_PATTERNS: Array[String] = ["House", "Short", "Long"]
const OIL_LENGTHS: Array[float] = [OIL_LENGTH_M, 10.06, 14.02]
## Approximate cover response. The house setting retains the original
## friction and drag. The other finishes model different surface grip.
const COVERS: Array[String] = ["House", "Polished polyester", "Reactive resin"]
const COVER_GRIP: Array[float] = [1.0, 0.70, 1.25]
const COVER_DRAG: Array[float] = [1.0, 0.85, 1.15]
## Weight block: the difference between the largest and the smallest radius
## of gyration. USBC allows at most 0.060 in. The values are estimates for a
## house ball, a spare ball and a hook ball (docs/NATIVE_BODIES.md).
const CORE_DIFFERENTIAL_M: Array[float] = [0.010 * 0.0254, 0.010 * 0.0254, 0.048 * 0.0254]
## How readily the cover takes oil from the lane, against the house cover.
const COVER_UPTAKE: Array[float] = [1.0, 0.6, 2.0]
const MU_OIL: float = 0.04
const MU_DRY: float = 0.20
const GRAVITY: float = 9.81
## Rolling drag (m/s²) represents energy lost to contact deformation.
## The gutter has more than one point of support on the curved trough.
const ROLL_DRAG: float = 0.10
const GUTTER_DRAG: float = 0.28
const FLOOR_DRAG: float = 0.35
const BOARDS := 39
const OIL_CELL_M := 0.5
const OIL_ROWS := 32
## The ball counts as touching the lane when its centre is this close to radius above it.
const CONTACT_TOLERANCE_M: float = 0.006
const CONTACT_OFFSET: Vector3 = Vector3.DOWN * RADIUS_M

## Each lane has its own oil film, shared by every ball on that floor.
class BoardOil:
	var pattern: int = 0
	var native := GsPhysics.create(&"GsBodies")
	var wear := PackedFloat32Array()

	func replace(cells: PackedFloat32Array) -> void:
		if native != null:
			native.set_wear(cells)
		else:
			wear = cells


var weight_lb: int = 14
var cover: int = 0
## A free ball that met the sweep stays in the world until collected.
## Keep this through sleep, carrying and subsequent releases of this body.
var struck_sweep := false
var oil_pattern: int:
	get:
		return _oil_by_lane[0].pattern
## World height of the lane surface (Blender z = 0 → Godot y = 0, ASSET_CONTRACT section 2).
var lane_surface_y: float = 0.0
## Lateral half-width of the playing surface (lane.width / 2): outside it the ball is in a gutter.
var lane_half_width: float = 0.52705
## The foul line's z (Godot) and the pit edge's z: the lane runs toward -z.
var foul_line_z: float = 0.0
var pit_edge_z: float = -19.1563625

var _mesh_root: Node3D = null
var _launch: Dictionary = {}
var _oil_by_lane: Array[BoardOil] = []
var _incoming := Vector3.ZERO
## The weight block and the oil on the cover (C++). Without the extension the
## ball rolls with a uniform core and keeps no oil.
var _core := GsPhysics.create(&"GsBall")
var _finish: BallFinish


func _init() -> void:
	for index: int in CenterBuilding.NEIGHBOUR_LANES + 1:
		_oil_by_lane.append(BoardOil.new())


static func create(weight: int) -> BowlingBall:
	var ball: BowlingBall = BowlingBall.new()
	ball.name = "Ball"
	ball.add_to_group(GROUP)
	ball.continuous_cd = true
	ball.can_sleep = true
	ball.max_contacts_reported = 8
	ball.collision_layer = PhysicsLayers.BALL
	ball.collision_mask = PhysicsLayers.WORLD | PhysicsLayers.PINS | PhysicsLayers.BALL | PhysicsLayers.SWEEP_BOARD | PhysicsLayers.BALL_STOP
	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = MU_DRY
	material.bounce = 0.05
	ball.physics_material_override = material
	var shape: CollisionShape3D = CollisionShape3D.new()
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = RADIUS_M
	shape.shape = sphere
	ball.add_child(shape)
	ball.set_weight(weight)
	return ball


func _ready() -> void:
	var lane := get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	if lane == null or lane.ball == null or lane.ball == self:
		return
	_oil_by_lane = lane.ball._oil_by_lane
	lane_surface_y = lane.ball.lane_surface_y
	lane_half_width = lane.ball.lane_half_width
	foul_line_z = lane.ball.foul_line_z
	pit_edge_z = lane.ball.pit_edge_z
	lane.use_rolling_surface(self)


## The imported ball without its collision body.
static func model_of(weight: int) -> Node3D:
	var scene := (load("res://assets/models/ball_%dlb.glb" % weight) as PackedScene).instantiate() as Node3D
	for body: Node in scene.find_children("*", "CollisionObject3D", true, false):
		body.get_parent().remove_child(body)
		body.free()
	return scene


## Changes the ball (mass and look). Only while the ball rests on the rack.
func set_weight(weight: int) -> void:
	if not MASS_BY_WEIGHT.has(weight):
		push_error("BowlingBall: no %d lb ball" % weight)
		return
	weight_lb = weight
	mass = float(MASS_BY_WEIGHT[weight])
	# Effective isotropic cores. A solid sphere would have I = 0.40 m r².
	# Approximate the heavier balls with a little more mass near the centre.
	var native := _oil_by_lane[0].native
	if native != null:
		inertia = Vector3.ONE * float(native.ball_moment(weight, mass, RADIUS_M))
	else:
		var core := lerpf(0.43, 0.37, inverse_lerp(6.0, 16.0, float(weight)))
		inertia = Vector3.ONE * (mass * RADIUS_M * RADIUS_M * core)
	if _mesh_root != null:
		_mesh_root.queue_free()
	var scene := model_of(weight)
	_mesh_root = scene
	add_child(scene)
	_set_core()
	_finish = BallFinish.new(scene, weight, cover)
	_finish.show_oil(_core)
	set_meta(ComponentRegistry.META_PROP, "ball_%dlb" % weight)


func ball_id() -> StringName:
	return StringName("ball_%dlb" % weight_lb)


func set_cover(index: int) -> void:
	cover = clampi(index, 0, COVERS.size() - 1)
	physics_material_override.friction = MU_DRY * COVER_GRIP[cover]
	_set_core()
	if _finish != null:
		_finish.set_cover(cover)


func _set_core() -> void:
	if _core != null:
		_core.setup(mass, RADIUS_M, inertia.x, CORE_DIFFERENTIAL_M[cover], COVER_GRIP[cover], COVER_UPTAKE[cover])


## How the hand holds the ball for this release. The weight block sits in the
## same place against the axis in every delivery, as it does in a drilled ball.
func grip(spin: Vector3, direction: Vector3) -> Basis:
	return _core.grip(spin, direction) if _core != null else global_basis


## The bowler wipes the cover before each delivery.
func wipe() -> void:
	if _core != null:
		_core.wipe()
		_finish.show_oil(_core)


## RPM, axis rotation and tilt specify the initial angular velocity. The
## guide and actual release start from exactly this vector.
func release_spin(direction: Vector3, rpm: float, rotation_angle: float, tilt: float) -> Vector3:
	var native := _oil_by_lane[0].native
	if native != null:
		return native.release_spin(direction, rpm, rotation_angle, tilt)
	var axis := Vector3.UP.cross(direction) * cos(rotation_angle) + direction * sin(rotation_angle)
	return (axis * cos(tilt) + Vector3.UP * sin(tilt)) * (rpm * TAU / 60.0)


## Only touched cells need to survive JSON. A cell is the share of film gone,
## or below zero the oil that balls carried there. The snapshot is independent
## of native availability and does not include transient solver contacts.
func save_surface() -> Dictionary:
	var lanes: Array = []
	for oil: BoardOil in _oil_by_lane:
		var cells: PackedFloat32Array = oil.native.get_wear() if oil.native != null else oil.wear
		var tracks: Array = []
		for i: int in cells.size():
			if cells[i] != 0.0:
				tracks.append(i)
				tracks.append(cells[i])
		lanes.append({"pattern": oil.pattern, "tracks": tracks})
	return {"cover": cover, "weight": weight_lb, "lanes": lanes}


static func _valid_integer(value: Variant, limit: int) -> bool:
	return (value is int or value is float) and value >= 0 and value < limit and value == floor(value)


static func valid_surface(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	if data.is_empty():
		return true # legacy save
	if not _valid_integer(data.get("weight"), 17) or not WEIGHTS_LB.has(int(data.weight)):
		return false
	if not _valid_integer(data.get("cover"), COVERS.size()) or not data.get("lanes") is Array:
		return false
	if data.lanes.size() != CenterBuilding.NEIGHBOUR_LANES + 1:
		return false
	for lane: Variant in data.lanes:
		if not lane is Dictionary or not _valid_integer(lane.get("pattern"), OIL_PATTERNS.size()):
			return false
		var tracks: Variant = lane.get("tracks")
		if not tracks is Array or tracks.size() % 2 != 0 or tracks.size() > 2 * BOARDS * OIL_ROWS:
			return false
		var previous := -1
		for j: int in range(0, tracks.size(), 2):
			if not _valid_integer(tracks[j], BOARDS * OIL_ROWS) or tracks[j] <= previous:
				return false
			previous = int(tracks[j])
			var amount: Variant = tracks[j + 1]
			if not (amount is int or amount is float) or not is_finite(amount) or absf(amount) > 1:
				return false
	return true


func restore_surface(snapshot: Dictionary) -> void:
	if snapshot.is_empty() or not valid_surface(snapshot):
		return
	if int(snapshot.weight) != weight_lb:
		set_weight(int(snapshot.weight))
	set_cover(int(snapshot.cover))
	for i: int in _oil_by_lane.size():
		var oil := _oil_by_lane[i]
		var tracks: Array = snapshot.lanes[i].tracks
		var cells := PackedFloat32Array()
		if not tracks.is_empty():
			cells.resize(BOARDS * OIL_ROWS)
		for j: int in range(0, tracks.size(), 2):
			cells[int(tracks[j])] = float(tracks[j + 1])
		oil.pattern = int(snapshot.lanes[i].pattern)
		oil.replace(cells)


## Shot setup reconditions the playable lane only. Service lanes retain
## their own house pattern and tracks. Changing weight preserves all four.
func set_oil_pattern(index: int) -> void:
	_oil_by_lane[0].pattern = clampi(index, 0, OIL_PATTERNS.size() - 1)
	_oil_by_lane[0].replace(PackedFloat32Array())


func _oil_cell(z: float, x: float) -> int:
	var board := clampi(floori((x / lane_half_width + 1.0) * 0.5 * BOARDS), 0, BOARDS - 1)
	var row := clampi(floori((foul_line_z - z) / OIL_CELL_M), 0, OIL_ROWS - 1)
	return row * BOARDS + board


## Sample world coordinates relative to the nearest lane centre. Approximate
## oil volume with a heavy centre and thinner outside boards.
## Feather the back end of the pattern. Only real passes can wear it.
func mu_at(z: float, x: float = 0.0) -> float:
	var distance := foul_line_z - z
	if distance < 0.0:
		return MU_DRY * COVER_GRIP[cover]
	var index := CenterBuilding.nearest_index(x)
	var local_x := x - CenterBuilding.center_for_index(index)
	var oil := _oil_by_lane[index]
	var length := OIL_LENGTHS[oil.pattern]
	if oil.native != null:
		return oil.native.friction(local_x, distance, lane_half_width, length, COVER_GRIP[cover])
	var outer := smoothstep(0.35, 0.97, absf(local_x) / lane_half_width)
	var film := 1.0 - smoothstep(length - 1.25, length + 1.25, distance)
	film *= 1.0 - 0.36 * outer
	if not oil.wear.is_empty():
		var worn := oil.wear[_oil_cell(z, local_x)]
		film = minf(1.0, film * (1.0 - maxf(worn, 0.0)) + maxf(-worn, 0.0))
	return lerpf(MU_DRY, MU_OIL, film) * COVER_GRIP[cover]


func _wear_track(index: int, z: float, local_x: float, travel: float) -> void:
	if z > foul_line_z or foul_line_z - z >= OIL_ROWS * OIL_CELL_M or travel <= 0.0:
		return
	var oil := _oil_by_lane[index]
	if oil.wear.is_empty():
		oil.wear.resize(BOARDS * OIL_ROWS)
	var cell := _oil_cell(z, local_x)
	# Gameplay assumption: about one percent of remaining oil per pass,
	# scaled by actual contact distance, independent of the physics tick.
	if oil.wear[cell] >= 0.0:
		oil.wear[cell] = 1.0 - (1.0 - oil.wear[cell]) * exp(-0.01 * travel / OIL_CELL_M)


func on_lane() -> bool:
	var p: Vector3 = global_position
	var x := p.x - CenterBuilding.center_for_index(CenterBuilding.nearest_index(p.x))
	return absf(x) <= lane_half_width and p.z <= foul_line_z + 5.0 and p.z >= pit_edge_z \
		and absf(p.y - (lane_surface_y + RADIUS_M)) <= CONTACT_TOLERANCE_M


func _in_gutter(p: Vector3) -> bool:
	var x := absf(p.x - CenterBuilding.center_for_index(CenterBuilding.nearest_index(p.x)))
	return p.z < foul_line_z and p.z >= pit_edge_z and x > lane_half_width \
		and x < CenterBuilding.FALLBACK_GUTTER_OUTER_X and p.y < lane_surface_y + RADIUS_M


## The phase is a readout of contact slip. It never changes ball motion.
func motion_phase() -> String:
	if freeze or sleeping or (linear_velocity.length() < 0.03 and angular_velocity.length() < 0.25):
		return "Stopped"
	if _in_gutter(global_position):
		return "Gutter"
	if not on_lane():
		return "Off lane"
	var velocity := linear_velocity.slide(Vector3.UP)
	var slip := velocity + angular_velocity.cross(CONTACT_OFFSET)
	if slip.length() < 0.05:
		return "Roll"
	var side_slip := absf(slip.cross(velocity.normalized()).y)
	if side_slip > 0.05 and mu_at(global_position.z, global_position.x) * side_slip / slip.length() > 0.02:
		return "Hook"
	return "Skid"


## Start a delivery at the release point. Commit the launch conditions
## through the physics state on the first solve after taking the ball.
func launch(at: Vector3, velocity: Vector3, spin: Vector3) -> void:
	_launch = {"at": at, "velocity": velocity, "spin": spin}
	global_position = at
	freeze = false
	sleeping = false
	linear_velocity = velocity
	angular_velocity = spin


func cancel_launch() -> void:
	_launch.clear()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not _launch.is_empty():
		state.transform = Transform3D(state.transform.basis, _launch["at"])
		state.linear_velocity = _launch["velocity"]
		state.angular_velocity = _launch["spin"]
		_incoming = state.linear_velocity
		_launch = {}
		return
	var previous := _incoming
	_incoming = state.linear_velocity
	if freeze or state.get_contact_count() == 0:
		return
	var on_floor := false
	var on_rails := false
	var on_boards := false
	var cushion_impulse := 0.0
	var cushion_at := Vector3.ZERO
	var cushion_lane := 0
	for i: int in state.get_contact_count():
		var other := state.get_contact_collider_object(i) as PhysicsBody3D
		if other == null or not (other is StaticBody3D or other.collision_layer & (PhysicsLayers.WORLD | PhysicsLayers.SWEEP_BOARD)):
			continue
		# The board can be a side contact in the same tick as the floor.
		if other.collision_layer & PhysicsLayers.SWEEP_BOARD:
			struck_sweep = true
		# The cushion can supply several points on the same impact. Sum
		# their normal impulses once, before any rolling resistance.
		if state.transform.origin.z < pit_edge_z and previous.z < -0.05:
			var id := ComponentRegistry.component_of(other)
			if ComponentRegistry.base_id(id) == &"ball_return.ball_cushion":
				cushion_lane = maxi(1, ComponentRegistry.instance_lane(id))
				cushion_at = state.get_contact_local_position(i)
				var normal := state.get_contact_local_normal(i)
				cushion_impulse += absf(state.get_contact_impulse(i).dot(normal))
		if state.get_contact_local_normal(i).y < 0.55:
			continue
		on_floor = true
		if other.is_in_group(&"return_rods"):
			on_rails = true
		if other.collision_layer & PhysicsLayers.ROLLING_SURFACE:
			on_boards = true
	if cushion_lane > 0:
		if is_zero_approx(cushion_impulse):
			cushion_impulse = mass * maxf(0.0, state.linear_velocity.z - previous.z)
		if cushion_impulse > 0.0:
			EventBus.cushion_hit.emit(cushion_lane, cushion_impulse, cushion_at)
	if not on_floor:
		return
	var at := state.transform.origin
	var drag := GUTTER_DRAG if _in_gutter(at) else FLOOR_DRAG
	if on_rails:
		drag = 0.026 # Estimated rolling resistance, m/s² on the steel rods.
	var index := CenterBuilding.nearest_index(at.x)
	var local_x := at.x - CenterBuilding.center_for_index(index)
	on_boards = on_boards and absf(local_x) <= lane_half_width
	if on_boards:
		drag = ROLL_DRAG * COVER_DRAG[cover]
	var oil := _oil_by_lane[index]
	if _core != null:
		if on_boards:
			_core.roll_on_boards(state, oil.native, local_x, foul_line_z - at.z, lane_half_width, OIL_LENGTHS[oil.pattern], drag)
		else:
			_core.roll_elsewhere(state, drag)
		return
	if on_boards:
		var impulse := _lane_impulse(at, state.linear_velocity, state.angular_velocity, state.step)
		if impulse != Vector3.ZERO:
			state.apply_impulse(impulse, CONTACT_OFFSET)
		_wear_track(index, at.z, local_x, state.linear_velocity.slide(Vector3.UP).length() * state.step)
	var factor := _rolling_scale(state.linear_velocity, state.angular_velocity, drag, state.step)
	state.linear_velocity *= Vector3(factor, 1.0, factor)
	state.angular_velocity *= factor


func _physics_process(_delta: float) -> void:
	_finish.sample(self)


func _process(_delta: float) -> void:
	_finish.show_oil(_core)
	_finish.follow(self, Engine.get_physics_interpolation_fraction())


## Rolling resistance removes energy even at zero slip. Reduce both speeds
## together to preserve rolling without reversing a nearly stationary ball.
func _rolling_scale(velocity: Vector3, spin: Vector3, drag: float, step: float) -> float:
	var speed := maxf(velocity.slide(Vector3.UP).length(), spin.length() * RADIUS_M)
	return maxf(0.0, 1.0 - drag * step / speed) if speed > 0.0 else 0.0


func _lane_impulse(at: Vector3, velocity: Vector3, spin: Vector3, step: float) -> Vector3:
	var contact_velocity: Vector3 = velocity + spin.cross(CONTACT_OFFSET)
	contact_velocity.y = 0.0
	var slip: float = contact_velocity.length()
	if slip < 0.01:
		return Vector3.ZERO
	var mu: float = mu_at(at.z, at.x)
	var force_magnitude: float = mu * mass * GRAVITY
	# Do not overshoot pure rolling. Effective inverse mass includes the
	# torque at radius R as well as the change in centre velocity.
	var max_impulse := slip / (1.0 / mass + RADIUS_M * RADIUS_M / inertia.x)
	var impulse_magnitude: float = minf(force_magnitude * step, max_impulse)
	return -contact_velocity / slip * impulse_magnitude


## Estimate the ground track on the flat lane, stopping at the first edge or the head pin.
## No collision queries, pin predictions or writes to the rigid body. Use the same skid/roll
## impulse, inertia, rolling resistance and world damping as live play.
func preview_path(at: Vector3, velocity: Vector3, spin: Vector3, head_pin_z: float) -> PackedVector3Array:
	const STEP: float = 1.0 / 120.0
	var linear_damp := float(ProjectSettings.get_setting("physics/3d/default_linear_damp"))
	var angular_damp := float(ProjectSettings.get_setting("physics/3d/default_angular_damp"))
	at.y = lane_surface_y
	if _core != null:
		return _core.preview(_oil_by_lane[0].native, at, velocity, spin, foul_line_z, head_pin_z, lane_half_width,
			OIL_LENGTHS[oil_pattern], ROLL_DRAG * COVER_DRAG[cover], linear_damp, angular_damp)
	var linear_scale := 1.0 - STEP * linear_damp
	var angular_scale := 1.0 - STEP * angular_damp
	var points: PackedVector3Array = PackedVector3Array([at])
	for tick: int in 960: # Bound the preview to eight seconds, even for a stalled ball.
		var impulse := _lane_impulse(at, velocity, spin, STEP)
		velocity += impulse / mass
		spin += CONTACT_OFFSET.cross(impulse) / inertia.x
		var drag := _rolling_scale(velocity, spin, ROLL_DRAG * COVER_DRAG[cover], STEP)
		velocity *= linear_scale * drag
		spin *= angular_scale * drag
		var next: Vector3 = at + velocity * STEP
		if next.z <= head_pin_z:
			points.append(at.lerp(next, inverse_lerp(at.z, next.z, head_pin_z)))
			break
		if absf(next.x) >= lane_half_width:
			var edge: float = signf(next.x) * lane_half_width
			points.append(at.lerp(next, inverse_lerp(at.x, next.x, edge)))
			break
		if tick % 6 == 0:
			points.append(next)
		at = next
	return points
