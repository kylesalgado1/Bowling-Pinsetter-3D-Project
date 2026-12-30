extends RefCounted
## Finite-mass belt runs. Jolt provides the normal impulse and each
## contact point. Tangential impulse acts at that point on the load
## and in the opposite direction on the rubber and reflected pulley.
const Rollers := preload("res://scripts/bowling/transfer_rollers.gd")

class Run:
	var axis: Vector3
	var radius: float
	var cord := false
	var center: Vector3
	var grip: float
	var inertia: float # inertia reflected to the belt, kg
	var speed := 0.0
	var pull := 0.0
	var demand := 0.0
	# At the distributor the green roller belt also has driven cross
	# rollers. Their inertia and the long drive are independent.
	var crossover := false
	var lateral := 0.0
	var cross_demand := 0.0
	var surface: ShaderMaterial
	var travel := Vector2.ZERO
	var period: Vector2

	func paint() -> void:
		surface.set_shader_parameter(&"advance_m", travel.y)
		surface.set_shader_parameter(&"cross_m", travel.x)


## Angled roller banks flank a narrow straight strip at the comb.
## Both take power from the same shaft as the pit sheet.
const STRAIGHT_HALF_M := 0.040
const INFEED_LENGTH_M := 0.330
const SKEW := Vector2(0.422618, 0.906308) # sin and cos of 25 degrees
# The pressure clutch brings the outboard cross rollers into contact.
# Their small forward lead and the straight centre keep the comb fed.
# Distances and roller lead are estimates for this pit.
const SPREADER_LENGTH_M := 0.43
const SPREADER_HALF_GAP_M := 0.052
const GATHER_LENGTH_M := 0.52
const ROLLER_LEAD := 0.02
const GATHER_LEAD := 0.10
# A pin with its neck against a side guide can press on the sheet
# a whole pin length upstream. The centre strip has no side guide.
const GUIDE_EDGE_M := 0.200
const SIDE_SPAN_M := 0.390
# In the outer 60 mm a pin can lean up the wall with its base still
# on the belt. The feeler here spans the full gathering roller.
const WALL_EDGE_M := 0.660
# Angled fibres lie flat on the way up. Sliding down the facing
# bends them against the guide. The steel still supplies the
# normal force and its own low, bidirectional friction in Jolt.
const FACING_WIDTH_M := 0.120
const FACING_LENGTH_M := 0.030
const FACING_GRIP := 0.25 # estimated additional sliding friction
var _guide := RID()
var _foot := Vector3.ZERO
var _along := Vector3.UP
var _sheet := RID()
var _infeed: Run
var _centre_x := 0.0
var _rear_z := 0.0
var infeed_engaged := false
## More than two pins press on the sheet now. The clutch itself stays in until the pit is empty.
var piled := false
var relief_engaged := false
var gathering := false
var runs: Dictionary[RID, Run] = {}
var feeler_z := -INF
var reaction_n := 0.0
var supported_n := 0.0
## The body last asked for in contact() touches or nearly touches a cord of the feed.
var on_cords := false


func mount(body: PhysicsBody3D, axis: Vector3, friction: float, kg: float, radius := 0.0, cord := false) -> void:
	var run := Run.new()
	run.axis = axis.normalized()
	run.center = body.global_position
	run.grip = friction
	run.cord = cord
	run.radius = radius
	run.inertia = kg
	runs[body.get_rid()] = run
	# Only normal response is delegated to Jolt. Applying a second
	# dry friction law against stationary geometry would brake the load.
	var rubber := body.get("physics_material_override") as PhysicsMaterial
	rubber.friction = 0.0
	rubber.rough = false


func mount_infeed(body: PhysicsBody3D, centre_x: float, rear_z: float) -> void:
	_sheet = body.get_rid()
	_infeed = runs[_sheet]
	_centre_x = centre_x
	_rear_z = rear_z
	if DisplayServer.get_name() == "headless":
		return
	var sheet := body.get_parent() as MeshInstance3D
	var surface := sheet.get_active_material(0) as ShaderMaterial
	surface.set_shader_parameter(&"rear_z", rear_z - sheet.global_position.z)
	surface.set_shader_parameter(&"length_m", INFEED_LENGTH_M)
	surface.set_shader_parameter(&"straight_half_m", STRAIGHT_HALF_M)
	surface.set_shader_parameter(&"skew", SKEW)


