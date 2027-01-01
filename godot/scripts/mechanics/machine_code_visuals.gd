class_name MachineCodeVisuals
extends Node
## Obstructions, switch faults and disconnected leads from the component conditions (the core
## decides every one; this node only shows them and gives the hands something to grab). Owned by
## PinsetterView (sync_from_core / reset / component_state_changed).
##
## ElevatorContact owns jammed elevator pins. ElevatorDrive owns flipped shovels.
## BA (p.6-12, BA items 1-2):
## - ball_in_accelerator uses real BowlingBall bodies managed by AcceleratorJam.
## - pin_in_accelerator sits near the rear of the channel (gameplay_assumption),
##   grabbing it is clear_obstruction on ball_accelerator.assembly.
## - as_cable_disconnected: ball_accelerator.as_cable connection_status "disconnected". The cable's
##   plug at the accelerator's terminal box end (Track 2: "AS cable from the accelerator terminal box
##   to the right-hand face of the Nexgen box") is shown pulled out of its socket and hanging, with a
##   work handle: grabbing it is "connect" on the cable, decided by the core. Which end comes loose
##   is gameplay_assumption (the manual says only "disconnected").
## - as_cable_broken: electrical "open_circuit". A visible break near the plug (the two cut ends,
##   gameplay_assumption); the repair is the core's "replace" on the cable (inspect it first).

const ACCELERATOR: StringName = &"ball_accelerator.assembly"
const AS_CABLE: StringName = &"ball_accelerator.as_cable"
## Leave the jammed pin on the mechanic's side of the inward-opening panel.
const ACCELERATOR_FROM_REAR_M: float = 0.09
const DriveService := preload("res://scripts/mechanics/drive_service_view.gd")
var _table_service: DriveService
var _sweep_service: DriveService
var _distributor_service: DriveService
const Connector := preload("res://scripts/mechanics/service_connector.gd")
var _connectors: Dictionary[StringName, Connector]

const SURFACE: StringName = NexgenCycle.SURFACE
const SWEEP: StringName = NexgenCycle.SWEEP
const BOARD := &"sweep.board"
const LOWER_GUARD: StringName = &"lower_guard"
const PARK_GUARD := MotionDriver.PARK_GUARD
const Linkage := preload("res://scripts/mechanics/mechanical_linkage.gd")
## A fallen pin left of centre and oblique to the blade presents its
## neck toward the service side. Both choices are simulation estimates.
const PIN_CONTACT_X_M := -0.21
const PIN_YAW_RAD := 0.28
var _targets: Array[StringName] = [ACCELERATOR, SURFACE, SWEEP]
var _view: PinsetterView = null
var _break: Node3D = null
var _contact_time := 0.0
## End of a released drop, or the time it was stopped by isolation.
## Negative while the normal pinsetter cycle owns the guard.
var _parked_time := -1.0
## The board rests down only because the machine is off (Config.sweep_down_when_off), not after a fault.
var _parked_off := false
var _saved_drop := false
var _grip: CollisionShape3D
var _board_point: Vector3
var _lift_angle := 0.0
var _lift_speed := 0.0


func setup(view: PinsetterView) -> void:
	_view = view
	_table_service = DriveService.new(view, &"table.motor")
	_sweep_service = DriveService.new(view, &"sweep.motor")
	_distributor_service = DriveService.new(view, &"distributor.motor")
	set_physics_process(false)
	var lane := LaneController.find(get_tree())
	lane.machine_phase_changed.connect(_on_phase)
	view.reset_started.connect(_reset_guard)
	Config.settings_changed.connect(_rest_when_off)
	view.motion_completed_local.connect(_on_motion_completed)
	if view.number == 1:
		EventBus.fault_raised.connect(_show_stopped_mechanisms)
		EventBus.verification_changed.connect(_repair_pose)
	else:
		lane.machine_fault_raised.connect(_machine_fault)
		lane.machine_verification_changed.connect(_verified)
	for spot: int in range(1, 11):
		_targets.append(NexgenCycle.station(spot))


## A drive can break a belt mid-stroke. Read the current conditions
## each frame, including replacements made during restart or save load.
func _process(_delta: float) -> void:
	_table_service.sync(_view.driver.table_condition)
	_sweep_service.sync(_view.driver.sweep_condition)
	_distributor_service.sync(_view.driver.distributor_condition)


