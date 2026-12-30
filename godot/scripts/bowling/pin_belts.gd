extends RefCounted
## The scene supplies pulley centres, local weight, drag and drive condition.
## All displacements and belt velocities come from the same per-lane solver.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const Surface := preload("res://scripts/bowling/belt_surface.gd")
const Ramp := preload("res://scripts/bowling/elevator_pan.gd")
# Use the rolling contact tolerance against the current surface, including
# the 1 mm clearance maintained by the pin guides.
const CONTACT_M := BowlingBall.CONTACT_TOLERANCE_M
## Estimated grip of the band's carpet (11-635201-000, parts catalogue). The conveyor, not the
## oiled lane material on a ball, sets friction at the moving top run. With the grip of rubber
## (0.95) two pins that meet at the shovels wedge and hold each other there.
const BAND_FRICTION := 0.4
## Pull on the band that counts as back pressure, N, and the share of a new reading that is taken
## in per tick. The band has to drag on pins that are held back for about 0.4 s to get over it.
## A pin that only gets up to speed stays under it.
const BACK_PRESSURE_N := 4.0
const BACK_PRESSURE_RESPONSE := 0.02
# Estimated length of sheet transmitting pressure to the rear roller, m.
const REST_SPAN := 0.240
const LOADED_SPAN := 0.295
# Fractions of one chain revolution under sustained pressure.
const SIDE_DRIVE_START := 0.84
const SIDE_DRIVE_FULL := 0.92
var _band_mesh := Surface.new()
var _feed_mesh := Surface.new()
var solver := GsPhysics.create(&"GsBelt")
var _deck: PinDeck
var _pit: AABB
var _sheet: StaticBody3D
var motor := preload("res://scripts/bowling/belt_traction.gd").new()
var upper_contacts: Array[RigidBody3D] = []
var _loaded := false
var _position := 0.0 # last drive position, m
var _load := 0.0
var _clutch_m := 0.0
# A ball that stays within CREEP_M for STUCK_S is held. From then on only a
# step towards the door counts, not rocking on the spot. Both are estimates.
const CREEP_M := 0.03
const STUCK_S := 2.0
const FORGET_M := 0.60 # Outside this margin around the pit a ball starts afresh.
## Per ball: where it last came to a stop (xyz, m) and how long it has stayed (w, s).
var _stops: Dictionary[int, Vector4] = {}


# Estimate the clutch travel from loaded chain displacement, in metres.
# A braked chain cannot wind it up. Above 24 N the loaded pan trips
# the release lever and restores the normal feed angle.
func _clutch_fraction(lift: ElevatorDrive) -> float:
	var travel := clampf(lift.advance - _position, 0.0, lift._link_pitch)
	_position = lift.advance
	var stroke := lift._length * 0.40
	if motor.reaction_n > 4.0:
		_clutch_m = minf(_clutch_m + travel, lift._length * SIDE_DRIVE_FULL)
	else:
		_clutch_m = maxf(0.0, _clutch_m - 0.10 * travel)
	for flight: ElevatorDrive.Flight in lift._flights:
		var height := flight.global_position.y - _deck._band_y
		if height > 0.28 and height < 0.44 and flight.get_contact_count() > 0 and flight.traction > 24.0:
			_clutch_m = 0.0
			break
	# A pin can brace against the lip with its belly still on the sheet.
	# As the spring compresses, more of that sheet loads the rear roller.
	# This changes which contact forces the clutch feels on the next step.
	var sensing := smoothstep(0.66, 0.76, _clutch_m / lift._length)
	motor.feeler_z = _pit.position.z + lerpf(REST_SPAN, LOADED_SPAN, sensing)
	return smoothstep(stroke, stroke + lift._pitch, _clutch_m)


# A second spring engages the gathering rollers after sustained back
# pressure. They can then peel apart pins returning side by side.
func side_drive() -> float:
	return smoothstep(SIDE_DRIVE_START, SIDE_DRIVE_FULL, _clutch_m / _deck._lift._length)


