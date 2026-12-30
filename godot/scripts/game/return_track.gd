extends Node3D
## Continuation of the pair's imported transition track, in metres. The
## underlane supports, inspection glazing and driven pickup are estimates.
## One profile supplies the contact rails and the path of the ball centre.

const Finishes := preload("res://scripts/game/center_finishes.gd")
const Surfaces = preload("res://scripts/game/surface_library.gd")
const RUN_Y := -0.190
const LIFT_RUN := 0.46
const LIFT_BEND := 0.185
const LIFT_HALF_WIDTH := 0.053
const BEND_STEPS := 10
const DRIVE_R := 0.034
const COVER_START := -0.51   # relative to the rack's lane-side edge
const RACK_GRADE := -0.02 / 1.30
const RACK_RADIUS := 0.012
const RACK_HALF := 0.075
const RACK_HEIGHT := 0.35
const TRACK_HALF := 0.040
const TRACK_RADIUS := 0.008
const HATCH_LENGTH := 0.92
const POCKET_DROP := 0.039
const POCKET_STROKE := HATCH_LENGTH + 0.008

var lift := PackedVector3Array()
var entry: Vector3
var seat: Vector3
var hatch_center: Vector3
var _hatch: RigidBody3D
var _opening := false
var lift_speed := 0.0
var _wheel_load := 0.0
var _wheels: Array[Node3D] = []
var _rubber: Material = Surfaces.part("rubber")
var _steel: Material = Surfaces.part("machined_steel")
var _frame: Material = Surfaces.part("controller_case")
var _trim: Material = Surfaces.part("painted_steel")
var _glass := Finishes.solid(Color("8f938c", 0.2), 0.1)