func _machine_fault(number: int, code: String) -> void:
	if number == _view.number:
		_show_stopped_mechanisms(code)


func _verified(number: int, code: String, status: StringName) -> void:
	if number == _view.number:
		_repair_pose(code, status)


func reset() -> void:
	sync_from_core()


func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	for id: StringName in _targets:
		if id == ACCELERATOR and _view.number % 2 == 0:
			continue
		_show_obstruction(id, _view.physical(id, ComponentStore.FIELD_OBSTRUCTION))
	var machine := lane.machine(_view.number)
	if machine.diagnostics.is_case_open():
		_show_stopped_mechanisms(machine.diagnostics.case_code, true)
	elif _is_off(machine) and machine.sensors.position_closed(NexgenCycle.G) and not machine.cycle.snapshot().guard_down:
		# Saved while it rested down. The contact is in the input log, so only the board has to follow.
		_pose(SWEEP, LOWER_GUARD, 1.0)
		_parked_time = _view.driver.duration_of(_view.driver.clips_of_motion(SWEEP, LOWER_GUARD))
		_parked_off = true
	_rest_when_off.call_deferred()
	# Lane resets and saved input replay can replace either circuit.
	for source: int in [_view.number, _view.number + 1] if _view.number % 2 else [_view.number]:
		var service := lane.machine(source).service
		if not service.changed.is_connected(_show_connectors):
			service.changed.connect(_show_connectors)
	_show_connectors()


## The core decides whether the guard can drop. An interrupted clearing
## stroke and a pin under the blade retain their own physical positions.
func _show_stopped_mechanisms(code: String, restoring: bool = false) -> void:
	var lane := LaneController.find(get_tree())
	var state := lane.machine(_view.number).cycle.snapshot()
	var contacts: Dictionary = state.positions
	if NexgenCycle.is_interruption(code):
		_pose(NexgenCycle.TABLE, &"lower_to_detect", 0.41 if contacts.get(NexgenCycle.A) == "open" else 0.0)
		_pose(SWEEP, &"sweep_once", 0.47 if contacts.get(NexgenCycle.SM) == "open" else 0.0)
		_tongs(state.tongs_closed)
		_pose(SWEEP, LOWER_GUARD, float(state.guard_down))
		return
	var driver := _view.driver
	var clips := driver.clips_of_motion(SWEEP, LOWER_GUARD)
	if code == "75":
		if driver.is_active(SWEEP, LOWER_GUARD):
			return
		if _view.stuck_object(SWEEP) != null:
			driver.pose(clips, guard_contact_time())
			return
		if restoring and state.guard_resisted:
			# The ball inventory is restored after the linkage. Wait for
			# physics before finding the actual body and the contact pose.
			_saved_drop = true
			set_physics_process(true)
			return
		# A break in the "G" wiring hides a guard that did come down. It lies there like after
		# any other stop. Without the release it is still up, and nothing is left to show.
	if not state.guard_down or (not restoring and code == "EJ"):
		return
	if driver.is_active(SWEEP, &"sweep_once") or driver.is_active(SWEEP, &"raise_waiting") or guard_parked():
		return
	var down := driver.duration_of(clips)
	var board := _view._rig_node(BOARD)
	if board.basis.is_equal_approx(driver.hinge_at(board, clips, down)):
		return # Already guarding a live cycle. Its own lift will follow on RUN.
	_parked_time = down
	if restoring:
		driver.pose(clips, down)
		return
	var start := driver.motion_time(SWEEP, LOWER_GUARD)
	if start >= 0.0:
		driver.release(SWEEP, LOWER_GUARD)
		_view.guard_held = true
	# Gameplay assumption. Gravity completes the released drop while
	# the motors stay paused. No table or horizontal sweep stroke runs.
	driver.play(SWEEP, PARK_GUARD, clips, maxf(0.0, start), down, false, false)


## Switched off by hand: STOP, the rear switch or the main switch. An emergency stop or an open door
## means that somebody may be at the machine, so nothing drops then.
static func _is_off(machine: LaneSimulation) -> bool:
	return machine.state() == &"stopped_by_operator" or (machine.state() == &"powered_off" and machine.safety.main_power_off)