## Both clutches give a ball at the cushion priority over the pin feed. A ball
## that is held, behind a pin at the door for one, loses it. Otherwise
## the pins press on the shovels until the chain slips and EC stays silent.
func ball_at_cushion() -> bool:
	for ball: BowlingBall in _deck.get_tree().get_nodes_in_group(BowlingBall.GROUP):
		if _pit.grow(0.23).has_point(ball.global_position):
			if _stops.get(ball.get_instance_id(), Vector4.ZERO).w < STUCK_S:
				return true
	return false


## The odd lane's door is on its right, the even lane's on its left. While
## the sheet stands still it presses no pins, so that time does not count.
func _watch_balls(delta: float) -> void:
	var near := _pit.grow(FORGET_M)
	var side := 1.0 if _deck._number % 2 == 1 else -1.0
	var seen: Dictionary[int, Vector4] = {}
	for ball: BowlingBall in _deck.get_tree().get_nodes_in_group(BowlingBall.GROUP):
		var at := ball.global_position
		if ball.is_queued_for_deletion() or not near.has_point(at):
			continue
		var id := ball.get_instance_id()
		var stop: Vector4 = _stops.get(id, Vector4(at.x, at.y, at.z, 0.0))
		var step_m := at - Vector3(stop.x, stop.y, stop.z)
		var gained := step_m.x * side if stop.w >= STUCK_S else step_m.length()
		seen[id] = Vector4(at.x, at.y, at.z, 0.0) if gained > CREEP_M else stop + Vector4(0.0, 0.0, 0.0, delta)
	_stops = seen


func _back_pressure() -> bool:
	if ball_at_cushion():
		return false
	# The release lever sees the pressure in the chute. With little
	# resistance a single body rolls into the comb without interruption.
	if _deck._lift.deflection > 0.0035:
		return true
	if _deck._lift.chain_speed < 0.012 or _deck._lift.advance == _position:
		return false
	var windup := _clutch_fraction(_deck._lift)
	if motor.reaction_n < 11.0:
		return false
	var compression := 0.0
	for run: RefCounted in motor.runs.values():
		compression += absf(run.pull)
	_load = lerpf(_load, compression, BACK_PRESSURE_RESPONSE)
	if _load < BACK_PRESSURE_N:
		return false
	# Resistance keeps the spreader rollers engaged for up to 48 mm
	# more pan travel. The transport shaft always runs forwards.
	var release_height := 0.075 + 0.048 * windup
	for pan: RigidBody3D in _deck._lift._flights:
		var rise := pan.global_position.y - _deck._band_y
		if rise > 0.015 and rise < release_height and pan.global_position.z > _pit.position.z - 0.15:
			return true
	return false


func _init(deck: PinDeck) -> void:
	_deck = deck


func mount() -> void:
	var band := _deck._part(&"ball_return.transport_band") as MeshInstance3D
	var feed := _deck._part(&"distributor.belt") as MeshInstance3D
	if band == null or feed == null:
		solver = null
		return
	_feed_mesh.cords = Surface.CordLayout.new()
	_feed_mesh.cords.mount(_deck, feed)
	_set_rear_roller(band, _deck._lift.pin_center(0.0).z + Ramp.START_Z)
	_sheet = band.get_child(0) as StaticBody3D
	var rubber := PhysicsMaterial.new()
	rubber.rough = true
	rubber.friction = BAND_FRICTION
	_sheet.physics_material_override = rubber
	_pit = band.global_transform * band.get_aabb()
	motor.feeler_z = _pit.position.z + REST_SPAN
	motor.mount(_sheet, Vector3.FORWARD, BAND_FRICTION, 18.0)
	if solver == null:
		(_sheet.get_child(0) as CollisionShape3D).shape = band.mesh.create_trimesh_shape()
		_dress(band, feed)
		return
	var inner := _deck._part(&"distributor.crossover_shaft.03").global_position
	var outer := _deck._part(&"distributor.crossover_shaft.04").global_position
	inner.x -= _deck._center_x
	outer.x -= _deck._center_x
	# Outer radius of each roller including the belt, measured on the rig.
	var r := _pit.size.y * 0.5
	# The inner cords wrap around idlers beside the fin. Only the outer
	# cords turn back at the rear shaft. Use the actual belt envelope so
	# the flexible collision mesh reaches the same tangent as the model.
	var loops := feed.global_transform * feed.get_aabb()
	var idler_z := loops.position.z + loops.size.y * 0.5
	solver.configure(_deck._center_x, _pit.end.z - r, _pit.position.z + r,
		_deck._part(&"distributor.pulley").global_position.z,
		_deck._part(&"distributor.middle_shaft").global_position.z,
		_deck._part(&"distributor.rear_shaft").global_position.z, idler_z, inner, outer)
	_band_mesh.mount(band, true, solver)
	_feed_mesh.mount(feed, false, solver)
	for i: int in _feed_mesh._runs.size():
		motor.mount(_feed_mesh._runs[i], _feed_mesh._directions[i], 0.8, 5.0, 0.0, true)
	_dress(band, feed)


