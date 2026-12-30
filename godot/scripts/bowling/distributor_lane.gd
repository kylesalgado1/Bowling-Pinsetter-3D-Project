extends RefCounted
## Fixed roller conveyors take the load from the inner cords. A pair
## of switches at the rear junction controls the cross rollers. Neither
## the belt units nor the stop rails travel with a pin.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
## A pin on its way here: off the shovel, through the shark's guide, on the cords.
const FED: Array[Pin.State] = [Pin.State.PATH, Pin.State.SHARK, Pin.State.DISTRIBUTOR]
const STEP := PinDeck.SPOT_SPACING_M * 0.5
const ROW := PinDeck.ROW_SPACING_M
const TOP := PinDeck.BELT_TOP + 0.006
const SEP := 0.190
const Bow := preload("res://scripts/bowling/split_bow.gd")
const Surfaces := preload("res://scripts/game/surface_library.gd")
const CROSS_SPEED := 1.250
const RUN_SPEED := 0.95
const STOP := 0.196
const OPEN := 0.144

class Gate extends RigidBody3D:
	var raised := false
	var rest_y := 0.0

	func step(dt: float) -> void:
		# A guide can only lift clear or settle back on its two posts.
		var gap := rest_y + (OPEN if raised else 0.0) - global_position.y
		var speed := linear_velocity.y
		var rate := clampf(gap * 38.0, -1.5, 1.5)
		var force := mass * (rate - speed) / (0.012 + dt)
		if absf(force) > 0.005:
			apply_central_force(Vector3.UP * clampf(force, -45.0, 45.0))


var _deck: PinDeck
var _home: Vector3
var _side: int
var _finish: Material = Surfaces.part("frame_steel")
var _bushing := StandardMaterial3D.new()
var _pad := PhysicsMaterial.new()
var _cross: Dictionary[int, Gate] = {}
var _end: Dictionary[int, Gate] = {}
var _through: Gate
## Escapement at the head of the branch. It drops behind each pin let in, so the
## next one rests its head here until that pin is parked and the head bow is shut.
var _entry: Gate
var _gates: Array[Gate] = []
var _columns := {}
var _routes: Array[int] = []
## A waiting rack fills the far bows first and the head of the branch last, so
## that no parked pin lies on the way to an open bow.
var _queue: Array[int] = []
const BEHIND: Dictionary[int, int] = {1: 5, 7: 4, 10: 6}
var _switching := false
var _straight := false
var load: Pin
var target := 0
var _column := 1


func _init(deck: PinDeck, side: int) -> void:
	_deck = deck
	_side = side
	_home = deck._station_points[7 if side < 0 else 8]
	_home.y = TOP
	_bushing.albedo_color = Color("27282a")
	_bushing.metallic = 0.65
	_pad.friction = 0.04
	_pad.bounce = 0.7
	_pad.absorbent = true
	_routes.assign([8, 5, 4, 7, 2, 1] if side < 0 else [9, 6, 3, 10])
	_queue.assign([1, 7, 2, 5, 4, 8] if side < 0 else [3, 10, 6, 9])
	# The centre track feeds 05 and 01 from the left junction.
	for column: int in range(0 if side < 0 else 1, 4):
		_columns[column] = []
		for spot: int in _routes:
			if _track(spot) == column:
				for leaf: RigidBody3D in _bow(spot).leaves:
					_columns[column].append(leaf)
		if column % 2 == 0:
			_span(column, -0.210, ROW - SEP)
		if column < 2:
			_span(column, (1 - column) * ROW + SEP, (3 - column) * ROW - SEP)
		# Feed stops and side dividers have no horizontal degrees of freedom.
		var end := Vector3(0.149, 0.058, 0.010)
		var z := (3 - column) * ROW
		_quarter(_bar(_point(column, z + STOP), end), end)
		if column != 1:
			_bar(_point(column, -0.201), end)
		if column < 3:
			_end[column] = _gate(_point(column, STOP), end)
			if column != 1:
				_end[column].raised = true
				_end[column].global_position.y += OPEN
		if column == 0:
			_through = _gate(_point(0, ROW + STOP), end)
	for i: int in range(0 if side < 0 else 1, 3):
		_cross[i] = _gate(_point(i + 0.5, 0.0), Vector3(0.016, 0.064, 0.393))
		var length := (3 - i) * ROW
		if i == 0:
			_rail(0.5, STOP)
		else:
			_bar(_point(i + 0.5, STOP + length * 0.5), Vector3(0.016, 0.064, length))
	_bar(_point(3.5, 0.0), Vector3(0.016, 0.064, 0.404))
	if side > 0:
		_rail(0.5, -0.198)
	var rail := _point(1, -0.197)
	_funnel(rail + Vector3(-side * 0.074, 0, 0), rail + Vector3(-side * 0.144, 0, -0.248))
	_funnel(rail + Vector3(side * 0.072, 0, 0), rail + Vector3(side * 0.072, 0, -0.071))
	_gates.assign(_end.values() + _cross.values())
	if _through != null:
		_gates.append(_through)