## Lets the sweep down on a machine that is off, if the player chose that. It is the drop of a fault stop:
## the latch lets go and the board falls, no motor turns. A machine that was stopped in the middle of a
## cycle or that has a fault keeps its pose. Nothing lifts the board again until the machine runs.
func _rest_when_off() -> void:
	var lane := LaneController.find(get_tree()) if is_inside_tree() else null
	if not Config.sweep_down_when_off or lane == null or lane.sim == null or guard_parked():
		return
	var machine := lane.machine(_view.number)
	if not _is_off(machine) or machine.diagnostics.is_case_open() or not machine.diagnostics.derived_code.is_empty():
		return
	var floor_view := get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	if floor_view == null or floor_view.cycles.size() < _view.number:
		return
	if floor_view.cycles[_view.number - 1].running or floor_view.cycles[_view.number - 1].guard_down:
		return
	if not machine.service.conducts(&"sweep.release_solenoid") or _view.stuck_object(SWEEP) != null:
		return
	for part: StringName in [SWEEP, &"sweep.release", &"sweep.release_solenoid"]:
		if machine.store.get_field(part, ComponentStore.FIELD_FAULT_STATUS) != "none":
			return
	var clips := _view.driver.clips_of_motion(SWEEP, LOWER_GUARD)
	var down := _view.driver.duration_of(clips)
	if _view.driver.play(SWEEP, PARK_GUARD, clips, 0.0, down, false, false):
		_parked_time = down
		_parked_off = true


## The board presses the guard switch at the bottom and leaves it on the way up.
func _report_guard(closed: bool) -> void:
	LaneController.find(get_tree()).machine_input(_view.number, &"switch_changed", {
		"component_id": NexgenCycle.G, "closed": closed, "rod_contact": true})


func guard_parked() -> bool:
	return _parked_time >= 0.0


func _repair_pose(code: String, status: StringName) -> void:
	if status != &"pending":
		return
	if NexgenCycle.is_interruption(code):
		_pose(NexgenCycle.TABLE, &"lower_to_detect", 0.0)
		_pose(SWEEP, &"sweep_once", 0.0)
		_tongs(false)
		_pose(SWEEP, LOWER_GUARD, 0.0)
	elif code == "75" and not guard_parked():
		# Older recordings can lack the released drop. Keep the
		# existing pose for their return on RUN.
		if not _view.driver.is_active(SWEEP, LOWER_GUARD):
			var board := _view._rig_node(BOARD)
			_parked_time = 0.0 if board.transform.is_equal_approx(_view.driver.rest_transform(board)) else guard_contact_time()


func _reset_guard() -> void:
	_release_grip()
	_lift_angle = 0.0
	_lift_speed = 0.0
	_saved_drop = false
	set_physics_process(false)
	_parked_time = -1.0
	_parked_off = false


func _on_phase(number: int, _before: StringName, after: StringName) -> void:
	if number != _view.number:
		return
	if not guard_parked():
		_rest_when_off()
		return
	if _parked_off and after != &"running":
		return # Still off, for example the main switch after STOP. The drop goes on.
	var driver := _view.driver
	if driver.is_active(SWEEP, LOWER_GUARD):
		return # A released 75 finishes its drop before a parked return.
	if driver.is_active(SWEEP, PARK_GUARD):
		_parked_time = driver.motion_time(SWEEP, PARK_GUARD)
		driver.release(SWEEP, PARK_GUARD)
	var machine := LaneController.find(get_tree()).machine(number)
	if after != &"running" or machine.state() != &"running" or machine.diagnostics.is_case_open() or _view.stuck_object(SWEEP) != null:
		return
	if _parked_off:
		_parked_off = false
		_report_guard(false)
	if _view.guard_held:
		# A ball arrived during the stop or a drop was interrupted.
		# Finish that same drop and release the cycle waiting on it.
		driver.play(SWEEP, LOWER_GUARD, PackedStringArray(), _parked_time)
	else:
		driver.play(SWEEP, &"recover_parked_guard", driver.clips_of_motion(SWEEP, LOWER_GUARD), _parked_time, 0.0)
	_parked_time = -1.0


