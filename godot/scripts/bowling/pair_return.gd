class_name PairReturn
extends RefCounted
## Two pit entrances, one interlocked passage to the return track.
## OSM 1-8/9, 2-19. Points fitted to the exported door, rails and drums.
## BallReturn uses those references to sense the rolling ball.
const Link := preload("res://scripts/mechanics/shaft_link.gd")
const LOCK_SECONDS: float = 3.4
const OPEN_SECONDS: float = 7.0 / 30.0
## The hanging stop across the pit, immediately ahead of the elevator.
const PIT_BOARD := &"ball_return.ball_cushion"
const KICK_IMPULSE_NS := 32.0 # Estimated impulse normal to the back of the board.
const RELIEF_PRELOAD_N := 68.0
const RELIEF_DAMPING_S := 0.20 # Estimated response time of the lower guide linkage.
const RELIEF_TORQUE_PER_N := 10.0 # Estimated mechanical advantage of the loaded comb linkage, N·m/N.
## Both handed leaves pull inward across the rear of the accelerator.
const OPEN_ANGLE := PI / 2.0
const LEAF_INERTIA := 0.024 # Estimated kg m² about the vertical pivot.
const LEAF_REACH_M := 0.252
## Where a delivery leaves the band. From here it rolls on to the closed door and leans on it.
const ENTRY_OFFSET_M := 0.315
## The outer face of a closed panel, from the centre of the pair.
const PANEL_FACE_M := 0.137
const LOCK_TRAVEL: float = 0.010
const KEY_CLEARANCE := 0.003 # Modelled clearance with the button pressed, OSM 5-12.
const KEY_TOUCH_M := 0.003 # Rolling contact with the button.
const SHUT_DELAY_S := 0.1 # Gameplay assumption.
const Circuit := LaneSimulation.ServiceCircuit
const ENTRY_POINT: int = 2
const DRUM_POINT: int = 8
const DRUM_OFFSET := Vector3(0.0, -0.1895, -1.110)
const TRACK_POINT: int = 10
## Fitted to the outer edge of the sheet and the 252 mm circular panel.
const LIP_TO_PANEL_M := 0.070
const OPENING_RADIUS_M := 0.118
const ReturnTrack := preload("res://scripts/game/return_track.gd")
const FloorReturn := preload("res://scripts/bowling/floor_return.gd")
var track: ReturnTrack
var floor_service: FloorReturn
var _door_pins: Array[Pin] = [null, null]
var _profile := PackedVector2Array(Pin.PROFILE)
## The button on each closed leaf, in world space.
var _buttons: Array[AABB] = []
## Set while a pin has let a panel go, and how long no pin has been at that opening.
var _pin_opened := false
var _pin_gone_s := 0.0

var first: int
var _controller: LaneController
var solver: RefCounted
var belt_y := -0.081
var _pressure: Array[float] = [0.0, 0.0]
var _pulley: Node3D
var _pulley_rest: Basis
var _pulley_angle := 0.0
var _drum: Link
var _cushions: Array[Node3D] = []
var _cushion_rests: Array[Basis] = []
var _shock: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var _moment: Array[float] = [0.0, 0.0]
var doors: Array[Node3D] = []
var bolts: Array[Node3D] = []
var _rests: Array[Transform3D] = []
var _bolt_y: Array[float] = []
var _timers: Array[float] = [0.0, 0.0]
## Travel from the closed stop (0) to perpendicular (1). The panels
## share the same sweep, so only one can leave its closed stop at a time.
var _open: Array[float] = [0.0, 0.0]
var _goal: Array[float] = [0.0, 0.0]
var _by_hand: Array[bool] = [false, false]
var _hinge_speed: Array[float] = [0.0, 0.0]
var _bolt_speed: Array[float] = [0.0, 0.0]
## A door can close before the preceding ball has exited the powered
## section. Keep both gates interlocked until that body clears the track.
var _occupants: Dictionary[int, bool] = {}
var _entering: int = 0
var active_side: int = -1
## Both manual hinges block automatic admission through the end of closing.
var manual: bool:
	get:
		return _by_hand[0] or _by_hand[1]
var axis_x: float
var head_z: float