func _bow(spot: int) -> Bow:
	return _deck.transfers._stations._bows[spot - 1]


func _track(spot: int) -> int:
	return roundi(absf(_deck._station_points[spot - 1].x - _deck._center_x) / STEP)


func _point(column: float, z: float) -> Vector3:
	return Vector3(_deck._center_x + _side * column * STEP, TOP + 0.059, _home.z + z)


func _mount(body: PhysicsBody3D, p: Vector3, id: StringName) -> void:
	body.collision_layer = PhysicsLayers.PIN_CONTACT
	body.collision_mask = PhysicsLayers.PINS | PhysicsLayers.LOOSE | PhysicsLayers.HELD_PIN
	body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.mounted_id(id, _deck._number))
	_deck.add_child(body)
	body.global_position = p


func _bar(p: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "TrackRail"
	body.physics_material_override = _pad
	_mount(body, p, &"distributor.belt_rail")
	_rail_face(body, size)
	return body


## The sole of a pin strikes the middle of the stop at the end of its run. For two solids the engine
## keeps only four points of contact, and with one flat bar the nearest edge of a tilted sole can be
## missing from them. The pin then enters the steel by up to 2 mm. Four solids in the same outline
## stop each quarter of the sole. To look at, the bar stays in one piece.
func _quarter(stop: StaticBody3D, size: Vector3) -> void:
	(stop.get_child(-1) as CollisionShape3D).disabled = true
	var part := BoxShape3D.new()
	part.size = Vector3(size.x * 0.5, size.y * 0.5, size.z)
	for x: float in [-0.25, 0.25]:
		for y: float in [-0.25, 0.25]:
			var solid := CollisionShape3D.new()
			solid.shape = part
			solid.position = Vector3(size.x * x, size.y * y, 0.0)
			stop.add_child(solid)


# Leave the sweep of the head station clear below the guide.
func _rail(x: float, start: float) -> void:
	var end := ROW * 2.81
	var bracket := ROW * 2.15
	_bar(_point(x, (start + bracket) * 0.5), Vector3(0.016, 0.064, bracket - start))
	_bar(_point(x, (bracket + end) * 0.5) + Vector3.UP * 0.034,
		Vector3(0.016, 0.024, end - bracket))


func _funnel(a: Vector3, b: Vector3) -> void:
	var rail := _bar((a + b) * 0.5, Vector3(0.006, 0.069, a.distance_to(b)))
	rail.rotation.y = atan2(b.x - a.x, b.z - a.z)


func _gate(p: Vector3, size: Vector3) -> Gate:
	var guide := Gate.new()
	guide.name = "BeltStop"
	guide.mass = 0.42
	guide.lock_rotation = true
	guide.gravity_scale = 0.0
	guide.axis_lock_linear_x = true
	guide.axis_lock_linear_z = true
	guide.physics_material_override = _pad
	guide.rest_y = p.y
	_mount(guide, p, &"distributor.guide_tab")
	_rail_face(guide, size)
	return guide


func _span(column: int, start: float, end: float) -> void:
	var track := StaticBody3D.new()
	track.name = "GreenBelt"
	track.physics_material_override = _pad.duplicate()
	var point := _point(column, (start + end) * 0.5)
	point.y = TOP - 0.006
	_mount(track, point, &"distributor.belt")
	for side: int in [-1, 1]:
		Bow._bar(track, Vector3(side * 0.037, 0, 0), Vector3(0.064, 0.012, end - start), _deck.transfers.rubber)
	_columns[column].append(track)
	_deck.transfers.belt.mount_transfer(track)


func release() -> void:
	load = null
	target = 0
	_column = 1
	_switching = false
	_straight = false


func reset() -> void:
	release()
	for guide: Gate in _gates:
		guide.raised = guide in _end.values() and guide != _end[1]
		guide.global_position.y = guide.rest_y + (OPEN if guide.raised else 0.0)
		guide.linear_velocity = Vector3.ZERO
	if _entry != null:
		_entry.raised = true
		_entry.global_position.y = _entry.rest_y + OPEN
		_entry.linear_velocity = Vector3.ZERO


## A spare at rest where the feed cords leave it: behind the gate, which a full head bow keeps shut.
func queue_spare(pin: Pin) -> void:
	var across := Basis(Vector3.RIGHT, -PI * 0.5)
	var at := Vector3(_home.x, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M + 0.002, _home.z - 0.208 - 0.007 - Pin.HEIGHT_M * 0.5)
	pin.spot = 0
	pin.release_at(Transform3D(across, at - across * MID), Pin.State.DISTRIBUTOR)
	if _entry != null:
		_entry.raised = false
		_entry.global_position.y = _entry.rest_y


func busy() -> bool:
	return load != null and not _straight


func _station() -> int:
	for waiting: bool in [false, true]:
		for position: int in (_queue if waiting and not PinDeck.loads_early else _routes):
			if _deck._blocked.has(position) or _deck.transfers.incoming(position) != null:
				continue
			if not waiting and (_deck.holder_pin(position) != null or not _deck.receives(position)):
				continue
			if not PinDeck.loads_early and BEHIND.has(position) and _parked(BEHIND[position]):
				continue
			if not _parked(position):
				return position
	return 0


func serves(position: int) -> bool:
	return position in _routes


func _head() -> int:
	return 8 if _side < 0 else 9


## The next pin for this side has left its shovel while another still waits at the shut gate.
## Fed on, it would climb that one's side and wedge in the funnel.
func backed_up() -> bool:
	var ahead := INF
	for pin: Pin in _deck.pins:
		if waits(pin):
			ahead = pin.to_global(MID).z
	if ahead == INF:
		return false
	for pin: Pin in _deck.pins:
		if pin == load or pin.spot != 0 or pin.state not in FED or waits(pin):
			continue
		var mid := pin.to_global(MID)
		if absf(mid.y - _home.y) > 0.26 or mid.z > ahead or mid.z < _home.z - 0.97:
			continue
		if int(_deck._on_path.get(pin, {}).get("tray", -1)) >= 0:
			continue # The lift itself rests with this one.
		var side := signf(mid.x - _deck._center_x)
		if pin.state == Pin.State.PATH:
			side = _deck.transfers.next_side
		elif absf(mid.x - _deck._center_x) < 0.03:
			side = _deck.transfers.sent_side
		if side == _side:
			return true
	return false


## No room for another pin until the table asks for the rack: the head bow is taken, and so is
## the place behind the gate.
func full() -> bool:
	if not _parked(_head()) or (_deck.holder_pin(_head()) == null and _deck.receives(_head())):
		return false
	return _deck.pins.any(waits)


## The spare rests here by design, with its head at the shut gate.
func waits(pin: Pin) -> bool:
	if _entry == null or _entry.raised or pin == load or pin.spot > 0 or pin.state not in FED:
		return false
	var mid := pin.to_global(MID) - _home
	return absf(mid.x) < 0.12 and absf(mid.y) < 0.2 and mid.z < -0.230 and mid.z > -0.60


func _parked(position: int) -> bool:
	for body: Pin in _deck.pins:
		if body.state == Pin.State.DISTRIBUTOR and body.spot == position:
			return true
	return false


## A pin following nose to tail keeps the gate from dropping behind the load. The feed
## cords rest until the load is clear, so that they do not push it off its track.
func crowded() -> bool:
	if load == null or _entry == null or _entry.global_position.y - _entry.rest_y < 0.02:
		return false
	# With its weight still on the cords the load would come to rest with them.
	if load.to_global(load.center_of_mass).z < _home.z - 0.16:
		return false
	return _followed(-0.62)


## A loose pin lies between the load and this distance from the head bow.
func _followed(from: float) -> bool:
	var lead := load.to_global(MID).z
	for pin: Pin in _deck.pins:
		if pin == load or pin.spot != 0 or pin.state not in FED:
			continue
		var mid := pin.to_global(MID)
		if absf(mid.x - _home.x) < 0.12 and absf(mid.y - _home.y) < 0.2 and mid.z < lead and mid.z > _home.z + from:
			return true
	return false


## Pins past the guide on this side that have no bow yet.
func queued() -> int:
	var count := 0
	for pin: Pin in _deck.pins:
		if pin == load or pin.spot != 0 or pin.state not in FED:
			continue
		var mid := pin.to_global(MID) - _home
		if mid.x * _side > -0.12 and mid.y > -0.15 and mid.z > -0.60 and mid.z < 0.05:
			count += 1
	return count


func _sample() -> void:
	for pin: Pin in _deck.pins:
		if pin.state != Pin.State.DISTRIBUTOR or pin.spot != 0:
			continue
		var mid := pin.to_global(MID) - _home
		if not PinDeck.loads_early and absf(mid.x) < 0.071 and absf(mid.y) < 0.15 and mid.z > 0.030 and mid.z < ROW * 2.0:
			# This one ran on past the head bow. Only the station in front of it is left.
			var front := 2 if _side < 0 else 3
			if not _parked(front) and _deck.transfers.incoming(front) == null and not _deck._blocked.has(front):
				target = front
				load = pin
				_column = 1
				_straight = true
				return
			continue
		if absf(mid.x) > 0.071 or absf(mid.y) > 0.15 or mid.z < -0.230 or mid.z > 0.030:
			continue
		if not _bow(_head()).supported(pin):
			continue
		target = _station()
		if target > 0:
			load = pin
			_column = _track(target)
		return


func _drive(column: int, speed: float, cross: float, far := false) -> void:
	# A pin that came in on the load's tail lies past the gate. The belts under it rest once
	# the load's weight is off them, unless the load has stalled and needs their pull again.
	var held := not PinDeck.loads_early and load != null and _followed(-0.39) and not _deck.transfers.stalls(load)
	for body: PhysicsBody3D in _columns[column]:
		if not far and body.global_position.z > _home.z + 0.21:
			continue
		if not PinDeck.loads_early and load != null:
			# The pin parked in front stays on a resting belt.
			if body.global_position.z > _deck._station_points[target - 1].z + 0.21:
				continue
			if held and body.global_position.z + SEP < load.to_global(load.center_of_mass).z:
				continue
		var run := _deck.transfers.belt.runs[body.get_rid()]
		run.demand = speed
		run.cross_demand = cross


func _control(power: bool) -> void:
	if not power:
		return
	if load == null:
		_sample()
	if load == null:
		for pin: Pin in _deck.pins:
			if pin.state == Pin.State.DISTRIBUTOR and pin.spot == _head():
				return
		_drive(1, RUN_SPEED, 0.0)
		return
	var mid := load.to_global(MID)
	var p := _deck._station_points[target - 1]
	if load.state != Pin.State.DISTRIBUTOR or mid.y < TOP - 0.15:
		release()
		return
	if load.spot > 0:
		release()
		return
	var offset := mid - _home
	# The switch bears on the belly, close to the widest ring.
	# The crown can be off centre even with the belly on its rail.
	var belly := load.to_global(Vector3.UP * Pin.HOLDER_GRIP)
	var aligned := absf(belly.x - p.x) < 0.016 and absf(mid.x - p.x) < 0.032
	var vz := absf(load.linear_velocity.z)
	if not _straight and not _switching:
		if _column == 1:
			_straight = true
		elif offset.z > -0.021 and vz < 0.15:
			_switching = true
		else:
			_drive(1, 0.30 if offset.z > -0.058 else RUN_SPEED, 0.0)
			return
	if _switching:
		var next := 0 if _column == 0 else 2
		var low := mini(1, _column)
		var high := maxi(1, _column)
		_end[next].raised = false
		var clear := _end[next].global_position.y < _end[next].rest_y + 0.02
		for i: int in range(low, high):
			var gate := _cross[i]
			gate.raised = true
			clear = clear and gate.global_position.y > gate.rest_y + 0.115
		if absf(belly.x - p.x) < 0.018 and absf(mid.x - p.x) < 0.036:
			_straight = true
			_switching = false
		else:
			if clear:
				var cross := _side * signi(_column - 1) * CROSS_SPEED
				# Driven on meanwhile, the belly can climb onto the bow in front, which has no cross
				# rollers. The pin then stays behind on that end and wedges askew.
				var along := 0.2 if PinDeck.loads_early else 0.0
				for i: int in range(low, high + 1):
					_drive(i, along, cross)
			return
	if p.z - _home.z > 0.1:
		_end[_column].raised = true
		if target == 1:
			_through.raised = true
		if _end[_column].global_position.y < _end[_column].rest_y + 0.115:
			return
	if absf(mid.z - p.z) < 0.018 and aligned and load.linear_velocity.length() < 0.13:
		if _bow(target).supported(load):
			load.spot = target
			release()
			return
	_drive(_column, 0.21 if mid.z > p.z - 0.062 else RUN_SPEED, 0.0, true)


func step(dt: float, powered: bool) -> void:
	if powered:
		for guide: Gate in _gates:
			guide.raised = false
		for column: int in _end:
			if column != 1:
				_end[column].raised = true
	_control(powered)
	for guide: Gate in _gates:
		guide.step(dt)
	if _entry == null and not PinDeck.loads_early:
		# Added after every other body, whose contacts then resolve in the order they always had.
		_entry = _gate(_point(1, -0.208), Vector3(0.132, 0.058, 0.010))
		_entry.raised = not _parked(_head())
		_entry.global_position.y += OPEN if _entry.raised else 0.0
	if _entry != null:
		var head := _bow(_head())
		var past := load != null and load.to_global(MID).z > _home.z - 0.012
		if not PinDeck.loads_early and (past or head.opening or _parked(head.spot)):
			_entry.raised = false
		elif PinDeck.loads_early or head.shut():
			_entry.raised = true
		_entry.step(dt)


# Each stop rides on two vertical posts. Its mesh shares the frame of the
# contact face so its visible position follows the rigid body.
static var _shapes: Dictionary[Vector3, ArrayMesh] = {}


func _rail_face(body: PhysicsBody3D, size: Vector3) -> void:
	Bow._bar(body, Vector3.ZERO, size, _finish)
	if DisplayServer.get_name() == "headless":
		return
	var across := size.x > size.z
	var length := maxf(size.x, size.z)
	var width := minf(size.x, size.z)
	var key := Vector3(width, size.y, length)
	var face := body.get_child(-1).get_child(0) as MeshInstance3D
	if not _shapes.has(key):
		var part := SurfaceTool.new()
		part.begin(Mesh.PRIMITIVE_TRIANGLES)
		var web := BoxMesh.new()
		web.size = Vector3(width * 0.73, size.y - 0.006, length)
		part.append_from(web, 0, Transform3D.IDENTITY)
		for sign_y: float in [-1.0, 1.0]:
			var cap := BoxMesh.new()
			cap.size = Vector3(width, 0.004, length)
			var p := Vector3.UP * sign_y * (size.y * 0.5 - 0.002)
			part.append_from(cap, 0, Transform3D(Basis.IDENTITY, p))
		_shapes[key] = part.commit()
	face.mesh = _shapes[key]
	if across:
		face.rotation.y = PI * 0.5
	if body is Gate:
		for end: float in [-1.0, 1.0]:
			var z := end * (length * 0.5 - 0.012)
			_post(face, Vector3(0, -0.075, z), 0.0031, 0.185, _finish)
			_post(face, Vector3(0, size.y * 0.5, z), 0.0055, 0.004, _bushing)


func _post(face: MeshInstance3D, p: Vector3, radius: float, height: float, material: Material) -> void:
	var stem := CylinderMesh.new()
	stem.top_radius = radius
	stem.bottom_radius = radius
	stem.height = height
	stem.radial_segments = 8
	stem.rings = 1
	var part := MeshInstance3D.new()
	part.mesh = stem
	part.position = p
	part.material_override = material
	face.add_child(part)