func _on_motion_completed(component: StringName, action: StringName) -> void:
	if component == SWEEP and action == PARK_GUARD and _parked_off:
		_report_guard(true)
	if component == SWEEP and action == LOWER_GUARD and guard_parked():
		# Only a staged or reloaded exercise has no live cycle to lift it.
		_view.driver.play(SWEEP, &"recover_parked_guard", _view.driver.clips_of_motion(SWEEP, LOWER_GUARD), _parked_time, 0.0)
		_parked_time = -1.0
	if component == SWEEP and action == &"recover_parked_guard":
		# On load the interrupted cycle is gone. Sample the actual
		# return here, with no additional fault opportunity or score.
		LaneController.find(get_tree()).machine_input(_view.number, &"motion_completed", {
			"component_id": SWEEP, "action": &"raise_waiting", "manual": true})


func guard_contact_time() -> float:
	return _contact_time


## A 75 can be grabbed at the physical blade or the pin. Exploded copies,
## a different lane and a travelling sweep are not service handles.
static func sweep_target(tree: SceneTree, hit: Dictionary) -> MachineCodeVisuals:
	var id: StringName = hit.get("component_id", &"")
	if ComponentRegistry.base_id(id) not in [BOARD, SWEEP] or not is_instance_valid(hit.get("collider")):
		return null
	var lane := LaneController.find(tree)
	var number := maxi(1, ComponentRegistry.instance_lane(id))
	var rig := lane.machine_view(number) if lane != null else null
	if rig == null or not lane.is_case_open(number) or lane.case_code(number) != "75":
		return null
	var pin := rig.stuck_object(SWEEP)
	var body := hit.collider as Node
	if pin == null or (body != rig.sweep_contact and not pin.is_ancestor_of(body)):
		return null
	return rig.code_visuals


func sweep_held() -> bool:
	return is_instance_valid(_grip)


## What the board rests on, for the prompts: "pin" or "ball".
func held_up_by() -> String:
	var stuck := _view.stuck_object(SWEEP)
	return "pin" if stuck == null else str(stuck.get_meta(StuckObject.META_KIND, "pin"))


## In the simulator either lane stop control releases the Expert interlock.
## Every level needs a paused drive and a pin within reach.
func _sweep_refusal() -> InteractionResult:
	var lane := LaneController.find(get_tree())
	var strict := lane.enforces_safety()
	var safety := lane.machine(_view.number).safety
	var reason: String
	var reason_id := &"safety_prerequisite"
	if strict and not safety.stopped_for_service():
		reason = "Set lane %02d to STOP before touching the sweep." % _view.number
	elif not _view.driver.paused:
		reason = "Wait for the sweep to stop."
	elif not InteractionSystem.find(get_tree()).reach_refusal(_view.part_id(SWEEP)).is_empty():
		reason = "Move closer to the %s under the sweep." % held_up_by()
		reason_id = InteractionSystem.OUT_OF_REACH
	else:
		return null
	var result := InteractionResult.new()
	result.component_id = _view.part_id(SWEEP)
	result.interaction = &"clear_obstruction"
	result.reason_id = reason_id
	result.reason = reason
	return result


func sweep_prompt(hit: Dictionary) -> String:
	var refusal := _sweep_refusal()
	if refusal != null:
		return refusal.reason
	var pull := sweep_held() or ComponentRegistry.base_id(hit.component_id) == SWEEP
	return "[%s] %s" % [MechanicUiText.key_name(&"interact"), "Pull out the %s" % held_up_by() if pull else "Lift the sweep"]