func fit(assembly: MachinePairAssembly, controller: LaneController) -> void:
	_controller = controller
	first = assembly.odd_number
	axis_x = assembly.equipment[&"ball_accelerator.assembly"].global_position.x
	track = ReturnTrack.new()
	track.name = "ReturnTrack%02d" % first
	CenterBuilding.find(controller.get_tree()).add_child(track)
	head_z = ComponentRegistry.node_of(&"lane.pin_deck").global_position.z
	track.mount(assembly)
	track.fit_drum(Vector3(axis_x, 0.0, head_z) + DRUM_OFFSET)
	var belt := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"ball_accelerator.flat_belt", first))
	if belt.has_volume():
		belt_y = belt.position.y
	_pulley = assembly.equipment[&"ball_accelerator.assembly"].find_child("ball_accelerator_front_pulley", true, false)
	_pulley_rest = _pulley.basis
	# The native motor supplies shaft travel from its angular momentum
	# and the total belt load. The front drum has its own inertia and
	# turns on its X bearing through the same flexible coupling as the table.
	var shell := _pulley.get_node("ball_accelerator_front_pulley__col") as StaticBody3D
	_drum = PinsetterView._fit_link(shell)
	_drum.axis_lock_linear_x = true
	_drum.axis_lock_linear_y = true
	_drum.axis_lock_linear_z = true
	_drum.axis_lock_angular_y = true
	_drum.axis_lock_angular_z = true
	for machine: Node3D in assembly.machines:
		var cushion := machine.find_child("ball_return_ball_cushion", true, false) as Node3D
		_cushions.append(cushion)
		_cushion_rests.append(cushion.basis)
		var mount := machine.find_child("ball_return_ball_door", true, false) as MeshInstance3D
		var door := _fit_leaf(mount)
		var bolt := machine.find_child("ball_return_ball_door_solenoid", true, false) as Node3D
		doors.append(door)
		var button := door.find_child("ball_return_ball_door__mesh_01", true, false) as MeshInstance3D
		_buttons.append(button.global_transform * button.get_aabb())
		bolts.append(bolt)
		_rests.append(door.transform)
		_bolt_y.append(bolt.position.y)


## The imported steel mesh combines the circular panel and the arm
## and shaft. Keep the mounting steel and its cable in their rest pose.
## The imported convex collider already encloses only the moving panel.
static func _fit_leaf(mount: MeshInstance3D) -> Node3D:
	var collider := mount.get_node("ball_return_ball_door__col") as PhysicsBody3D
	var shape := (collider.get_child(0) as CollisionShape3D).shape as ConvexPolygonShape3D
	var points := shape.points
	var bounds := AABB(points[0], Vector3.ZERO)
	for point: Vector3 in points:
		bounds = bounds.expand(point)
	var hinge := Vector3(bounds.get_center().x, 0.0, bounds.position.z)
	var data := mount.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var faces: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var fixed := PackedInt32Array()
	var moving := PackedInt32Array()
	# The panel and its key lever sit on the outside of the arm.
	for i: int in range(0, faces.size(), 3):
		var panel := true
		for j: int in 3:
			var point := vertices[faces[i + j]]
			if point.z < bounds.position.z - 0.001 or point.x > bounds.end.x + 0.001:
				panel = false
				break
		if panel:
			moving.append_array(faces.slice(i, i + 3))
		else:
			fixed.append_array(faces.slice(i, i + 3))
	var material := mount.get_active_material(0)
	var pivot := MeshInstance3D.new()
	var pin := CylinderMesh.new()
	pin.top_radius = 0.008
	pin.bottom_radius = pin.top_radius
	pin.height = 0.06
	pin.material = material
	pivot.mesh = pin
	pivot.name = "DoorHinge"
	mount.add_child(pivot)
	pivot.position = hinge
	var leaf := MeshInstance3D.new()
	leaf.name = "DoorPanel"
	pivot.add_child(leaf)
	leaf.position = -hinge
	leaf.mesh = _steel(data, moving, material)
	# End the stationary arm at the new hinge, clear of the ball path.
	for index: int in fixed:
		vertices[index].z = minf(vertices[index].z, hinge.z)
	data[Mesh.ARRAY_VERTEX] = vertices
	mount.mesh = _steel(data, fixed, material)
	collider.reparent(leaf)
	# Swing about the hinge pin. A spring at the centre of the
	# panel would cut across the opening while accelerating and
	# could hit a stationary ball waiting on the outside.
	if collider is Link:
		var bearing := Transform3D(Basis.IDENTITY, hinge)
		for part: Node in collider.get_children():
			if part is CollisionShape3D:
				part.transform = bearing.affine_inverse() * collider.transform * part.transform
		collider.seat = bearing
		collider.axis_lock_linear_x = true
		collider.axis_lock_linear_y = true
		collider.axis_lock_linear_z = true
		collider.axis_lock_angular_x = true
		collider.axis_lock_angular_z = true
	mount.get_node("ball_return_ball_door__mesh_01").reparent(leaf)
	return pivot