func _dress(band: MeshInstance3D, feed: MeshInstance3D) -> void:
	if DisplayServer.get_name() != "headless":
		var tracking := MeshInstance3D.new()
		tracking.name = "BandSideFrames"
		tracking.mesh = preload("res://scripts/bowling/belt_hardware.gd").band_frame(band.get_aabb())
		band.add_child(tracking)
		_band_mesh.draw(band, _deck, true)
		_feed_mesh.draw(feed, _deck, false)
		# Fifteen millimetre transport drive, rear shaft to jackshaft.
		var drive := _deck._part(&"distributor.transport_drive") as MeshInstance3D
		var upper := drive.to_local(_deck._part(&"distributor.rear_shaft").global_position)
		upper.x = 0.0
		var cable := Surface.Profile.new()
		var normal := upper.normalized().cross(Vector3.RIGHT)
		cable.cord(PackedVector3Array([Vector3.ZERO, upper]), 0.081 + 0.0075, 0.0075, normal)
		_deck._lift.fit_belt(drive, cable.build(), preload("res://shaders/distributor_tread.gdshader"))
	motor.mount_infeed(_sheet, _deck._center_x, _pit.position.z)


## The imported rear roller lies under the shovel. End the straight run at
## the ramp instead. The belt, its idler and support boards share an origin
## at sheet height. Only the low rear hardware moves, leaving the front lip
## and the cushion bearings in their mounted positions.
func _set_rear_roller(band: MeshInstance3D, tangent_z: float) -> void:
	var pit := _deck._part(&"ball_return.assembly") as MeshInstance3D
	var drive := _deck._part(&"ball_return.transport_band_drive_belt") as MeshInstance3D
	var box := band.get_aabb()
	var radius := box.size.y * 0.5
	var roller_z := box.position.z + radius
	var shift := tangent_z - (band.global_position.z + roller_z)
	# The support boards meet at a 10 mm seam. Leave both inner
	# edges there so that only the rear board gets shorter.
	var rear := box.get_center().z - 0.01
	for part: MeshInstance3D in [band, pit]:
		var data := part.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
		for i: int in points.size():
			if points[i].y <= 0.0 and points[i].z < rear:
				points[i].z += shift
		_refit(part, data, points)
	# The support boards are inside the loop. The sheet solver already
	# carries their reaction through the rubber. A second, stationary
	# contact a few mm below it catches pins and balls at the board seam.
	var frame := pit.get_node("ball_return_assembly__col/CollisionShape3D") as CollisionShape3D
	var envelope := band.get_aabb()
	var faces := pit.mesh.get_faces()
	var exposed := PackedVector3Array()
	for i: int in range(0, faces.size(), 3):
		if envelope.has_point(faces[i]) and envelope.has_point(faces[i + 1]) and envelope.has_point(faces[i + 2]):
			continue
		exposed.append(faces[i])
		exposed.append(faces[i + 1])
		exposed.append(faces[i + 2])
	var shell := ConcavePolygonShape3D.new()
	shell.set_faces(exposed)
	frame.shape = shell
	# The V-belt's origin is the midpoint between the two shafts. Shorten
	# the two straight runs, rotate the loop and leave the upper pulley fixed.
	var lower := Vector3(0, -radius - drive.position.y, roller_z - drive.position.z)
	var half_shift := Vector3.BACK * (shift * 0.5)
	var moved := lower + half_shift
	var shrink := lower.normalized() * (lower.length() - moved.length())
	var loop := drive.mesh.surface_get_arrays(0)
	var wraps: PackedVector3Array = loop[Mesh.ARRAY_VERTEX]
	for i: int in wraps.size():
		wraps[i] -= shrink * signf(wraps[i].dot(lower))
	_refit(drive, loop, wraps)
	drive.position += half_shift
	drive.basis = Basis(Quaternion(lower.normalized(), moved.normalized()))
	var hull := ConvexPolygonShape3D.new()
	hull.points = wraps
	var pulley := drive.get_node("ball_return_transport_band_drive_belt__col/CollisionShape3D") as CollisionShape3D
	pulley.shape = hull
	# The straight runs retain their UV spans over a shorter distance.
	var length := box.size.z - 2.0 * radius
	for scroll: Dictionary in _deck._lift._scrolls:
		if scroll.key == "scroll_transport_band":
			scroll.u_per_metre *= length / (length - shift)
		elif scroll.key == "scroll_transport_band_drive_belt":
			scroll.u_per_metre *= lower.length() / moved.length()