func grab_sweep(hit: Dictionary, action: InteractionSystem, hand: HandGrab) -> void:
	var id := _view.part_id(SWEEP)
	action.select(id)
	var refusal := _sweep_refusal()
	if refusal != null:
		action._finish(refusal, refusal.interaction)
		return
	var handle := _view.stuck_object(SWEEP).get_node("GrabHandle") as StaticBody3D
	if sweep_held() or ComponentRegistry.base_id(hit.component_id) == SWEEP:
		hand.grab({"component_id": id, "collider": handle})
		return
	if not action.perform_by_player(&"inspect").allowed:
		return
	# Gameplay assumption. Keep the original grip under the crosshair as
	# the blade moves. This extra pick shape belongs to the same pin and
	# has no world collision. The actual pin stays on the boards.
	# The right glove lifts beside the obstruction so the player can see
	# the whole pin under the blade. The aim stays on the original point.
	var grip: Vector3 = hit.position
	var pin: Vector3 = _view.stuck_object(SWEEP).global_position
	var right := PlayerController.find(get_tree()).eye.global_basis.x
	if absf(grip.x - pin.x) < 0.21:
		grip.x = pin.x + signf(right.x) * 0.21
	_board_point = _view._rig_node(BOARD).to_local(grip)
	_grip = CollisionShape3D.new()
	var grip_area := SphereShape3D.new()
	grip_area.radius = 0.06
	_grip.shape = grip_area
	handle.add_child(_grip)
	_grip.global_position = hit.position
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	if _saved_drop:
		_saved_drop = false
		set_physics_process(false)
		# Rejoin the same collision-limited descent as a live blockage.
		_contact_time = maxf(0.0, _view.guard_probe.recheck())
		_release_guard(_contact_time)
		return
	var player := PlayerController.find(get_tree())
	if sweep_held() and (player == null or player.role != PlayerController.ROLE_MECHANIC or HandGrab.find(get_tree()).is_holding()):
		_release_grip()
	if sweep_held():
		var point := player.eye.to_local(_grip.global_position)
		if point.z >= 0.0 or point.length() > InteractionSystem.HAND_REACH_M or _sweep_refusal() != null:
			_release_grip()
	_step_lift(delta)
	if not sweep_held():
		set_physics_process(_lift_angle > 0.0)
		return
	var grip := _view._rig_node(BOARD).to_global(_board_point)
	player.hands.set_holding(true, player.eye.to_local(grip))


## The hand applies torque through the board. When it lets go, the
## same damped hinge falls back onto the pin at the measured stop.
func _step_lift(delta: float) -> void:
	var clips := _view.driver.clips_of_motion(SWEEP, LOWER_GUARD)
	var contact := _contact_time * Linkage.GUARD_ANGLE / _view.driver.duration_of(clips)
	var lever := Vector2(_board_point.y, _board_point.z).length()
	var limit := HandGrab.GRIP_FORCE_N * lever / Linkage.GUARD_INERTIA
	while delta > 0.0:
		var h := minf(delta, 1.0 / 480.0)
		var down := Linkage.guard_acceleration(contact - _lift_angle, -_lift_speed)
		var lift := 0.0
		if sweep_held():
			# Hold the board a short distance above the obstructing pin.
			var request := 625.0 * (contact * 0.35 - _lift_angle) - 50.0 * _lift_speed
			lift = clampf(request + down, 0.0, limit)
		_lift_speed += (lift - down) * h
		_lift_angle += _lift_speed * h
		if _lift_angle <= 0.0 or _lift_angle >= contact:
			_lift_angle = clampf(_lift_angle, 0.0, contact)
			_lift_speed = 0.0
		delta -= h
	_view.driver.pose(clips, _held_time())


func _release_grip() -> void:
	if not sweep_held():
		return
	_grip.queue_free()
	_grip = null
	var player := PlayerController.find(get_tree())
	if player != null and not HandGrab.find(get_tree()).is_holding():
		player.hands.set_holding(false)


func _held_time() -> float:
	var span := _view.driver.duration_of(_view.driver.clips_of_motion(SWEEP, LOWER_GUARD))
	return maxf(0.0, _contact_time - span * _lift_angle / Linkage.GUARD_ANGLE)


func _release_guard(at: float) -> void:
	if not _view.guard_held:
		_parked_time = _view.driver.duration_of(_view.driver.clips_of_motion(SWEEP, LOWER_GUARD))
	_view.driver.release_guard_from(at)


func _pose(target: StringName, action: StringName, fraction: float) -> void:
	var clips := _view.driver.clips_of_motion(target, action)
	_view.driver.pose(clips, fraction * _view.driver.duration_of(clips))


func _tongs(closed: bool) -> void:
	var clips := PackedStringArray()
	for spot: int in range(1, 11):
		clips.append("table_spotting_tong_%02d__close" % spot)
	_view.driver.pose(clips, _view.driver.duration_of(clips) if closed else 0.0)


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if field == ComponentStore.FIELD_OBSTRUCTION and id in _targets:
		_show_obstruction(id, value)
	elif id == AS_CABLE and (field == ComponentStore.FIELD_CONNECTION or field == ComponentStore.FIELD_ELECTRICAL):
		_show_connectors()