static func _steel(data: Array, indices: PackedInt32Array, material: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	data[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	mesh.surface_set_material(0, material)
	return mesh


func reset() -> void:
	_door_pins.fill(null)
	_pin_opened = false
	active_side = -1
	_pulley_angle = 0.0
	_pulley.basis = _pulley_rest
	_drum.reset_bearing()
	_hinge_speed.fill(0.0)
	_bolt_speed.fill(0.0)
	_occupants.clear()
	_entering = 0
	for i: int in 2:
		_shock[i] = Vector2.ZERO
		_moment[i] = 0.0
		_cushions[i].basis = _cushion_rests[i]
		_pressure[i] = 0.0
		_open[i] = 0.0
		_goal[i] = 0.0
		_by_hand[i] = false
		_timers[i] = 0.0
		doors[i].transform = _rests[i]
		bolts[i].position.y = _bolt_y[i]


func cushion_hit(side: int, impulse: float, at: Vector3) -> void:
	_moment[side] += maxf(0.0, _cushions[side].global_position.y - at.y) * impulse


func kick_pit_board(side: int, at: Vector3) -> void:
	# A strike lower down has more leverage. The same pivot receives any
	# opposing ball impacts. Only the moving collider pushes the contents.
	cushion_hit(side, -KICK_IMPULSE_NS, at)


## Only sustained pressure takes up the spring preload. The linkage
## acts on the same hinge as a ball impact or a kick from the grating.
func _relief_impulse(side: int, load_n: float, delta: float) -> float:
	_pressure[side] = lerpf(_pressure[side], load_n, delta / (RELIEF_DAMPING_S + delta))
	return maxf(0.0, _pressure[side] - RELIEF_PRELOAD_N) * RELIEF_TORQUE_PER_N * delta


func drive(delta: float, link: AcceleratorLink) -> void:
	track.drive(delta, link.energized() and not link.latched)
	solver = link.drum
	link.step_drum(delta)
	if link.drum_rpm > 0.0:
		_pulley_angle = fposmod(_pulley_angle + link.drum_rpm * TAU / 60.0 * delta, TAU)
		_pulley.basis = _pulley_rest * Basis(Vector3.LEFT, _pulley_angle)
	for side in 2:
		# A loaded comb can push the board forward so a second pin
		# bridging the shovel rolls back onto the sheet.
		var view := _controller.machine_view(first + side) if _controller != null else null
		var load := 0.0
		if view != null and view.elevator != null and not view.driver.paused:
			load = view.elevator.comb_force()
		_moment[side] -= _relief_impulse(side, load, delta)
		if _moment[side] == 0.0 and _shock[side] == Vector2.ZERO:
			continue
		_shock[side] = cushion_step(_shock[side], _moment[side], delta, solver)
		_moment[side] = 0.0
		_cushions[side].basis = _cushion_rests[side] * Basis(Vector3.RIGHT, _shock[side].x)


## Integrate a board about its pivot after a signed angular impulse.
## The service preview uses this same hinge without touching a lane.
static func cushion_step(hinge: Vector2, moment: float, delta: float, drive: RefCounted = null) -> Vector2:
	if drive != null:
		return drive.cushion_step(hinge, moment, delta)
	var angle := hinge.x
	hinge.y += (moment - delta * (3300.0 * hinge.x + 310.0 * hinge.y)) / 11.5
	hinge.x += hinge.y * delta
	if moment == 0.0 and angle * hinge.x <= 0.0:
		return Vector2.ZERO
	if absf(hinge.x) >= deg_to_rad(4.0):
		return Vector2(signf(hinge.x) * deg_to_rad(4.0), 0.0)
	return hinge


func detect(side: int) -> void:
	_timers[side] = LOCK_SECONDS


func pin_at_door(side: int) -> Pin:
	var pin := _door_pins[side]
	if not is_instance_valid(pin) or not pin.is_free() or pin.freeze:
		_door_pins[side] = null
	return _door_pins[side]


func _leading_end(pin: Pin, inward: float) -> Vector3:
	return pin.to_global(Vector3.UP * Pin.HEIGHT_M) if pin.global_basis.y.x * inward > 0 else pin.global_position


## A pin hit end-on can overhang the outer edge of the sheet, with one end
## at the ball door. The inlet guides no longer touch that end.
func on_door_lip(pin: Pin, side: int) -> bool:
	var current := pin_at_door(side)
	if current != null and pin != current:
		return false
	var open := active_side == side and _open[side] > 0.0
	# An unloaded pin can fall back onto the sheet after the lock expires.
	if not open and not lock_demand(side):
		_door_pins[side] = null
		return false
	var inward := 1.0 if side == 0 else -1.0
	var center := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	var axis := pin.global_basis.y
	var nose := _leading_end(pin, inward)
	var key := door_entry(side)
	key.x = doors[side].global_position.x
	var gap := (key.x - nose.x) * inward
	if current == null:
		# A pin with its end at the door can still have a shoulder on the jamb.
		var span := absf(center.z - key.z) + absf(axis.z) * Pin.HEIGHT_M * 0.5
		if gap > LIP_TO_PANEL_M or absf(axis.x) < 0.85 or span > OPENING_RADIUS_M \
				or (nose - key).slide(Vector3.RIGHT).length() > OPENING_RADIUS_M:
			return false
		if solver != null and not solver.clears_jamb(pin.global_position.z - key.z, axis.z, OPENING_RADIUS_M, _profile):
			return false
		_door_pins[side] = pin
	elif gap > 0.115 or absf(center.z - key.z) > 0.18 or absf(axis.x) < 0.55 or center.y > -0.07:
		_door_pins[side] = null
		return false
	leaf_reaction(pin)
	# Momentum comes from the sheet, the gate and an actual ball
	# striking the exposed end.
	return true


## A ball that leans on the panel presses the button near its top, which frees the bolt (OSM 1-9,
## Figure 1-5 item 4, and 5-12). A pin on the band lies below the button, so a pin in front of the
## door keeps the ball off it and the door shut.
func key_pressed(side: int, ball: BowlingBall) -> bool:
	var button := _buttons[side]
	var at := ball.global_position
	return at.distance_to(at.clamp(button.position, button.end)) <= BowlingBall.RADIUS_M + KEY_TOUCH_M


## A pin on the band lies below the button, but a pin that a ball knocks off the deck can hit it. For
## that reason the solenoid holds the bolt down in the first seconds after a ball (OSM 1-9). With a
## failed lock such a pin lets its own door go. The spring shuts the panel again when no pin is left
## at the opening. Outside those seconds a pin does not open the door: the manual names no other case,
## and a rack that the sweep pushes in piles up as high as the button here (gameplay_assumption).
func _pins_at_buttons(delta: float) -> void:
	if _pin_opened:
		_pin_gone_s = 0.0 if _pin_at_opening(active_side) else _pin_gone_s + delta
		if _pin_gone_s > SHUT_DELAY_S:
			release()
		return
	if active_side != -1 or manual or not _occupants.is_empty():
		return
	for side: int in 2:
		if not lock_demand(side) or _bolt_y[side] - bolts[side].position.y > KEY_CLEARANCE or not _pin_on_button(side):
			continue
		# While the band stands still the door stays shut. A pin would lie in it until the machine
		# runs again and keep the other lane's ball out (a simulation choice).
		if _controller.machine(first + side).store.get_field(&"distributor.motor", ComponentStore.FIELD_OPERATIONAL_STATUS) != "running":
			continue
		admit(side)
		if active_side == side:
			_pin_opened = true
			_pin_gone_s = 0.0
			return


func _pin_on_button(side: int) -> bool:
	var button := _buttons[side].grow(KEY_TOUCH_M)
	var middle := button.get_center()
	for pin: Pin in _pins(side):
		if pin.freeze or pin.global_position.distance_to(middle) > Pin.HEIGHT_M + 0.1 or not pin.is_free():
			continue
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			var plate := state.get_contact_collider_object(i) as PhysicsBody3D
			if plate != null and doors[side].is_ancestor_of(plate) and state.get_contact_impulse(i).length() > 0.0 \
					and button.has_point(state.get_contact_local_position(i)):
				return true
	return false


## A pin that can reach into the opening from where it is. Once it is wholly past the plane of the
## panel it no longer keeps that open.
func _pin_at_opening(side: int) -> bool:
	var entry := door_entry(side)
	for pin: Pin in _pins(side):
		if not pin.is_free():
			continue
		var middle := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if absf(middle.x - axis_x) > PANEL_FACE_M + Pin.HEIGHT_M * 0.5 or absf(middle.z - entry.z) > 0.16 or middle.y > 0.1:
			continue
		var away := absf(middle.x - axis_x)
		var half := absf(pin.global_basis.y.x) * Pin.HEIGHT_M * 0.5
		# A pin at rest beside the opening does not keep it open.
		if away + half > PANEL_FACE_M and (away - half < PANEL_FACE_M or pin.linear_velocity.length() > 0.05):
			return true
	return false


func _pins(side: int) -> Array[Pin]:
	var view := _controller.machine_view(first + side) if _controller != null else null
	if view == null or view.deck == null:
		return []
	return view.deck.pins


## A failed branch still has a command at the CPU. Never drive a bolt
## down on an open or manually held leaf.
func lock_demand(side: int) -> bool:
	return _timers[side] > 0.0 and not _by_hand[side] and active_side != side


func _drive_lock(side: int) -> bool:
	if not lock_demand(side):
		return false
	var number := first + side
	var sim := _controller.machine(number)
	if not sim.power.contactors_on or not sim.state_machine.drive_command() or _controller.machine_view(number).driver.paused:
		return false
	var branch := sim.service
	# Only a short on a closed, powered circuit needs a replay input.
	if branch.has_defect(Circuit.DOOR, "short_coil") and not branch.fuse_open(Circuit.DOOR) \
			and branch.connected(Circuit.DOOR) and not branch.terminal_open(Circuit.DOOR):
		_controller.machine_input(number, &"motion_completed", {"component_id": Circuit.DOOR, "action": &"door_drive"})
	return branch.conducts(Circuit.DOOR)


func admit(side: int, ball: BowlingBall = null) -> bool:
	if manual or not _occupants.is_empty():
		return false
	if active_side == -1:
		# The incoming ball depresses the key. Even after the command
		# ends the bolt must physically retract past the lever.
		if _bolt_y[side] - bolts[side].position.y > KEY_CLEARANCE or _drive_lock(side):
			return false
		active_side = side
		_goal[side] = 1.0
		_entering = ball.get_instance_id() if ball != null else 0
	elif _pin_opened and active_side == side and ball != null:
		_pin_opened = false
		_entering = ball.get_instance_id()
	if _entering != 0 and (ball == null or _entering != ball.get_instance_id()):
		return false
	# A pin can load the hinge a fraction of a degree off its stop.
	# Measure clearance at the outer edge, as at the lock key. Requiring
	# exact equality here reverses the feed under an admitted ball.
	var overhang := LEAF_REACH_M * sin(OPEN_ANGLE * (1.0 - _open[side]))
	return active_side == side and not is_closing(side) and overhang <= KEY_CLEARANCE


## A stopped delivery can be partway through the automatic swing.
## Keep that leaf reserved when the mechanic takes over the hinge.
func admitting(ball: BowlingBall) -> bool:
	return active_side >= 0 and not is_closing(active_side) and _entering == ball.get_instance_id()


## The open door belongs to the ball that pressed its button. The next one waits until it is shut.
func taken(side: int, ball: BowlingBall) -> bool:
	return active_side == side and not manual and not _pin_opened and not admitting(ball)


## A delivery can be saved straddling an open entrance after a power cut.
## Restore the panel with the delivery, before the first contact solve.
## The mechanic must still take the handle to perform a manual pull.
func restore_entrance(side: int, ball: BowlingBall) -> void:
	if active_side != -1:
		return
	active_side = side
	_entering = ball.get_instance_id()
	if not entrance_occupied(side):
		active_side = -1
		_entering = 0
		return
	_goal[side] = 1.0
	_open[side] = 1.0
	doors[side].basis = _rests[side].basis * Basis(Vector3.UP, OPEN_ANGLE)


func entrance_occupied(side: int) -> bool:
	if active_side != side or not is_instance_id_valid(_entering):
		return false
	var ball := instance_from_id(_entering) as BowlingBall
	if ball == null:
		return false
	var seat := door_entry(side)
	var reach := absf(seat.z - doors[side].global_position.z) + BowlingBall.RADIUS_M
	var at := ball.global_position
	return not waits_outside(at) and absf(at.z - seat.z) < reach and absf(at.y - seat.y) < reach


## What is left between a ball on the band and the closed panel of its door.
func door_gap(at: Vector3) -> float:
	return absf(at.x - axis_x) - PANEL_FACE_M - BowlingBall.RADIUS_M


## A ball that leans on the panel from the band is still outside, whichever way the panel stands.
func waits_outside(at: Vector3) -> bool:
	return door_gap(at) > -0.003


func open_by_hand(side: int) -> void:
	var other := 1 - side
	if active_side == other:
		if entrance_occupied(other):
			return
		# Return the other leaf to its closed stop before this one moves.
		# This also takes over an interrupted automatic swing in place.
		_by_hand[other] = true
		_goal[other] = 0.0
	if not entrance_occupied(side):
		_entering = 0
	active_side = side
	_pin_opened = false
	_by_hand[side] = true
	_goal[side] = 1.0


func is_manual(side: int) -> bool:
	return side >= 0 and side < 2 and _by_hand[side]


func is_closing(side: int) -> bool:
	return side >= 0 and (side == active_side or is_manual(side)) and _goal[side] == 0.0


func held_open(side: int = -1) -> bool:
	if side == -1:
		side = active_side
	return is_manual(side) and not is_closing(side) and _open[side] == _goal[side]


func select_side(side: int) -> void:
	if side >= 0 and held_open(side):
		active_side = side


func close_by_hand(side: int) -> void:
	if not is_manual(side) or is_closing(side):
		return
	if entrance_occupied(side):
		# On walkaway the stopped delivery still holds its own leaf open.
		_by_hand[side] = false
		return
	_goal[side] = 0.0
	if active_side == side and is_manual(1 - side) and not is_closing(1 - side):
		active_side = 1 - side


func release(ball: BowlingBall = null) -> void:
	_goal.fill(0.0)
	_entering = 0
	_pin_opened = false
	if ball != null:
		reserve_track(ball)


## Restoring a stopped guide must leave manually operated hinges alone.
func reserve_track(ball: BowlingBall) -> void:
	_occupants[ball.get_instance_id()] = true


func clear_track(ball: BowlingBall) -> void:
	if _entering == ball.get_instance_id():
		if manual:
			_entering = 0
		else:
			release()
	_occupants.erase(ball.get_instance_id())


## Integrate the coil plunger and the hinged plate in their single
## constrained axes. The mechanical stops absorb the remaining impulse.
## Use a short substep even for long service-clock advances.
func _move_bolt(side: int, locked: bool, delta: float) -> void:
	var travel := _bolt_y[side] - bolts[side].position.y
	var target := LOCK_TRAVEL if locked else 0.0
	while delta > 0.0:
		var h := minf(1.0 / 240.0, delta)
		delta -= h
		_bolt_speed[side] += (1900.0 * (target - travel) - 46.0 * _bolt_speed[side]) * h
		travel += _bolt_speed[side] * h
		if travel <= 0.0 or travel >= LOCK_TRAVEL:
			travel = clampf(travel, 0.0, LOCK_TRAVEL)
			_bolt_speed[side] = 0.0
			if travel == target:
				break
	bolts[side].position.y = _bolt_y[side] - travel


## Return the impulse from a loaded door to its hinge. The two imported
## panels have opposite handedness. Locked bolts carry the full reaction.
func leaf_reaction(body: RigidBody3D) -> void:
	if active_side < 0 or body.get_contact_count() == 0:
		return
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null:
		return
	for i: int in state.get_contact_count():
		var plate := state.get_contact_collider_object(i) as PhysicsBody3D
		if plate == null or not doors[active_side].is_ancestor_of(plate):
			continue
		var pivot := doors[active_side]
		var offset := state.get_contact_local_position(i) - pivot.global_position
		var reaction := offset.cross(-state.get_contact_impulse(i))
		var handed := signf(pivot.global_basis.determinant())
		_hinge_speed[active_side] += handed * reaction.y / (LEAF_INERTIA * OPEN_ANGLE)


func _swing(side: int, delta: float) -> void:
	# Manual pull has more leverage than the key at the face of a ball.
	var pulling := _by_hand[side] and (_goal[side] > 0.0 or side != active_side)
	var rate := 26.0 if pulling else 10.3
	var torque := rate * rate * (_goal[side] - _open[side]) - rate * _hinge_speed[side]
	_hinge_speed[side] += torque * delta
	_open[side] += _hinge_speed[side] * delta
	if _open[side] >= 1.0 or _open[side] <= 0.0:
		_open[side] = clampf(_open[side], 0.0, 1.0)
		_hinge_speed[side] = 0.0
	doors[side].basis = _rests[side].basis * Basis(Vector3.UP, OPEN_ANGLE * _open[side])
	if is_closing(side) and _open[side] == 0.0:
		_by_hand[side] = false
		if active_side == side:
			active_side = 1 - side if _by_hand[1 - side] else -1


func advance(delta: float, powered: bool) -> void:
	for i: int in 2:
		# A wedged pin belongs to the jam detector until service releases it.
		if _door_pins[i] != null:
			pin_at_door(i)
		_timers[i] = maxf(0.0, _timers[i] - delta) if powered else 0.0
		# The opposite door is mechanically excluded by active_side,
		# independently of the electrical timing on either side.
		_move_bolt(i, _drive_lock(i), delta)
	_pins_at_buttons(delta)
	# Both panels share the same physical pocket. The return spring of
	# the first must seat it against the stop before the other can move.
	while active_side != -1 and delta > 0.0:
		var h := minf(1.0 / 240.0, delta)
		delta -= h
		var other := 1 - active_side
		if _open[other] > 0.0 or (_by_hand[other] and is_closing(other)):
			_swing(other, h)
		else:
			_swing(active_side, h)


func route(side: int, start: Vector3, rack: Vector3) -> PackedVector3Array:
	var points := PackedVector3Array([start])
	# GS OSM 1-6/7. The transport band carries a ball back against the
	# cushion, then the cushion guides it sideways toward this lane's door.
	# Balls already against the cushion can touch one another after
	# coasting. Avoid steering them into each other to align a few mm.
	var cushion := Vector3(start.x, -0.211, head_z - 1.48)
	points.append(start if start.distance_to(cushion) < 0.03 else cushion)
	points.append_array(door_bend(side))
	# A ball already pressed against the closed door must wait here
	# for admission, without reversing into the rest of the queue.
	if absf(start.x - axis_x) <= ENTRY_OFFSET_M and start.distance_to(points[ENTRY_POINT]) < BowlingBall.RADIUS_M:
		points[1] = start
		points[ENTRY_POINT] = start
	points.append(Vector3(axis_x, 0.0, head_z) + DRUM_OFFSET)
	points.append(Vector3(axis_x, -0.1895, head_z + 0.130))
	points.append(track.entry)
	points.append_array(track.lift)
	points.append(rack)
	return points


## Both open panels stop in the same plane across the channel.
func in_rear_pocket(ball: BowlingBall) -> bool:
	return ball != null and ball.global_position.z < doors[0].global_position.z


## Where a delivery leaves the band. A waiting ball has rolled on and leans on the leaf.
func door_entry(side: int) -> Vector3:
	return Vector3(axis_x + (-ENTRY_OFFSET_M if side == 0 else ENTRY_OFFSET_M), -0.200, head_z - 1.480)


## The same clearances apply when a mechanic guides a ball back to the pit.
func door_bend(side: int) -> PackedVector3Array:
	var points := PackedVector3Array([door_entry(side)])
	var direction := 1.0 if side == 0 else -1.0
	# X offsets from track centre. Rear depth measured from the headpin.
	for v: Vector3 in [Vector3(-0.140, -0.200, 1.480),
			Vector3(-0.075, -0.200, 1.447), Vector3(-0.030, -0.200, 1.375),
			Vector3(0, -0.200, 1.335), Vector3(0, -0.200, 1.200)]:
		points.append(Vector3(axis_x + direction * v.x, v.y, head_z - v.z))
	return points


## The channel extends behind the working run. A sphere in the rear
## pocket, above the cover or outside the rods is not on the belt.
func on_rails(point: Vector3) -> bool:
	return absf(point.x - axis_x) <= 0.06 and absf(point.y + 0.20) <= 0.035 \
		and point.z >= head_z - 1.555 and point.z <= head_z + 1.10