static func _refit(part: MeshInstance3D, data: Array, points: PackedVector3Array) -> void:
	data[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	mesh.surface_set_material(0, part.mesh.surface_get_material(0))
	var finish := part.get_surface_override_material(0)
	part.mesh = mesh
	part.set_surface_override_material(0, finish)


func reset() -> void:
	upper_contacts.clear()
	_loaded = false
	_load = 0.0
	_clutch_m = 0.0
	_position = 0.0
	_stops.clear()
	motor.reset()
	motor.feeler_z = _pit.position.z + REST_SPAN
	if solver != null:
		solver.reset()
		_feed_mesh.drive(solver, false, motor)
		_band_mesh.redraw(solver)
		_feed_mesh.redraw(solver)


## A loose pin or a pin from the neighbouring lane can load the
## same run. Reject distant bodies before looking up the manifold.
func _nearby_pins() -> Array[Pin]:
	var nearby: Array[Pin] = []
	for pin: Pin in _deck.get_tree().get_nodes_in_group(Pin.GROUP):
		if absf(pin.global_position.x - _deck._center_x) <= _pit.size.x * 0.5 + Pin.HEIGHT_M:
			nearby.append(pin)
	return nearby


func band_speed(nominal: float) -> float:
	return motor.runs[_sheet.get_rid()].speed if _sheet != null else nominal


# A service pin or ball can touch a different lane's distributor.
# Reuse the bodies already collected for the upper feed in this tick.
func _contact(body: RigidBody3D, delta: float) -> float:
	_band_mesh.shade(body, _pit)
	if body.global_position.y >= PinDeck.BELT_TOP - Pin.HEIGHT_M and body.get_contact_count() > 0:
		upper_contacts.append(body)
	return motor.contact(body, delta)


func step(delta: float) -> void:
	upper_contacts.clear()
	if solver == null and _sheet == null:
		return
	motor.infeed_engaged = _deck._lift.feed_clutch.engaged
	motor.piled = _deck._lift.feed_clutch.pressure_n >= ElevatorDrive.FeedClutch.ENGAGE_N
	var drive := _deck.driver.distributor_condition
	var running := not _deck.driver.paused and not drive.uncoupled()
	var ratio := _deck._lift.drive_ratio() if running else 0.0
	var lower := BallReturn.BAND_M_S * ratio if _deck._drive_runs(PinDeck.ELEVATOR) else 0.0
	_watch_balls(delta if lower > 0.0 else 0.0)
	if solver == null:
		motor.step(delta)
		for pin: Pin in _nearby_pins():
			_contact(pin, delta)
		for ball: BowlingBall in _deck.get_tree().get_nodes_in_group(BowlingBall.GROUP):
			_contact(ball, delta)
		_band_mesh.shade_end()
		_drive_sheet(lower, lower)
		return
	motor.step(delta)
	var upper := PinDeck.PATH_SPEED * ratio if _deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR) and not _deck.transfers.feed_held() else 0.0
	for pin: Pin in _nearby_pins():
		var resistance := _contact(pin, delta)
		var on_cords := motor.on_cords
		if pin.state in [Pin.State.HOLDER, Pin.State.GRIPPED, Pin.State.HELD]:
			continue
		var center := pin.global_transform * MID
		# Project the resultant normal through the centre of gravity. The
		# envelope midpoint sets clearance but is well above the belly.
		var load_point := pin.to_global(pin.center_of_mass)
		if center.z < _pit.end.z and center.z > _pit.position.z and absf(center.x - _deck._center_x) < _pit.size.x * 0.5:
			var gap := center.y - _deck._band_support(pin.global_basis.y, center)
			if absf(gap) <= CONTACT_M:
				solver.deposit(load_point, true, pin.mass * _deck._gravity, resistance)
		if center.y < PinDeck.BELT_TOP or center.y > PinDeck.BELT_TOP + 0.16:
			continue
		# A pin passing above the cords adds no load until the lowest
		# contour ring reaches the local cord pair.
		var height := _deck._band_support(pin.global_basis.y) - _deck._band_y
		var top := PinDeck.BELT_TOP - reading(load_point, false).x
		if absf(center.y - height - top) > CONTACT_M:
			continue
		if on_cords:
			solver.deposit(load_point, false, pin.mass * _deck._gravity, resistance)
	# Service lanes also accept loose balls and share a pair's return.
	for ball: BowlingBall in _deck.get_tree().get_nodes_in_group(BowlingBall.GROUP):
		var resistance := _contact(ball, delta)
		var p := ball.global_position
		if p.z > _pit.position.z and p.z < _pit.end.z and absf(p.x - _deck._center_x) < _pit.size.x * 0.5:
			var top := _pit.end.y - reading(p, true).x
			if absf(p.y - top - BowlingBall.RADIUS_M) <= CONTACT_M:
				solver.deposit(p, true, ball.mass * _deck._gravity, resistance)
	_band_mesh.shade_end()
	solver.step(delta, lower, upper, drive.tension, drive.belt_wear, _deck._gravity)
	# The nine strips share one drive and return the measured load
	# from all contacting pins and balls to the tension solver.
	if _sheet != null:
		_drive_sheet(lower, solver.reading(_pit.get_center(), true).z)
	_band_mesh.redraw(solver)
	_feed_mesh.redraw(solver)
	_feed_mesh.drive(solver, upper > 0.0, motor)
	_loaded = true


func _drive_sheet(drive: float, speed_m_s: float) -> void:
	motor.relief_engaged = drive > 0.0 and _back_pressure()
	motor.gathering = side_drive() > 0.05
	motor.drive(_sheet, speed_m_s)


## Sag (m), span tension (N), belt speed and pulley slip (m/s).
func reading(point: Vector3, pit: bool) -> Vector4:
	return solver.reading(point, pit) if solver != null else Vector4.ZERO


func maximum(pit: bool) -> Vector4:
	return solver.maximum(pit) if solver != null else Vector4.ZERO


func speed(point: Vector3, pit: bool, nominal: float) -> float:
	return reading(point, pit).z if solver != null and _loaded else nominal


## The rig gives all round cords one shared material per lane.
func scroll_speed(nominal: float) -> float:
	return solver.scroll_speed() if solver != null and _loaded else nominal


func grip(point: Vector3, pit: bool) -> float:
	return solver.grip(point, pit) if solver != null and _loaded else 1.0