func mount_facing(guide: StaticBody3D, foot: Vector3, along: Vector3) -> void:
	_guide = guide.get_rid()
	_foot = foot
	_along = along


# PanContact includes the rear plate and the aprons. Only the inward
# face of the inclined centre strip has a lining. Check the
# measured contact point, since a pin can bridge several surfaces.
func _facing_tangent(point: Vector3, normal: Vector3) -> Vector3:
	var distance := _along.dot(point - _foot)
	if absf(point.x - _foot.x) > 0.5 * FACING_WIDTH_M or normal.z > -0.9 or distance < 0.0 or distance > FACING_LENGTH_M:
		return Vector3.ZERO
	if absf(point.z - _foot.z - _along.z * distance) > 0.007:
		return Vector3.ZERO
	return _along.slide(normal).normalized()


func mount_transfer(body: PhysicsBody3D) -> void:
	mount(body, Vector3.BACK, 0.88, 4.0, 0.0, true)
	var run := runs[body.get_rid()]
	run.crossover = true
	if DisplayServer.get_name() == "headless":
		return
	run.surface = ShaderMaterial.new()
	run.surface.shader = preload("res://shaders/distributor_tread.gdshader")
	run.surface.set_shader_parameter(&"grain_map", preload("res://shaders/belt_grain.tres"))
	for shape: Node in body.get_children():
		if shape is CollisionShape3D:
			for rubber: Node in shape.get_children():
				if rubber is MeshInstance3D:
					var circuit := Rollers.fit(rubber, shape, run.surface)
					run.period = Vector2(TAU * Rollers.SLEEVE, circuit)


func drive(body: PhysicsBody3D, speed: float) -> void:
	var run := runs[body.get_rid()]
	run.demand = maxf(0.0, speed) if run == _infeed else speed


func reset() -> void:
	reaction_n = 0.0
	supported_n = 0.0
	infeed_engaged = false
	piled = false
	relief_engaged = false
	gathering = false
	for run: Run in runs.values():
		run.speed = 0.0
		run.pull = 0.0
		run.demand = 0.0
		run.cross_demand = 0.0
		run.lateral = 0.0
		run.travel = Vector2.ZERO
		if run.surface:
			run.paint()


func step(dt: float) -> void:
	reaction_n = 0.0
	supported_n = 0.0
	for run: Run in runs.values():
		# The one-way bearing on the pit shaft lets it stall under load.
		# Other runs can be backdriven.
		var tractive := clampf((run.demand - run.speed) * 65.0, -13.0, 13.0)
		run.speed += tractive * dt
		if run == _infeed:
			run.speed = maxf(0.0, run.speed)
		if run.crossover:
			run.lateral += clampf((run.cross_demand - run.lateral) * 65.0, -13.0, 13.0) * dt
			if run.surface and (absf(run.speed) + absf(run.lateral)) > 0.00001:
				run.travel = (run.travel + Vector2(run.lateral, run.speed) * dt).posmodv(run.period)
				run.paint()
		run.pull = 0.0


# +Z points away from the elevator. The pressure clutch changes which
# rollers carry the normal load, never the direction of sheet travel.
func _sheet_tangent(point: Vector3) -> Vector3:
	var x := point.x - _centre_x
	if relief_engaged and absf(x) > SPREADER_HALF_GAP_M:
		# A light load needs the guide to bring it off the side wall.
		# Under a pile, first spread the load. Sustained resistance
		# engages the gathering rollers to break a base-to-base bridge.
		if (gathering or not piled) and point.z < _rear_z + GATHER_LENGTH_M:
			var lead := GATHER_LEAD if infeed_engaged else ROLLER_LEAD
			return Vector3(-signf(x), 0.0, -lead).normalized()
		if point.z < _rear_z + SPREADER_LENGTH_M:
			return Vector3(signf(x), 0.0, -ROLLER_LEAD).normalized()
	if infeed_engaged and point.z < _rear_z + INFEED_LENGTH_M and absf(x) > STRAIGHT_HALF_M:
		return Vector3(-signf(x) * SKEW.x, 0.0, -SKEW.y)
	return Vector3.FORWARD