## Batch the fixed pieces per finish, including the same triangles in
## physics, without a separate scene node per sleeper, tube or fastener.
class Parts:
	var mesh := SurfaceTool.new()

	func _init() -> void:
		mesh.begin(Mesh.PRIMITIVE_TRIANGLES)

	func box(center: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
		var piece := BoxMesh.new()
		piece.size = size
		mesh.append_from(piece, 0, Transform3D(basis, center))

	func rod(a: Vector3, b: Vector3, radius: float, capped := true) -> void:
		var tube := CylinderMesh.new()
		tube.cap_top = capped
		tube.cap_bottom = capped
		tube.top_radius = radius
		tube.bottom_radius = radius
		tube.height = a.distance_to(b)
		tube.radial_segments = 12
		tube.rings = 1
		mesh.append_from(tube, 0, Transform3D(Basis(Quaternion(Vector3.UP, a.direction_to(b))), (a + b) * 0.5))

	func install(parent: Node3D, label: String, finish: Material, solid := true) -> MeshInstance3D:
		var part := MeshInstance3D.new()
		part.name = label
		part.mesh = mesh.commit()
		part.material_override = finish
		parent.add_child(part)
		if solid:
			var body := StaticBody3D.new()
			body.collision_layer = PhysicsLayers.WORLD
			body.collision_mask = 0
			part.add_child(body)
			var shape := CollisionShape3D.new()
			shape.shape = part.mesh.create_trimesh_shape()
			body.add_child(shape)
		return part


func mount(pair: MachinePairAssembly) -> void:
	var end := pair.equipment[&"ball_return.transition_track"] as MeshInstance3D
	# The exported box spans the space between the two rods. Use the
	# actual support surfaces here and on the replacement rack.
	_fit_collision(end)
	var rack := ComponentRegistry.node_of(ComponentRegistry.mounted_id(&"lane.ball_rack", pair.odd_number)) as MeshInstance3D
	var cap := ComponentRegistry.node_of(ComponentRegistry.mounted_id(&"lane.capping", pair.odd_number)) as MeshInstance3D
	_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glass.cull_mode = BaseMaterial3D.CULL_BACK
	global_position = Vector3(end.global_position.x, 0, 0)
	entry = Vector3(end.global_position.x, RUN_Y, end.global_position.z)
	var bounds := rack.global_transform * rack.get_aabb()
	seat = bounds.get_center()
	var offset := BowlingBall.RADIUS_M + RACK_RADIUS
	seat.y = bounds.position.y + RACK_HEIGHT + sqrt((offset * offset - RACK_HALF * RACK_HALF) * (1.0 + RACK_GRADE * RACK_GRADE))
	var front := bounds.position.z
	_profile(front + 0.05)
	var shoulder := ComponentRegistry.node_of(&"lane.pin_deck").global_position.z - 0.70
	_join_rails(pair.equipment[&"ball_accelerator.assembly"], shoulder)
	_join_rails(end, shoulder)
	_bed(to_local(end.global_position), cap, shoulder)
	_rack(rack, front, pair.odd_number == 1)
	_pickup(front)


## Join the three overlapping tube meshes into a single rolling surface
## from the accelerator shoulder to the lift. An internal triangle edge
## at a joint can act as a stop when a fast ball sweeps across it.
func _join_rails(mount: Node3D, shoulder: float) -> void:
	var node := mount.get_node(String(mount.name) + "__col").get_child(0) as CollisionShape3D
	var mesh := node.shape as ConcavePolygonShape3D
	var frame := global_transform.affine_inverse() * node.global_transform
	var triangles := mesh.get_faces()
	var surface := PackedVector3Array()
	for i: int in range(0, triangles.size(), 3):
		var tube := true
		for j: int in 3:
			var v := frame * triangles[i + j]
			if absf(absf(v.x) - TRACK_HALF) > TRACK_RADIUS + 0.0001 or absf(v.y + 0.30) > TRACK_RADIUS + 0.002 \
					or v.z < shoulder - 0.009:
				tube = false
				break
		if not tube:
			surface.append(triangles[i])
			surface.append(triangles[i + 1])
			surface.append(triangles[i + 2])
	var continuous := ConcavePolygonShape3D.new()
	continuous.backface_collision = mesh.backface_collision
	continuous.set_faces(surface)
	node.shape = continuous


## The imported inner rods dip under the rear pulley. A wider pair of
## guides supports the shoulders of the ball across that dip, leaving
## the centre clear for the pin and the plunger.
func fit_drum(contact: Vector3) -> void:
	var rods := Parts.new()
	var stays := Parts.new()
	var half := 0.076
	# Support a ball pressing on a wedged pin at the drum. Starting the
	# rods beyond that contact lets it roll off their ends into the low
	# seat instead. Keep that seat open behind the pulley.
	var drop := sqrt((BowlingBall.RADIUS_M + TRACK_RADIUS) ** 2 - half ** 2) + 0.0008
	var start := to_local(contact) + Vector3(0, -drop, -0.005)
	var tip := start + Vector3.BACK * 0.40
	for side: float in [-1.0, 1.0]:
		var offset := Vector3.RIGHT * half * side
		rods.rod(start + offset, tip + offset, TRACK_RADIUS)
		for mount: Vector3 in [start.lerp(tip, 0.10), start.lerp(tip, 0.5), tip]:
			var leg := mount + offset
			# Top of the imported bottom plate, 40 mm above the pit floor.
			stays.rod(leg, Vector3(leg.x, -0.3918, leg.z), 0.006)
	rods.install(self, "DrumGuides", _steel)
	stays.install(self, "DrumSupports", _frame)


## Two equal circular blends joined by their common tangent. The entrance
## and delivery are horizontal. Every rack slot uses the same physical lift.
func _profile(outlet: float) -> void:
	var top := Vector3(seat.x, seat.y + (outlet - seat.z) * RACK_GRADE, outlet)
	var a := Vector3(seat.x, RUN_Y + LIFT_BEND, outlet - LIFT_RUN)
	var b := top - Vector3.UP * LIFT_BEND
	var tilt := atan2(b.y - a.y, b.z - a.z) + asin(2.0 * LIFT_BEND / a.distance_to(b))
	for i: int in BEND_STEPS + 1:
		lift.append(a + Vector3.DOWN.rotated(Vector3.LEFT, tilt * i / BEND_STEPS) * LIFT_BEND)
	var from := lift[-1]
	var to := b + Vector3.UP.rotated(Vector3.LEFT, tilt) * LIFT_BEND
	for i: int in range(1, BEND_STEPS):
		lift.append(from.lerp(to, float(i) / BEND_STEPS))
	for i: int in BEND_STEPS + 1:
		lift.append(b + Vector3.UP.rotated(Vector3.LEFT, tilt * (1.0 - float(i) / BEND_STEPS)) * LIFT_BEND)


func _bed(source: Vector3, cap: MeshInstance3D, shoulder: float) -> void:
	var frame := Parts.new()
	var rods := Parts.new()
	var glass := Parts.new()
	var back := source.z
	var front := lift[0].z
	var length := front - back
	var z := (back + front) * 0.5
	for side: float in [-1.0, 1.0]:
		var foot := source + Vector3.RIGHT * side * TRACK_HALF
		rods.rod(foot, Vector3(foot.x, foot.y, front), TRACK_RADIUS, false)
		frame.box(Vector3(side * 0.122, -0.216, z), Vector3(0.008, 0.275, length))
	frame.box(Vector3(0, -0.357, z), Vector3(0.25, 0.008, length))
	var count := ceili(length / 1.1)
	for i: int in count:
		var at := front - (i + 0.5) * length / count
		frame.box(Vector3(0, source.y - 0.03, at), Vector3(0.237, 0.044, 0.031))
	frame.install(self, "Channel", _frame)
	var rails := rods.install(self, "ReturnRods", _steel)
	var rail_body := rails.get_child(0) as StaticBody3D
	rail_body.add_to_group(&"return_rods")
	var bed := Parts.new()
	for side: float in [-1.0, 1.0]:
		var x := side * TRACK_HALF
		bed.rod(Vector3(x, source.y + 0.0008, shoulder), Vector3(x, source.y, front), TRACK_RADIUS, false)
	var running := rail_body.get_child(0) as CollisionShape3D
	running.shape = bed.mesh.commit().create_trimesh_shape()
	# The enclosed run is level. Keep small ambient losses here, independent
	# of the floor material outside it. Contact drag is applied by BowlingBall.
	var runout := Area3D.new()
	runout.name = "RailRun"
	runout.collision_layer = 0
	runout.collision_mask = PhysicsLayers.BALL
	runout.linear_damp_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	runout.angular_damp_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	runout.linear_damp = 0.002
	runout.angular_damp = 0.002
	var corridor := BoxShape3D.new()
	corridor.size = Vector3(0.22, 0.21, length)
	var limits := CollisionShape3D.new()
	limits.shape = corridor
	runout.add_child(limits)
	runout.position = Vector3(0, RUN_Y, z)
	add_child(runout)
	# Keep the removable capping's full walk surface. Its window and the
	# opaque folded edges move together when the registered lid is lifted.
	var lid := cap.get_aabb()
	var edges := Parts.new()
	for side: float in [-1.0, 1.0]:
		edges.box(lid.get_center() + Vector3.RIGHT * side * (lid.size.x * 0.5 - 0.022),
			Vector3(0.044, lid.size.y + 0.001, lid.size.z))
	for i: int in 12:
		edges.box(Vector3(0, -0.015, lid.size.z * (i + 0.5) / 12), Vector3(lid.size.x, 0.031, 0.019))
	edges.install(cap, "WindowFrames", cap.get_active_material(0), false)
	cap.set_surface_override_material(0, _glass)
	# The sliding section ends at the front of the lift hood.
	var run := front - 0.10
	var fixed := run - HATCH_LENGTH
	glass.box(Vector3(0, -0.016, fixed * 0.5), Vector3(0.22, 0.032, fixed))
	glass.install(self, "ApproachWindow", _glass)
	# The lining stands half a millimetre proud of the wood behind it. In one plane the two flicker.
	var rim := Parts.new()
	for side: float in [-1.0, 1.0]:
		rim.box(Vector3(side * 0.11475, -0.051, run * 0.5 - 0.00025), Vector3(0.0105, 0.103, run + 0.0005))
	rim.install(self, "WindowRim", _frame, false)
	_mount_hatch(run - HATCH_LENGTH * 0.5)


func _mount_hatch(z: float) -> void:
	hatch_center = to_global(Vector3.BACK * z)
	# Only the walking capsule bridges the slot when the glass is open.
	# Objects and aiming rays see the real moving panel on WORLD.
	var walk := StaticBody3D.new()
	walk.name = "HatchWalkSurface"
	walk.collision_layer = PhysicsLayers.WALK_DETAIL
	walk.collision_mask = 0
	add_child(walk)
	walk.global_position = hatch_center
	_hatch = RigidBody3D.new()
	_hatch.mass = 5.5
	_hatch.gravity_scale = 0.0 # Counterbalanced vertically by the side rails.
	_hatch.axis_lock_linear_x = true
	_hatch.lock_rotation = true
	_hatch.name = "LiftAccessHatch"
	_hatch.collision_layer = PhysicsLayers.WORLD
	_hatch.collision_mask = 0
	add_child(_hatch)
	for body: PhysicsBody3D in [walk, _hatch]:
		var box := BoxShape3D.new()
		box.size = Vector3(0.22, 0.020, HATCH_LENGTH)
		var shape := CollisionShape3D.new()
		shape.shape = box
		shape.position.y = -0.010
		body.add_child(shape)

	var pane := Parts.new()
	var sash := Parts.new()
	var hardware := Parts.new()
	var trim := Parts.new()
	var grip := Vector3(0, 0.002, HATCH_LENGTH * 0.5 - 0.011)
	pane.box(Vector3(0, -0.009, 0), Vector3(0.198, 0.014, HATCH_LENGTH - 0.064))
	for side: float in [-1.0, 1.0]:
		var end := side * (HATCH_LENGTH * 0.5 - 0.017)
		sash.box(Vector3(side * 0.104, -0.010, 0), Vector3(0.010, 0.020, HATCH_LENGTH - 0.064))
		sash.box(Vector3(0, -0.010, end), Vector3(0.218, 0.020, 0.030))
		trim.box(Vector3(side * 0.104, 0.0005, 0), Vector3(0.004, 0.001, HATCH_LENGTH - 0.064))
		for x: float in [-0.092, 0.092]:
			var screw := Vector3(x, 0, end)
			hardware.rod(screw, screw + Vector3.UP * 0.0015, 0.005)
		# Folding D pull seated in the latch plate on the lift end.
		var corner := grip + Vector3.RIGHT * side * 0.046
		hardware.rod(corner, corner + Vector3.FORWARD * 0.013, 0.003)
	hardware.rod(grip + Vector3.LEFT * 0.046, grip + Vector3.RIGHT * 0.046, 0.003)
	pane.install(_hatch, "Glass", _glass, false)
	sash.install(_hatch, "Sash", _frame, false)
	hardware.install(_hatch, "PullAndFasteners", _steel, false)
	trim.install(_hatch, "EdgeInlays", _trim, false)
	EventBus.lane_reset.connect(_reset_hatch)
	_reset_hatch()


func _reset_hatch() -> void:
	_opening = false
	_hatch.global_position = hatch_center
	_hatch.linear_velocity = Vector3.ZERO
	lift_speed = 0.0
	_wheel_load = 0.0


func open_hatch(open: bool) -> void:
	_opening = open
	_hatch.sleeping = false


func hatch_open() -> bool:
	return _opening and _hatch.global_position.z <= hatch_center.z - POCKET_STROKE + 0.003


func _physics_process(_delta: float) -> void:
	# The counterbalanced sash must clear the sill before its horizontal
	# rail engages. A ball or a loose pin under it can resist either pull.
	if _hatch.sleeping:
		return
	var offset := hatch_center - _hatch.global_position
	var drop := POCKET_DROP if _opening or offset.z > 0.002 else 0.0
	var slide := POCKET_STROKE if _opening and offset.y >= POCKET_DROP - 0.002 else 0.0
	var error := offset - Vector3(0.0, drop, slide)
	var force := error * 1050.0 - _hatch.linear_velocity * 60.0
	if error.length() > 0.0002 or _hatch.linear_velocity.length() > 0.002:
		_hatch.apply_central_force(force.limit_length(46.0) * _hatch.mass)


func _fit_collision(part: MeshInstance3D) -> void:
	var body := part.get_child(0) as StaticBody3D
	var shape := body.get_child(0) as CollisionShape3D
	shape.transform = Transform3D.IDENTITY
	shape.shape = part.mesh.create_trimesh_shape()


func _rack(rack: MeshInstance3D, front: float, player: bool) -> void:
	# Retain the registered rack and its exact footprint. Opening the base
	# also removes the original solid collision across the pickup path.
	var shell := Parts.new()
	shell.box(Vector3(0, 0.15, 0.76), Vector3(0.40, 0.30, 1.28))
	shell.box(Vector3(0, 0.39, 1.38), Vector3(0.44, 0.18, 0.04))
	shell.box(Vector3(0, 0.758, 0.083), Vector3(0.44, 0.044, 0.166))
	for side: float in [-1.0, 1.0]:
		shell.box(Vector3(side * 0.17, 0.15, 0.06), Vector3(0.06, 0.30, 0.12))
		shell.box(Vector3(side * 0.194, 0.518, 0.083), Vector3(0.036, 0.436, 0.166))
		shell.box(Vector3(side * 0.19, 0.481, 1.18), Vector3(0.060, 0.362, 0.124))
	# The imported rear hood carried the bowler's reset key. Mount the
	# same live key on the outer face of the new upright.
	if player:
		var key := ComponentRegistry.node_of(&"controls.bowler_reset_button")
		key.global_position.x += rack.global_position.x - 0.22 - ComponentRegistry.world_aabb(&"controls.bowler_reset_button").end.x
	shell.mesh.set_material(rack.get_active_material(0))
	rack.mesh = shell.mesh.commit()
	_fit_collision(rack)
	var rails := Parts.new()
	var buffers := Parts.new()
	var edging := Parts.new()
	for side: float in [-1.0, 1.0]:
		var x := side * RACK_HALF
		rails.rod(Vector3(x, 0.36, front + 0.05), Vector3(x, 0.34, front + 1.35), RACK_RADIUS)
		# Rubber guides engage the flanks as the ball rolls out of the lift.
		var pad := x + side * 0.025
		buffers.rod(Vector3(pad, 0.387, front + 0.05), Vector3(pad, 0.367, front + 1.35), 0.012)
		# The rail grade feeds the ball into two small rubber stops.
		# Their rounded contact on the sphere holds it without a motor
		# once the brake opens. A moving delivery can roll over the lip.
		var inset := 0.046
		var contact := 0.015
		var drop := sqrt(BowlingBall.RADIUS_M ** 2 - inset ** 2 - contact ** 2)
		for index: int in range(-2, 3):
			var run := index * BallReturn.RACK_PITCH_M
			var crown := seat.y + run * RACK_GRADE - drop
			buffers.box(Vector3(side * (inset + 0.005), (crown + 0.30) * 0.5, seat.z + run + contact + 0.009),
				Vector3(0.010, crown - 0.30, 0.010))
		for at: float in [0.18, 0.72, 1.33]:
			rails.rod(Vector3(x, 0.30, front + at), Vector3(x, 0.36 + (at - 0.05) * RACK_GRADE, front + at), 0.009)
			rails.rod(Vector3(pad, 0.30, front + at), Vector3(pad, 0.387 + (at - 0.05) * RACK_GRADE, front + at), 0.007)
		edging.box(Vector3(side * 0.201, 0.255, front + 0.70), Vector3(0.006, 0.017, 1.4))
		edging.box(Vector3(side * 0.19, 0.665, front + 1.18), Vector3(0.061, 0.006, 0.125))
		buffers.box(Vector3(side * 0.201, 0.038, front + 0.70), Vector3(0.006, 0.066, 1.4))
	buffers.box(Vector3(0, 0.414, front + 1.35), Vector3(0.29, 0.122, 0.02))
	rails.install(self, "RackRails", _steel)
	buffers.install(self, "EndStop", _rubber)
	edging.install(self, "RackTrim", _trim, false)


func _pickup(front: float) -> void:
	var frame := Parts.new()
	var glass := Parts.new()
	var rods := Parts.new()
	var rubber := Parts.new()
	var trim := Parts.new()
	var start := front + COVER_START
	# Fit the lower guides to the outside of each bend. Splay the rail
	# pair as it rises to meet the wider ball rack at the top.
	var old: Array[Vector3] = []
	for i: int in lift.size():
		var p := to_local(lift[i])
		var dir := lift[maxi(0, i - 1)].direction_to(lift[mini(lift.size() - 1, i + 1)])
		if i == BEND_STEPS or i == 2 * BEND_STEPS:
			dir = lift[BEND_STEPS].direction_to(lift[2 * BEND_STEPS])
		if i == 0 or i == lift.size() - 1:
			dir = Vector3.BACK
		var t := inverse_lerp(RUN_Y, lift[-1].y, p.y)
		var half := lerpf(TRACK_HALF, RACK_HALF, t)
		var r := lerpf(TRACK_RADIUS, RACK_RADIUS, t)
		var fall := sqrt((BowlingBall.RADIUS_M + r) ** 2 - half * half)
		p += Vector3.RIGHT.cross(dir) * fall
		for j: int in 2:
			var q := p + Vector3.RIGHT * half * (-1 if j == 0 else 1)
			if i == 0:
				old.append(q)
			else:
				rods.rod(old[j], q, r)
				old[j] = q
	var a := to_local(lift[BEND_STEPS])
	var b := to_local(lift[2 * BEND_STEPS])
	var tangent := a.direction_to(b)
	var above := tangent.cross(Vector3.RIGHT)
	var belt_basis := Basis(Vector3.RIGHT, above, tangent)
	var depth := a.distance_to(b)
	var reach := BowlingBall.RADIUS_M + DRIVE_R + 0.005
	for y: float in [reach - DRIVE_R, reach + DRIVE_R]:
		rubber.box((a + b) * 0.5 + above * y, Vector3(2.0 * LIFT_HALF_WIDTH, 0.008, depth), belt_basis)
	for end: Vector3 in [a, b]:
		var center := end + above * reach
		rods.rod(center - Vector3.RIGHT * 0.138, center + Vector3.RIGHT * 0.138, 0.009)
		var wheel := Parts.new()
		wheel.rod(Vector3.LEFT * 0.06, Vector3.RIGHT * 0.06, DRIVE_R)
		var drum := wheel.install(self, "LiftRoller%d" % _wheels.size(), _rubber, false)
		drum.position = center
		_wheels.append(drum)
		var spokes := Parts.new()
		for side: float in [-1.0, 1.0]:
			var axle := Vector3.RIGHT * side
			rods.rod(center + axle * 0.13, center + axle * 0.134, 0.031)
			spokes.box(axle * 0.135 + Vector3.UP * 0.017, Vector3(0.002, 0.028, 0.007))
			frame.box(Vector3(side * 0.124, center.y, (start + center.z) * 0.5),
				Vector3(0.015, 0.040, center.z - start))
		spokes.install(drum, "Hub", _trim, false)
	for side: float in [-1.0, 1.0]:
		for z: float in [start + 0.019, front - 0.016]:
			frame.box(Vector3(side * 0.144, 0.361, z), Vector3(0.029, 0.75, 0.032))
		glass.box(Vector3(side * 0.142, 0.367, (start + front) / 2), Vector3(0.008, 0.734, front - start - 0.064))
		frame.box(Vector3(side * 0.13, 0.014, (start + front) * 0.5), Vector3(0.036, 0.028, front - start))
		frame.box((a + b) * 0.5 + above * reach + Vector3.RIGHT * side * 0.124,
			Vector3(0.014, 0.078, depth + 0.062), belt_basis)
		trim.box(Vector3(side * 0.16, 0.684, (front + start) / 2), Vector3(0.006, 0.02, front - start))
	frame.box(Vector3(0, 0.758, (front + start) / 2), Vector3(0.32, 0.044, front - start))
	frame.box(Vector3(0, 0.35, start + 0.015), Vector3(0.263, 0.70, 0.03))
	frame.box(Vector3(0, 0.685, front), Vector3(0.38, 0.102, 0.032))
	frame.install(self, "LiftFrame", _frame)
	glass.install(self, "SideWindows", _glass)
	rods.install(self, "LiftRails", _steel)
	rubber.install(self, "LiftBelt", _rubber)
	trim.install(self, "SideTrim", _trim, false)


## Torque-limited lift drive. The top contact on the ball reacts
## against this same shaft, so a heavy or stalled load slows the rollers.
func load_lift(force: float) -> void:
	_wheel_load += force


func drive(delta: float, powered: bool) -> void:
	var motor := clampf(((3.9 if powered else 0.0) - lift_speed) * 170.0, -160.0, 160.0)
	lift_speed = maxf(0.0, lift_speed + (motor - _wheel_load) * delta / 7.5)
	_wheel_load = 0.0
	for wheel: Node3D in _wheels:
		wheel.rotate_x(-lift_speed * delta / DRIVE_R)