## The AS cable's plug shown out of its socket (null while connected).
func unplugged_plug() -> Node3D:
	var mounted: Connector = _connectors.get(AS_CABLE)
	return mounted.plug if mounted != null and mounted.detached else null


func connector(id: StringName) -> Connector:
	return _connectors.get(id)


func cable_break() -> Node3D:
	return _break if _break != null and is_instance_valid(_break) else null


func _show_obstruction(id: StringName, value: Variant) -> void:
	var kind: String = "none" if value == null else str(value)
	if id == SURFACE and _view.deck != null and is_instance_valid(_view.deck.out_of_range):
		if kind == "none":
			_view.deck.clear_out_of_range()
		return
	if kind == "none" or kind.is_empty() or (id == ACCELERATOR and kind == "ball"):
		var hanging := id == SWEEP and _view.stuck_object(id) != null
		var start := _held_time() if hanging else _contact_time
		if id == SWEEP:
			_release_grip()
			_lift_angle = 0.0
			_lift_speed = 0.0
			set_physics_process(false)
			_view.driver.set_travel_limit(SWEEP, LOWER_GUARD)
		if _view.stuck_object(id) != null:
			_view.remove_stuck_object(id)
		if hanging and LaneController.find(get_tree()).case_code(_view.number) == "75":
			_release_guard(start)
		return
	if _view.stuck_object(id) != null and str(_view.stuck_object(id).get_meta(StuckObject.META_KIND, "")) == kind:
		return
	var node: Node3D = _view._rig_node(id)
	if node == null:
		return
	var at: Vector3 = Vector3.ZERO
	var basis := Basis.IDENTITY
	match id:
		ACCELERATOR:
			var channel: AABB = _view.bounds_of(ACCELERATOR)
			var radius: float = 0.03
			at = Vector3(channel.get_center().x, channel.position.y + 0.12 + radius, channel.position.z + ACCELERATOR_FROM_REAR_M)
			if kind == "pin":
				# The ball seats against the sole, with the belly on the rods.
				var head_z := ComponentRegistry.node_of(&"lane.pin_deck").global_position.z
				at = Vector3(channel.get_center().x, 0.0, head_z) + PairReturn.DRUM_OFFSET
				var drop := 0.06
				var pitch := asin(0.12)
				var reach := (Pin.HEIGHT_M * 0.5 + BowlingBall.RADIUS_M - drop * sin(pitch)) / cos(pitch)
				at += Vector3(0, -drop, reach)
				basis = Basis(Vector3.RIGHT, pitch)
			basis *= Basis(Vector3.UP, PI / 2.0)
		SURFACE:
			# A staged off-spot pin. A live delivery uses the real standing body instead.
			at = _view._rig_node(&"lane.pin_deck").global_position + Vector3(-0.19, StuckObject.PIN_WIDEST_FROM_BASE_M, 0.08)
			basis = Basis(Vector3.FORWARD, PI / 2.0)
		SWEEP:
			var pin := _view.show_stuck_object(id, kind, &"clear_obstruction", Transform3D.IDENTITY, null, StuckObject.LAYOUT_CENTERED)
			_fit_guard_pin(pin)
			return
		_:
			var jam := _view.deck.transfers.jam_pose(int(String(id).get_slice(".", 2)), kind)
			at = jam.origin
			basis = jam.basis
	var placement: Transform3D = node.global_transform.affine_inverse() * Transform3D(basis, at)
	_view.show_stuck_object(id, kind, &"clear_obstruction", placement, null, StuckObject.LAYOUT_CENTERED)


## GS-TS 6-11, 75. The imported board includes lower gutter adapters
## beyond the lane edges and legs up to the pivots. Only plank triangles
## spanning the lane centre determine contact with a pin on the boards.
static func _plank_section(board: MeshInstance3D) -> PackedVector3Array:
	var vertices := board.mesh.get_faces()
	var section := PackedVector3Array()
	for i: int in range(0, vertices.size(), 3):
		for j: int in 3:
			var a := vertices[i + j]
			var b := vertices[i + (j + 1) % 3]
			if a.x < 0.0 and b.x >= 0.0:
				section.append(a.lerp(b, -a.x / (b.x - a.x)))
	return section