func contact(body: RigidBody3D, dt: float) -> float:
	on_cords = false
	if body.freeze or body.get_contact_count() == 0:
		return 0.0
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return 0.0
	var support := 0.0
	var drag := 0.0
	var inverse := state.inverse_inertia_tensor
	var v := body.linear_velocity
	var spin := body.angular_velocity
	for i: int in state.get_contact_count():
		var collider := state.get_contact_collider(i)
		if collider == _guide:
			var point := state.get_contact_collider_position(i)
			var normal := state.get_contact_local_normal(i)
			var tangent := _facing_tangent(point, normal)
			if tangent.is_zero_approx():
				continue
			var arm := point - body.to_global(body.center_of_mass)
			var slip := -tangent.dot(v + spin.cross(arm))
			if slip <= 0.0:
				continue
			var lever := arm.cross(tangent)
			var mobility := state.inverse_mass + lever.dot(inverse * lever)
			var pressure := absf(state.get_contact_impulse(i).dot(normal))
			if pressure <= 0.0:
				continue
			# Limit friction to the impulse needed to stop sliding.
			var impulse := tangent * minf(FACING_GRIP * pressure, slip / mobility)
			body.apply_impulse(impulse, point - body.global_position)
			v += impulse * state.inverse_mass
			spin += inverse * arm.cross(impulse)
			continue
		var run: Run = runs.get(collider)
		if run == null:
			continue
		on_cords = on_cords or run.cord
		# Most listed contacts only come near and carry nothing.
		var normal := state.get_contact_local_normal(i)
		var pressure := absf(state.get_contact_impulse(i).dot(normal))
		if pressure <= 0.0:
			continue
		var point := state.get_contact_local_position(i)
		# A drop can pass between two cords on the same body. The
		# speculative shell extends farther than the diameter of a
		# cord. Only rubber touching the pin can drive it sideways.
		if run.cord:
			var gap := point - state.get_contact_collider_position(i)
			if gap.dot(normal) > 0.001:
				continue
		if body is Pin:
			var sensed := point.z < feeler_z
			if collider == _sheet:
				support += pressure * maxf(0.0, normal.y) / dt
				var offset := absf(point.x - _centre_x)
				var span := GATHER_LENGTH_M if offset > WALL_EDGE_M else SIDE_SPAN_M
				sensed = sensed or (offset > GUIDE_EDGE_M and point.z < _rear_z + span)
			if sensed:
				reaction_n += pressure / dt
		var tangent := run.axis
		if collider == _sheet:
			tangent = _sheet_tangent(point)
		elif run.radius > 0.0:
			tangent = run.axis.cross(point - run.center) / run.radius
		tangent = tangent.slide(normal).normalized()
		var arm := point - body.to_global(body.center_of_mass)
		var surface := tangent * run.speed
		var across := Vector3.ZERO
		var hinge: RigidBody3D
		if run.crossover:
			hinge = state.get_contact_collider_object(i) as RigidBody3D
			across = Vector3.RIGHT if hinge == null else hinge.global_basis.x
			surface += across * run.lateral + state.get_contact_collider_velocity_at_position(i)
		var slip := (surface - v - spin.cross(arm)).slide(normal)
		var direction := slip.normalized()
		var lever := arm.cross(direction)
		var ratio := direction.dot(tangent)
		var mobility := state.inverse_mass + lever.dot(inverse * lever) + ratio * ratio / run.inertia
		var axis_arm := Vector3.ZERO
		if run.crossover:
			var coupling := direction.dot(across)
			mobility += coupling * coupling / run.inertia
			if hinge != null:
				axis_arm = point - hinge.global_position
				var turn := axis_arm.cross(direction).z
				mobility += turn * turn / hinge.inertia.z
		var impulse := direction * minf(run.grip * pressure, slip.length() / mobility)
		body.apply_impulse(impulse, point - body.global_position)
		v += impulse * state.inverse_mass
		spin += inverse * arm.cross(impulse)
		var reaction := impulse.dot(tangent)
		run.speed -= reaction / run.inertia
		if run == _infeed:
			# One-way bearing on the sheet pulley. The frame takes any
			# excess stopping impulse before the next contact is solved.
			run.speed = maxf(0.0, run.speed)
		if run.crossover:
			run.lateral -= impulse.dot(across) / run.inertia
			if hinge != null:
				hinge.apply_impulse(-impulse, axis_arm)
		run.pull += reaction / dt
		drag += maxf(reaction, 0.0) / dt
	# Only the share of the pin's weight carried by the sheet loads
	# the shift lever. Extra compression against the cushion still
	# engages the spreaders through reaction_n.
	supported_n += minf(support, body.mass * state.total_gravity.length())
	return drag