## The highest point of the actual horizontal pin is on its belly, well
## away from the midpoint of the grip used by the interaction ray.
static func _pin_crown(pin: Node3D) -> Vector3:
	var top := Vector3(0.0, -INF, 0.0)
	for mesh: MeshInstance3D in pin.find_children("*", "MeshInstance3D", true, false):
		var local := pin.global_transform.affine_inverse() * mesh.global_transform
		for vertex: Vector3 in mesh.mesh.get_faces():
			var point := local * vertex
			if point.y > top.y:
				top = point
	return top


func _fit_guard_pin(pin: Node3D) -> void:
	var ball := str(pin.get_meta(StuckObject.META_KIND, "")) == "ball"
	if not ball:
		Pin.keep_stripes_visible(pin)
	var board := _view._rig_node(BOARD) as MeshInstance3D
	var section := _plank_section(board)
	var clips := _view.driver.clips_of_motion(SWEEP, LOWER_GUARD)
	var top := _pin_crown(pin)
	var lane := _view._rig_node(&"lane.pin_deck").global_position
	var height := lane.y + top.y - StuckObject.local_bounds(pin).position.y
	var pose := _view.driver.rest_transform(board)
	var parent := board.get_parent_node_3d().global_transform
	# The lower edge descends monotonically over this stroke. Find first
	# contact from the imported hinge curve without advancing game time.
	var lo := 0.0
	var hi := _view.driver.duration_of(clips)
	var edge := Vector3.ZERO
	for step: int in 18:
		_contact_time = (lo + hi) * 0.5
		pose.basis = _view.driver.hinge_at(board, clips, _contact_time)
		edge = Vector3.INF
		var world := parent * pose
		for vertex: Vector3 in section:
			var point := world * vertex
			if point.y < edge.y:
				edge = point
		if edge.y > height:
			lo = _contact_time
		else:
			hi = _contact_time
	var yaw := Basis(Vector3.UP, PIN_YAW_RAD)
	var contact := Vector3(lane.x + PIN_CONTACT_X_M, height, edge.z)
	pin.global_transform = Transform3D(yaw, contact - yaw * top)
	_view.driver.set_travel_limit(SWEEP, LOWER_GUARD, _contact_time)
	if ball:
		return # It brings its own shadow (BallFinish).
	# The deck spotlight faces the rack, away from the sweep. Approximate
	# ambient occlusion only in a thin slice of the boards under the belly.
	var shade := GradientTexture2D.new()
	shade.fill = GradientTexture2D.FILL_RADIAL
	shade.fill_from = Vector2(0.5, 0.5)
	shade.fill_to = Vector2(1.0, 0.5)
	shade.gradient = Gradient.new()
	shade.gradient.colors = PackedColorArray([Color("1b1008b0"), Color("1b100800")])
	var shadow := Decal.new()
	shadow.name = "PinContact"
	shadow.texture_albedo = shade
	shadow.size = Vector3(0.245, 0.012, 0.158)
	pin.add_child(shadow)
	shadow.global_position = Vector3(contact.x, lane.y, contact.z)


func _show_connectors() -> void:
	var lane := LaneController.find(get_tree())
	var local := lane.machine(_view.number).service
	for id: StringName in LaneSimulation.ServiceCircuit.ids():
		if id in [AS_CABLE, Connector.P1, Connector.P23] and _view.number % 2 == 0:
			continue
		if not _connectors.has(id):
			var mounted := Connector.new()
			mounted.mount(_view.part_id(id))
			_connectors[id] = mounted
		var circuit := lane.machine(_view.number + 1).service if id == Connector.P23 else local
		# A legacy BA can belong to either lane. Read physical fields
		# through LaneController so the pair has just one coupler.
		var pulled: bool = id == AS_CABLE and _view.physical(id, ComponentStore.FIELD_CONNECTION) == "disconnected"
		var broken: bool = id == AS_CABLE and _view.physical(id, ComponentStore.FIELD_ELECTRICAL) == "open_circuit"
		_connectors[id].show_state(circuit, pulled, broken)
		if id == AS_CABLE:
			_break = _connectors[id].lead if _connectors[id].damaged else null
