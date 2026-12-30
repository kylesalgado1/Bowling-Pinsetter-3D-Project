class_name PinsetterView
extends Node3D
## The GS pinsetter in the scene (SPEC section 6): binds the imported GLB to the component
## registry and the core's component state, and drives its documented motions.
##
## - Instances assets/models/pinsetter.glb (it also holds the Nexgen controller; Track 2 asset
##   manifest) and registers every node by component_id (ComponentRegistry).
## - Fits moving steel to the measured linkages through elastic bearings. The visible
##   steel and its contact surfaces move together under Jolt forces and torques.
## - Shows the physical state the core holds as root conditions: a stuck object in the table
##   (table.swing_shaft obstruction) holds the swing shaft off horizontal with the J1 jam clips
##   (GS-TS p.6-12 J1 item 1); the TS1 jam mechanism out of adjustment sits the actuator arm high
##   (item 2). The poses follow component_state_changed; the readings follow the poses (TS1 from
##   the arm's lift, Ts1JamSensor), and the core derives the code from the readings.
## - J2 (p.6-12: "JAM SWITCH TS2 (TOWER) - This switch is made when the table is prevented from
##   raising to its home position"). The poses follow the core's root conditions; TS2's reading is
##   the core's (SensorModel's mechanism rules), and the scene never reports TS2 (no switch_changed:
##   a reported "closed" would latch in the core and could raise J2 again on the restart):
##   - wedged_object (item 1, table.assembly obstruction): the object stands on the table under a
##     distributor pin station and the table is held short of home by its height (the table's
##     place: the set stroke's lift held where the object meets the distributor); the TS-2 lever
##     is swung onto its switch (Track 2's tower.ts2_lever__swing_on_jam, OSM p.2-14: the chain's
##     extra pull on a jam turns the sprocket shaft against the spring). The table never jumps: a
##     fault that lands with the table at home (an evaluation event such as ball_detected) is shown
##     on the table's next rise: it goes down on the set stroke's descent to J2_DIP_MARGIN_M below
##     where the object would meet the distributor, the object is there once the table is low
##     enough, and the stroke's rise from that depth stops at the object; only then is the lever on
##     the switch (gameplay_assumption: the core reads TS2 made at once, the scene shows the jam
##     form). This static exercise has no powered return to reverse. A live lift bind
##     uses the drive and TS2 lever to back off until C or 1.5 s (OSM p. 2-14).
##     Loading the staged obstruction sets its pose immediately. Grabbing the object is
##     clear_obstruction on table.assembly (HandGrab, the core decides). Once it is gone the spring
##     swings the lever back; the table stays where it stopped until the machine runs again, then
##     it rises home (a pausable motion) before the cycle may move it (table_blocked).
##   - table_height (item 2: the table "pulled up against the distributor"): the table is at home
##     (against the distributor, not short of it) and the lever is swung.
##   - ts2_spring (item 3: spring tension): the lever is swung (the spring no longer holds it).
##   - wiring (item 4: a short): nothing moves, like J1's ts1_short.
##   The lever's pose for items 2 and 3, the object's place and the hold are gameplay_assumption.
## - Pauses pausable motions while the machine is stopped (p.6-3: the CPU stops the pinsetter).

signal motion_completed_local(component_id: StringName, action: StringName)
## Emitted first in reset_from_core, before any motion is cleared: the cycle drops itself here, so
## no coroutine of the old cycle can resume on the reset's pose_applied (PinsetterCycle.setup).
signal reset_started()
## The table is free to move again: no wedged object holds it and its rise home is done (J2). The
## cycle waits for this before a table stroke (PinsetterCycle).
signal table_released()
## The core cleared a stuck object while the game runs (a repair, not a reset or a load): what it
## was, its layout and where its centre was (world). HandGrab puts it in the hand when the player's
## own clear_obstruction did it.
signal stuck_object_cleared(component_id: StringName, kind: String, layout: StringName, where: Transform3D)

## A removable part came free of its mount (ElevatorRearGuard): HandGrab takes it into both hands
## when the player's own grab removed it.
signal part_detached(component_id: StringName, part: Node3D)

const Surfaces = preload("res://scripts/game/surface_library.gd")
const ASSET: String = "pinsetter"
const GLB_PATH: String = "res://assets/models/pinsetter.glb"
const SIDECAR_PATH: String = "res://assets/models/pinsetter.components.json"
const SWING_SHAFT: StringName = &"table.swing_shaft"
const TS1_MECHANISM: StringName = &"table.ts1_mechanism"
## J1 jam clips: the shaft stands at 3 degrees from frame 11 to 26 of 36 (30 fps) (assets/README.md
## "J1 (TS1 Jam)"; angle and timing gameplay_assumption). The arm's lift varies inside that hold and
## reaches the TS1 make point only near its start, so the jam is held at the clip time of the
## arm's highest lift, found when the view is built (jam_hold_time). This is the fallback.
const JAM_HOLD_FALLBACK: float = 11.0 / 30.0
## Search window for the highest lift: the clip's hold (frames 11 to 26).
const JAM_HOLD_WINDOW: Vector2 = Vector2(10.0 / 30.0, 26.0 / 30.0)
## The motions the scene reports to the core as motion_completed (machine events, SPEC section 8):
## the cycle motions only. The jam pose is the visible result of a stuck object, not a commanded
## motion, so it is never reported.
## Gameplay placement in the rear shaft's frame. A tool or bracket lies
## on the tray. The pin's base bears on the shaft between holders 7 and 8,
## with its head hanging through the 7 opening beside the standing pin.
const J1_STUCK_OFFSET: Vector3 = Vector3(-0.2, 0.0, 0.0)
const J1_PIN_BASE := Vector3(-0.254, -0.030, 0.010)
const J1_PIN_AXIS := Vector3(-0.704, -0.670, 0.238)
const J1_STUCK_INTERACTION: StringName = &"clear_obstruction"
## J2 (see the header). The table's held and rising motions (MotionDriver.MOTION_GROUPS); they are
## not in REPORTED_MOTIONS, so they never give the core an extra machine event.
const TABLE: StringName = &"table.assembly"
const TABLE_HELD: StringName = &"held_short"
const TABLE_RISE: StringName = &"rise_home"
## The cycle's table strokes: a wedged object that appears while one is under way (a sandbox
## incident mid-stroke) does not hold the table; the paused stroke brings it home after the repair.
const TABLE_STROKES: Array[StringName] = [&"lower_to_set", &"respot", &"lower_to_detect"]
const TS2_LEVER: StringName = &"tower.ts2_lever"
const TS2_JAM: StringName = &"swing_on_jam"
const TS2_SPRING: StringName = &"tower.ts2_spring"
## Components whose mechanical_condition out_of_adjustment swings the lever (items 2 and 3).
const TS2_MECHANICAL: Array[StringName] = [&"table.height_adjustment", &"table.angle_adjustment.01", &"table.angle_adjustment.02", &"tower.ts2_spring"]
## Where J2's object is wedged: on pin holder 7 (on the pin lying in it, when it holds one) under
## distributor pin station 7, the station nearest the service aisle at the rear
## (gameplay_assumption: the place; it is within a crouching mechanic's reach from the ramp beside
## the table, test_j2_scene). A loaded pin stands above its holder's top and all but touches the
## station at home, so an object there rests on the pin.
const J2_HOLDER_POSITION: int = 7
const J2_HOLDER: StringName = &"table.pinholder.07"
const J2_STATION: StringName = &"distributor.pin_station.07"
const J2_STUCK_INTERACTION: StringName = &"clear_obstruction"
## Least distance the table is held short of home (an object no taller than the gap would not
## wedge; the core says it is wedged).
const J2_MIN_SHORT_M: float = 0.01
## How far below the object's contact the table's next rise starts when J2 lands with the table at
## home (see the header; gameplay_assumption).
const J2_DIP_MARGIN_M: float = 0.06
## The jam forming on the table's next rise (see the header).
const JAM_NONE: int = 0
const JAM_DIPPING: int = 1
const JAM_RISING: int = 2
const JAM_HELD: int = 3
## Fallbacks for tower.ts2_spring's pivot record (rest_length_m, hook_arm_m).
const TS2_SPRING_LENGTH_M: float = 0.105
const TS2_HOOK_ARM_M: float = 0.32
const REPORTED_MOTIONS: PackedStringArray = [
	"table.assembly__lower_to_set", "table.assembly__respot", "table.assembly__lower_to_detect",
	"sweep.assembly__lower_guard", "sweep.assembly__sweep_once", "sweep.assembly__raise_waiting",
]

var number: int = 1
var manual_cycle: bool = false
## A lower_guard attempt that stopped on a pin has sampled G, but its
## physical stroke is unfinished. The cycle must still wait for the guard.
var guard_held: bool = false
var driver: MotionDriver = null
var ts1: Ts1JamSensor = null
var glb_root: Node3D = null
var jammed: bool = false
## Clip time at which a stuck object holds the swing shaft (the arm's highest lift).
var jam_hold_time: float = JAM_HOLD_FALLBACK
var ts1_misadjusted: bool = false
## J2: a wedged object holds the table short of home (table_short_m below it).
var table_held: bool = false
var table_short_m: float = 0.0
## J2: the TS-2 lever is swung onto its switch.
var ts2_swung: bool = false
## Set by BowlingLane: what lies in pin holder 7 decides where J2's object rests.
var deck: PinDeck = null
## EJ, EL and BA (2026-12-11): the elevator and its EC pulses, the shark and its pin count pulses,
## the removable rear elevator guard, and the objects and cable faults those codes leave.
var elevator: ElevatorDrive = null
var shark: SharkDrive = null
var rear_guard: ElevatorRearGuard = null
## The Nexgen box's removable front cover (NexgenCover; scene only, no core state).
var nexgen_cover: NexgenCover = null
var code_visuals: MachineCodeVisuals = null
## Gap at home between what the wedged object rests on (pin holder 7 or the pin in it) and
## distributor pin station 7, and where the object stands (in the table carriage's frame).
var j2_gap_m: float = 0.0
var j2_placement: Transform3D = Transform3D.IDENTITY
## Clip time at which the TS-2 lever is swung fully (the end of the swing's hold).
var ts2_hold_time: float = 26.0 / 30.0

## (clip time, depth below home) on the set stroke's rise, depth decreasing.
var _rise: Array[Vector2] = []
## (clip time, depth below home) on the set stroke's descent, depth increasing.
var _descent: Array[Vector2] = []
## Where the J2 hold is in its forming (JAM_*), and the rise's start time after the dip.
var jam_phase: int = JAM_NONE
var _dip_rise_time: float = 0.0
## Clip time of the current hold.
var _held_time: float = 0.0
var _lever: Node3D = null
var _lever_rest: Transform3D = Transform3D.IDENTITY
var _spring: Node3D = null
var _spring_rest: Transform3D = Transform3D.IDENTITY
## Collision bodies under the spring -> their rest transform (kept unscaled when it stretches).
var _spring_bodies: Dictionary = {}
var _spring_axis: Vector3 = Vector3(0.0, 0.0, 1.0)
var _spring_length_m: float = TS2_SPRING_LENGTH_M
var _hook_arm_m: float = TS2_HOOK_ARM_M

var _arm: Node3D = null
var _arm_rest: Transform3D = Transform3D.IDENTITY
## component id -> the stuck object shown there (StuckObject.build).
var _stuck: Dictionary = {}
## Sweep collision bodies -> their last global z (see _update_sweep_contact).
var _sweep_bodies: Dictionary = {}
## The powered sweep uses a continuous solid surface to push fallen pins.
## A stationary sweep exposes the actual opening between its legs.
const Link := preload("res://scripts/mechanics/shaft_link.gd")
var _links: Array[Link] = []
var _board_rest_material: PhysicsMaterial
var _board_push_material := PhysicsMaterial.new()
var sweep_contact: RigidBody3D
var guard_probe := preload("res://scripts/sensors/guard_contact.gd").new()
var stroke_probe := preload("res://scripts/sensors/stroke_probe.gd").new()
## machine state id -> kind ("operating", "stopped", ...), from data/machine_states.json.
var _state_kind: Dictionary = {}


func _ready() -> void:
	var packed: PackedScene = load(GLB_PATH) as PackedScene
	glb_root = packed.instantiate() as Node3D
	Surfaces.dress(glb_root)
	add_child(glb_root)
	var sidecar: Dictionary = _read_json(SIDECAR_PATH)
	var player: AnimationPlayer = glb_root.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	driver = MotionDriver.new()
	driver.name = "MotionDriver"
	add_child(driver)
	driver.setup(glb_root, player, sidecar)
	ComponentRegistry.register_scene(glb_root, ASSET)
	_bind_mechanics()


## Each lane has its own rig, clock, switch reports and registered interaction
## targets. Clip samples are identical across all instances of this GLB.
func _bind_mechanics(reference: PinsetterView = null) -> void:
	var lane := LaneController.find(get_tree())
	_bind_mirrors()
	# After registration and mirrors: every animated node is known; the swap copies the metadata.
	_swap_moving_bodies()
	_move_table_to_layer()
	_collect_sweep_bodies()
	guard_probe.setup(self, lane)
	driver.guard_travel = guard_probe.limit
	driver.drive_load = _payload_mass
	driver.model_duty = lane.sim != null and lane.sim.mode in [Config.MODE_SANDBOX, Config.MODE_CENTER_OPERATIONS]
	driver.drive_wear = func() -> float: return lane.machine(number).probabilities.drive_wear
	# Mesh-only components (the wiring) get pick-only colliders (ComponentRegistry).
	ComponentRegistry.add_pick_colliders(glb_root)
	_arm = _rig_node(Ts1JamSensor.ARM_ID)
	_arm_rest = driver.rest_transform(_arm) if _arm != null else Transform3D.IDENTITY
	ts1 = Ts1JamSensor.new()
	ts1.setup(_arm, _arm_rest.origin.y, ComponentRegistry.pivot_of(Ts1JamSensor.ARM_ID))
	# Before pose_applied is connected: scanning the clip must not report the switch.
	if number != 1:
		ts1.report = _report_ts1
	jam_hold_time = _find_jam_hold_time() if reference == null else reference.jam_hold_time
	_setup_j2(reference)
	stroke_probe.setup(self)
	driver.stroke_position = stroke_probe.position
	driver.stroke_sample = _on_shaft_sample
	driver.reverse_requested = _reverse_requested
	driver.drive_stalled.connect(_on_drive_stalled)
	elevator = ElevatorDrive.new()
	elevator.name = "ElevatorDrive"
	add_child(elevator)
	if number == 1:
		elevator.setup(self)
	else:
		elevator.follow_machine(lane, number, glb_root, self)
	shark = SharkDrive.new()
	shark.name = "SharkDrive"
	add_child(shark)
	shark.setup(self)
	rear_guard = ElevatorRearGuard.new()
	add_child(rear_guard)
	rear_guard.setup(self)
	if number % 2 == 1:
		nexgen_cover = NexgenCover.new()
		add_child(nexgen_cover)
		nexgen_cover.setup(number)
	code_visuals = MachineCodeVisuals.new()
	code_visuals.name = "MachineCodeVisuals"
	add_child(code_visuals)
	code_visuals.setup(self)
	for state: Variant in Config.core_data().machine.get("states", []):
		var entry: Dictionary = state
		_state_kind[str(entry["state_id"])] = str(entry.get("kind", ""))
	driver.motion_finished.connect(_on_motion_finished)
	driver.pose_applied.connect(_on_pose_applied)
	if number == 1:
		EventBus.component_state_changed.connect(_on_component_state_changed)
		EventBus.machine_state_changed.connect(_on_machine_state_changed)
	else:
		lane.machine_component_changed.connect(_on_lane_condition)
		lane.machine_phase_changed.connect(_on_lane_phase)
	EventBus.lane_reset.connect(reset_from_core)
	sync_from_core.call_deferred()


## True when the machine state lets the pinsetter move (running phases and diagnostics cycling).
func machine_moves(state: StringName) -> bool:
	var kind: String = str(_state_kind.get(String(state), ""))
	return kind == "operating" or kind == "diagnostic"


## A new lane or a loaded save: the machine back at home, then the core's conditions shown again.
func reset_from_core() -> void:
	reset_started.emit()
	guard_held = false
	jammed = false
	ts1_misadjusted = false
	table_held = false
	table_short_m = 0.0
	ts2_swung = false
	jam_phase = JAM_NONE
	_show_stuck_object("none")
	remove_stuck_object(TABLE)
	driver.reset_to_rest()
	var lanes := LaneController.find(get_tree())
	driver.model_duty = lanes != null and lanes.sim != null and lanes.sim.mode in [Config.MODE_SANDBOX, Config.MODE_CENTER_OPERATIONS]
	stroke_probe.rotate_cam(0, false)
	_reset_bearings()
	guard_probe.reset()
	_restore_sweep_contact()
	elevator.reset()
	shark.reset()
	if nexgen_cover != null:
		nexgen_cover.reset()
	sync_from_core()
	# A cycle still waiting for the table (aborted by reset_started) resumes and ends.
	table_released.emit()


## Re-reads the core: poses, pause and the TS1 report.
func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or physical(SWING_SHAFT, ComponentStore.FIELD_OBSTRUCTION) == null:
		return
	var service := lane.machine(number).service
	if not service.changed.is_connected(_sample_supply):
		service.changed.connect(_sample_supply)
	_sample_supply()
	driver.paused = not machine_moves(lane.machine(number).state())
	_update_board_shape()
	ts1.last_reported = str(lane.machine(number).sensors.snapshot().get(String(Ts1JamSensor.SWITCH_ID), ""))
	var obstruction: String = str(physical(SWING_SHAFT, ComponentStore.FIELD_OBSTRUCTION))
	var mechanical: String = str(physical(TS1_MECHANISM, ComponentStore.FIELD_MECHANICAL))
	_set_jam(obstruction != "none", obstruction, true)
	_set_misadjusted(mechanical == "out_of_adjustment")
	ts1.update()
	elevator.sync_from_core()
	shark.sync_from_core()
	rear_guard.sync_from_core()
	code_visuals.sync_from_core()
	# After the lane's other resets (PinDeck re-racks the holders after this view hears lane_reset).
	_update_j2.call_deferred(true)


## True while the table may not start a stroke: a wedged object holds it, or it is still rising
## home after the repair (J2).
func table_blocked() -> bool:
	return table_held or driver.is_active(TABLE, TABLE_RISE)


## The table carriage's depth below home now (metres).
func table_depth() -> float:
	var pivot: Node3D = _table_pivot()
	if pivot == null:
		return 0.0
	return driver.rest_transform(pivot).origin.y - pivot.position.y


## The TS-2 lever's swing from rest now (degrees).
func ts2_lever_angle_deg() -> float:
	if _lever == null:
		return 0.0
	return rad_to_deg((_lever_rest.basis.inverse() * _lever.basis).get_rotation_quaternion().get_angle())


func _on_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	var cleared: Dictionary = {}
	if field == ComponentStore.FIELD_OBSTRUCTION and str(value) == "none" and _stuck.has(id) and stuck_object(id) != null:
		var stuck: Node3D = stuck_object(id)
		cleared = {
			"kind": str(stuck.get_meta(StuckObject.META_KIND, "object")),
			"layout": StringName(str(stuck.get_meta(StuckObject.META_LAYOUT, StuckObject.LAYOUT_TRAY))),
			"where": stuck.global_transform.translated_local(StuckObject.center_of(stuck)),
		}
	_apply_component_state(id, field, value)
	if not cleared.is_empty() and stuck_object(id) == null:
		stuck_object_cleared.emit(part_id(id), str(cleared["kind"]), cleared["layout"] as StringName, cleared["where"] as Transform3D)


func _apply_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if id == SWING_SHAFT and field == ComponentStore.FIELD_OBSTRUCTION:
		_set_jam(str(value) != "none", str(value), false)
	elif id == TS1_MECHANISM and field == ComponentStore.FIELD_MECHANICAL:
		_set_misadjusted(str(value) == "out_of_adjustment")
		ts1.update()
	elif (id == TABLE and field == ComponentStore.FIELD_OBSTRUCTION) or (TS2_MECHANICAL.has(id) and field == ComponentStore.FIELD_MECHANICAL):
		_update_j2(false)
	elevator.on_component_state(id, field, value)
	shark.on_component_state(id, field, value)
	rear_guard.on_component_state(id, field, value)
	code_visuals.on_component_state(id, field, value)


func _on_machine_state_changed(_from_state: StringName, to_state: StringName) -> void:
	driver.paused = not machine_moves(to_state)
	if not driver.paused and ts2_swung:
		_update_j2(false)
	_update_board_shape()


## The controller still commands an interrupted motor. Only the shaft
## sees a lost supply, and only position feedback can stop the cycle.
func _sample_supply() -> void:
	var lane := LaneController.find(get_tree())
	if lane == null or lane.sim == null:
		return
	var circuit := lane.machine(number).service
	driver.cpu = lane.machine(number).monitors.native
	driver.table_condition.line_ok = circuit.conducts(&"table.motor")
	driver.sweep_condition.line_ok = circuit.conducts(&"sweep.motor")
	driver.distributor_condition.line_ok = circuit.conducts(&"distributor.motor")
	driver.limiter_supply = circuit.conducts(&"table.stroke_limiter_solenoid")
	driver.tong_supply = circuit.conducts(&"table.tong_solenoid")
	if shark != null:
		shark.sample_supply(lane)


func _reverse_requested() -> bool:
	var lane := LaneController.find(get_tree())
	return lane != null and lane.sim != null and lane.machine(number).cycle.reversing()


func _on_shaft_sample(motion: Dictionary, stalled: bool, lift_bind: bool = false) -> void:
	var action: StringName = motion.action
	var phase: int = driver.linkage.phase(motion.time, motion.from, motion.to) if driver.linkage != null else clampi(
		roundi(1000.0 * (motion.time - motion.from) / maxf(0.0001, motion.to - motion.from)), 0, 1000)
	var travel: int = motion.readings.endpoint
	if motion.component_id == NexgenCycle.TABLE:
		stroke_probe.rotate_cam(phase, action == &"lower_to_detect")
	var lane := LaneController.find(get_tree())
	if lane == null or lane.sim == null:
		return
	var cpu := lane.machine(number).monitors.native
	var mask := NexgenCycle.ShaftContacts.contacts(cpu, NexgenCycle.ShaftContacts.axis(action), phase, travel)
	var with_tongs: bool = not motion.timing.is_empty() and action in [&"lower_to_detect", &"respot"]
	var tongs_open := with_tongs and stroke_probe.tongs_open()
	var tong_edge: bool = with_tongs and motion.get("tong_open", not tongs_open) != tongs_open
	var reverse := bool(motion.get("backing", false))
	var ms := mini(1500, floori(float(motion.get("reverse_s", 0.0)) * 1000.0 + 1.0e-6))
	var sample_time: bool = reverse and (ms >= 1500 or ms - int(motion.get("reported_ms", -50)) >= 50)
	if not stalled and not lift_bind and not sample_time and not tong_edge and motion.get("last_contacts", -1) == mask:
		return
	motion.last_contacts = mask
	var payload := {"component_id": motion.component_id, "action": action,
		"phase": phase, "travel": travel, "stalled": stalled}
	if with_tongs:
		motion.tong_open = tongs_open
		payload.tong_open = tongs_open
	if action == &"lower_to_detect" and (mask & 2):
		payload.fingers = stroke_probe.detector_mask()
	if reverse:
		payload.reverse_ms = ms
		motion.reported_ms = ms
	if lift_bind:
		payload.lift_bind = true
		_set_ts2_swung(true, true)
	if action == &"lower_guard" and (mask & 32) and physical(NexgenCycle.SWEEP, ComponentStore.FIELD_OBSTRUCTION) == "none":
		guard_held = false
	lane.machine_input(number, &"motion_sampled", payload)
	if reverse and ts2_swung and lane.machine(number).cycle.lift_bound and not lane.machine(number).cycle.lift_lever_loaded():
		_set_ts2_swung(false, false)


func _on_drive_stalled(component_id: StringName) -> void:
	LaneController.find(get_tree()).machine_input(number, &"motion_blocked", {
		"component_id": component_id, "blocker_id": &"", "drive_resisted": true,
	})


## The core hears a motion first: a fault it raises on motion_completed stops the machine (and
## pauses the driver) before the cycle starts its next motion from motion_completed_local.
func _on_motion_finished(component_id: StringName, action: StringName, readings: Dictionary) -> void:
	if component_id == &"sweep.assembly":
		_restore_sweep_contact()
	if component_id == TABLE and action == TABLE_RISE:
		table_short_m = 0.0
		table_released.emit()
	if component_id == TABLE and action == TABLE_HELD and jam_phase == JAM_DIPPING and table_held:
		# Low enough: the object is there, and the stroke's rise from this depth stops at it.
		jam_phase = JAM_RISING
		_set_stuck_hidden(stuck_object(TABLE), false)
		driver.play(TABLE, TABLE_HELD, PackedStringArray(), _dip_rise_time, _held_time, true, false)
	if REPORTED_MOTIONS.has("%s__%s" % [component_id, action]):
		var lane := LaneController.find(get_tree())
		if manual_cycle or number != 1:
			var payload := {"component_id": component_id, "action": action, "manual": manual_cycle}
			payload.merge(readings)
			lane.machine_input(number, &"motion_completed", payload)
		else:
			lane.report_playable_motion(component_id, action, readings)
	if component_id == NexgenCycle.SWEEP and action == &"lower_guard":
		guard_held = physical(component_id, ComponentStore.FIELD_OBSTRUCTION) == "pin"
		if guard_held:
			return
	motion_completed_local.emit(component_id, action)


func _on_pose_applied() -> void:
	_update_board_shape()
	_update_sweep_contact()
	_stretch_ts2_spring()
	if ts1_misadjusted and not jammed and _arm != null:
		_arm.position.y = _arm_rest.origin.y + ts1.makes_switch_at_m
	ts1.update()


## J1 item 1 (p.6-12): a pin, broken part or tool stuck in the table holds the rear swing shaft
## off horizontal, its roller lifts the TS1 actuator arm and makes the switch. Clearing it lets
## the shaft return (the rest of the jam clips) and the arm drops.
func _set_jam(on: bool, obstruction: String, instant: bool) -> void:
	if on == jammed:
		_show_stuck_object(obstruction if on else "none")
		return
	jammed = on
	_show_stuck_object(obstruction if on else "none")
	if on:
		driver.release(SWING_SHAFT, &"jam_ts1")
		driver.play(SWING_SHAFT, &"jam_ts1", PackedStringArray(), jam_hold_time if instant else 0.0, jam_hold_time, true, false)
	else:
		driver.release(SWING_SHAFT, &"jam_ts1")
		if instant:
			for clip: String in driver.clips_of_motion(SWING_SHAFT, &"jam_ts1"):
				driver.pose(PackedStringArray([clip]), 0.0)
		else:
			driver.play(SWING_SHAFT, &"jam_ts1", PackedStringArray(), jam_hold_time, -1.0, false, false)


## J1 item 2 (p.6-12): the TS1 jam mechanism out of adjustment makes the switch with the shafts
## in their normal rotation. Shown as the arm set high on its slide, at the lift that makes the
## switch (offset within the arm's recorded travel, -0.020 to 0.009 m; gameplay_assumption).
## The time in the jam clip's hold where the TS1 arm is lifted highest. A jammed shaft must keep
## TS1 made (p.6-12 J1 item 1), so an error is logged if even that lift misses the make point.
func _find_jam_hold_time() -> float:
	var clips: PackedStringArray = driver.clips_of_motion(SWING_SHAFT, &"jam_ts1")
	if clips.is_empty() or _arm == null:
		push_error("PinsetterView: no J1 jam clip or TS1 arm; jam hold uses the fallback time")
		return JAM_HOLD_FALLBACK
	var best_time: float = JAM_HOLD_FALLBACK
	var best_lift: float = -INF
	var t: float = JAM_HOLD_WINDOW.x
	while t <= JAM_HOLD_WINDOW.y + 0.0001:
		driver.pose(clips, t)
		var lift: float = ts1.lift()
		if lift > best_lift:
			best_lift = lift
			best_time = t
		t += 1.0 / 240.0
	driver.reset_to_rest()
	stroke_probe.rotate_cam(0, false)
	if best_lift < ts1.makes_switch_at_m - Ts1JamSensor.EPSILON_M:
		push_error("PinsetterView: the J1 jam clip lifts the TS1 arm %.5f m, below the make point %.5f m" % [best_lift, ts1.makes_switch_at_m])
	return best_time


func _set_misadjusted(on: bool) -> void:
	ts1_misadjusted = on
	if _arm == null or jammed:
		return
	_arm.position.y = _arm_rest.origin.y + (ts1.makes_switch_at_m if on else 0.0)


## The stuck object itself, visible in the table at the rear swing shaft (gameplay_assumption: its
## exact place and shape; the manual names only "a pin, broken part or tool"). It belongs to
## table.swing_shaft for selection, and grabbing it is the clear_obstruction interaction.
func _show_stuck_object(kind: String) -> void:
	if kind == "none" or kind.is_empty():
		remove_stuck_object(SWING_SHAFT)
		return
	var placement := Transform3D(Basis.IDENTITY, J1_STUCK_OFFSET)
	if kind == "pin":
		placement = Transform3D(Basis(Quaternion(Vector3.UP, J1_PIN_AXIS.normalized())), J1_PIN_BASE)
	show_stuck_object(SWING_SHAFT, kind, J1_STUCK_INTERACTION, placement)


## Shows an object of `kind` stuck at a component (in the component node's frame, at `placement`);
## grabbing it is `interaction` on that component (StuckObject, HandGrab). Replaces any object
## already shown there. Returns the object (null when the component has no node).
## `parent` (default: the component's node) is the node the placement is in, for an object that
## rides a moving part (J2's rides the table carriage); `layout` is StuckObject's.
func show_stuck_object(component_id: StringName, kind: String, interaction: StringName, placement: Transform3D, parent: Node3D = null, layout: StringName = StuckObject.LAYOUT_TRAY) -> Node3D:
	remove_stuck_object(component_id)
	var node: Node3D = parent if parent != null else _rig_node(component_id)
	if node == null:
		return null
	var stuck: Node3D = StuckObject.build(kind, part_id(component_id), interaction, layout)
	stuck.transform = placement
	node.add_child(stuck)
	_stuck[component_id] = stuck
	return stuck


## Takes the object stuck at a component away (its node is freed at the end of the frame).
func remove_stuck_object(component_id: StringName) -> void:
	var stuck: Variant = _stuck.get(component_id)
	_stuck.erase(component_id)
	if stuck is Node3D and is_instance_valid(stuck):
		var node: Node3D = stuck
		# Out of the ray at once (the node lingers until queue_free runs).
		for handle: Node in node.find_children("*", "CollisionObject3D", true, false):
			(handle as CollisionObject3D).collision_layer = 0
		node.queue_free()


## The part the hands take off and put back for a component (the rear elevator guard), or null:
## InteractionSystem.perform_by_player asks it before the player's remove / reinstall.
func hands_part(component_id: StringName) -> Node:
	if rear_guard != null and component_id == ElevatorRearGuard.COMPONENT:
		return rear_guard
	return null


## The object stuck at a component now, or null.
func stuck_object(component_id: StringName) -> Node3D:
	if deck != null and component_id in [&"elevator.assembly", &"elevator.top_bracket"]:
		return deck.elevator_contact.jam_pin(component_id)
	if shark != null and component_id in [SharkDrive.PIN_GUIDE, SharkDrive.LINKAGE]:
		return shark.jam_pin(component_id)
	var stuck: Variant = _stuck.get(component_id)
	return stuck if stuck is Node3D and is_instance_valid(stuck) else null


# --- J2 ------------------------------------------------------------------------------------------

## Reads the J2 root conditions from the core and shows them (see the header). `instant`: a load or
## a new lane (poses set at once), else a change seen while playing.
func _update_j2(instant: bool) -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or physical(TABLE, ComponentStore.FIELD_OBSTRUCTION) == null:
		return
	var obstruction: String = str(physical(TABLE, ComponentStore.FIELD_OBSTRUCTION))
	var wedged: bool = obstruction != "none" and not obstruction.is_empty()
	var lever: bool = wedged
	for id: StringName in TS2_MECHANICAL:
		if str(physical(id, ComponentStore.FIELD_MECHANICAL)) == "out_of_adjustment":
			lever = true
	_show_wedged_object(obstruction if wedged else "none")
	_set_table_held(wedged, instant)
	# A forming hold swings the lever once the table is stopped (_physics_process).
	if wedged and table_held and jam_phase != JAM_HELD:
		lever = false
		for id: StringName in TS2_MECHANICAL:
			if str(physical(id, ComponentStore.FIELD_MECHANICAL)) == "out_of_adjustment":
				lever = true
	_set_ts2_swung(lever or lane.machine(number).cycle.lift_lever_loaded(), instant)


func _physics_process(_delta: float) -> void:
	if jam_phase == JAM_RISING and driver.motion_time(TABLE, TABLE_HELD) >= _held_time - 0.0005:
		jam_phase = JAM_HELD
		_set_ts2_swung(true, false)


func _show_wedged_object(kind: String) -> void:
	if kind == "none":
		remove_stuck_object(TABLE)
		return
	var current: Node3D = stuck_object(TABLE)
	if current != null and str(current.get_meta(StuckObject.META_KIND, "")) == kind:
		return
	_place_wedged_object()
	show_stuck_object(TABLE, kind, J2_STUCK_INTERACTION, j2_placement, _table_pivot(), StuckObject.LAYOUT_WEDGED)


## Where the wedged object rests now: on the pin in holder 7, else on the holder, under station 7;
## and the gap it fills at home (the carriage may be part way down a stroke).
func _place_wedged_object() -> void:
	var pivot: Node3D = _table_pivot()
	if pivot == null:
		return
	var holder: AABB = bounds_of(J2_HOLDER)
	var station: AABB = bounds_of(J2_STATION)
	var support_y: float = holder.end.y
	var loaded: Pin = deck.holder_pin(J2_HOLDER_POSITION) if deck != null else null
	if loaded != null:
		var pin_box: AABB = _mesh_bounds(loaded)
		if pin_box.size != Vector3.ZERO:
			support_y = pin_box.end.y
	var depth: float = driver.rest_transform(pivot).origin.y - pivot.position.y
	# Signed: a loaded pin all but touches the station at home (Track 2 geometry).
	j2_gap_m = station.position.y - (support_y + depth)
	var spot: Vector3 = Vector3(station.get_center().x, support_y, holder.get_center().z)
	j2_placement = Transform3D(pivot.global_basis.inverse(), pivot.global_transform.affine_inverse() * spot)


static func _mesh_bounds(root: Node3D) -> AABB:
	var have: bool = false
	var box: AABB = AABB()
	for child: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = child as MeshInstance3D
		if mesh.mesh == null:
			continue
		var part: AABB = mesh.global_transform * mesh.get_aabb()
		box = part if not have else box.merge(part)
		have = true
	return box


## The wedged object keeps the table short of home by its height less the gap at home, so it is
## pressed between the table's top and the distributor's pin station.
func _set_table_held(on: bool, instant: bool) -> void:
	if on == table_held:
		return
	if on:
		if _table_stroke_active():
			return
		var stuck: Node3D = stuck_object(TABLE)
		var height: float = StuckObject.local_bounds(stuck).size.y if stuck != null else 0.0
		table_short_m = maxf(height - j2_gap_m, J2_MIN_SHORT_M)
		_held_time = _rise_time_for(table_short_m)
		table_held = true
		driver.release(TABLE, TABLE_RISE)
		var depth: float = table_depth()
		if instant:
			jam_phase = JAM_HELD
			driver.play(TABLE, TABLE_HELD, PackedStringArray(), _held_time, _held_time, true, false)
			return
		var dip: float = table_short_m + J2_DIP_MARGIN_M
		if depth < dip - 0.001:
			# The table's next rise (see the header): down first, the object hidden until it fits.
			jam_phase = JAM_DIPPING
			_dip_rise_time = _rise_time_for(dip)
			_set_stuck_hidden(stuck, true)
			driver.play(TABLE, TABLE_HELD, PackedStringArray(), _descent_time_for(depth), _descent_time_for(dip), false, false)
		else:
			jam_phase = JAM_RISING
			driver.play(TABLE, TABLE_HELD, PackedStringArray(), _rise_time_for(depth), _held_time, true, false)
		return
	table_held = false
	jam_phase = JAM_NONE
	driver.release(TABLE, TABLE_HELD)
	var clips: PackedStringArray = driver.clips_of_motion(TABLE, TABLE_RISE)
	if instant:
		driver.pose(clips, driver.duration_of(clips))
		table_short_m = 0.0
		table_released.emit()
	else:
		# Pausable: it waits for the machine to run again (the restart that verifies the repair).
		driver.play(TABLE, TABLE_RISE, PackedStringArray(), _rise_time_for(table_depth()), -1.0, false, true)


## A stuck object out of sight and out of the view ray (while the table is too high for it), or
## back.
static func _set_stuck_hidden(stuck: Node3D, hidden: bool) -> void:
	if stuck == null:
		return
	stuck.visible = not hidden
	for handle: Node in stuck.find_children("*", "CollisionObject3D", true, false):
		(handle as CollisionObject3D).collision_layer = 0 if hidden else PhysicsLayers.PICKABLE


func _table_stroke_active() -> bool:
	for action: StringName in TABLE_STROKES:
		if driver.is_active(TABLE, action):
			return true
	return false


## The TS-2 lever on its switch (Track 2's swing_on_jam held at full swing), or swung back by its
## spring (the rest of the clip, not pausable: the mechanic's repair on a stopped machine).
func _set_ts2_swung(on: bool, instant: bool) -> void:
	if on == ts2_swung:
		return
	ts2_swung = on
	driver.release(TS2_LEVER, TS2_JAM)
	if on:
		driver.play(TS2_LEVER, TS2_JAM, PackedStringArray(), ts2_hold_time if instant else 0.0, ts2_hold_time, true, false)
	elif instant:
		driver.pose(driver.clips_of_motion(TS2_LEVER, TS2_JAM), 0.0)
	else:
		driver.play(TS2_LEVER, TS2_JAM, PackedStringArray(), ts2_hold_time, -1.0, false, false)
	_stretch_ts2_spring()


## tower.ts2_spring has no action: its pivot record says to stretch it along its axis by
## (rest_length + hook travel) / rest_length, hook travel = hook_arm * sin(lever angle), so its hook
## stays on the lever (assets/README.md "TS-2 jam (J2)"). The mesh stretches; its collider does not.
func _stretch_ts2_spring() -> void:
	if _spring == null or _lever == null:
		return
	var angle: float = deg_to_rad(ts2_lever_angle_deg())
	var stretch: float = (_spring_length_m + _hook_arm_m * sin(angle)) / _spring_length_m
	var a: Vector3 = _spring_axis
	var k: float = stretch - 1.0
	var scale_basis: Basis = Basis(Vector3(1.0, 0.0, 0.0) + a * (a.x * k), Vector3(0.0, 1.0, 0.0) + a * (a.y * k), Vector3(0.0, 0.0, 1.0) + a * (a.z * k))
	_spring.transform = Transform3D(_spring_rest.basis * scale_basis, _spring_rest.origin)
	var undo: Transform3D = Transform3D(scale_basis.inverse(), Vector3.ZERO)
	for body: Variant in _spring_bodies:
		if is_instance_valid(body):
			(body as Node3D).transform = undo * (_spring_bodies[body] as Transform3D)


## Measured once with the machine at home (before the sensors listen to pose_applied): the set
## stroke's rise, the gap the wedged object fills, the lever's full swing and the spring's record.
func _setup_j2(reference: PinsetterView = null) -> void:
	var pivot: Node3D = _table_pivot()
	var clips: PackedStringArray = driver.clips_of_motion(TABLE, TABLE_HELD)
	if reference != null:
		_rise = reference._rise
		_descent = reference._descent
	elif pivot == null or clips.is_empty():
		push_error("PinsetterView: no table carriage or set stroke; J2 cannot hold the table")
	else:
		var home_y: float = pivot.position.y
		var samples: Array[Vector2] = []
		var deepest: int = 0
		var duration: float = driver.duration_of(clips)
		var t: float = 0.0
		while t <= duration + 0.0001:
			driver.pose(clips, minf(t, duration))
			samples.append(Vector2(minf(t, duration), home_y - pivot.position.y))
			if samples[samples.size() - 1].y >= samples[deepest].y - 0.00001:
				deepest = samples.size() - 1
			t += 1.0 / 240.0
		_rise = samples.slice(deepest)
		_descent = samples.slice(0, deepest + 1)
		driver.reset_to_rest()
	stroke_probe.rotate_cam(0, false)
	_lever = _rig_node(TS2_LEVER)
	if _lever != null:
		_lever_rest = driver.rest_transform(_lever)
		var lever_clips: PackedStringArray = driver.clips_of_motion(TS2_LEVER, TS2_JAM)
		var best: float = -1.0
		var time: float = 0.0
		var length: float = driver.duration_of(lever_clips)
		while time <= length + 0.0001:
			driver.pose(lever_clips, time)
			var angle: float = ts2_lever_angle_deg()
			if angle >= best - 0.0001:
				best = maxf(best, angle)
				ts2_hold_time = time
			time += 1.0 / 240.0
		driver.reset_to_rest()
	stroke_probe.rotate_cam(0, false)
	_spring = _rig_node(TS2_SPRING)
	if _spring != null:
		_spring_rest = _spring.transform
		for body: Node in _spring.find_children("*", "CollisionObject3D", true, false):
			if body.get_parent() == _spring:
				_spring_bodies[body] = (body as Node3D).transform
		var record: Dictionary = ComponentRegistry.pivot_of(TS2_SPRING)
		var axis: Array = record.get("axis_vector", [0.0, 1.0, 0.0])
		# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
		_spring_axis = Vector3(float(axis[0]), float(axis[2]), -float(axis[1])).normalized()
		_spring_length_m = float(record.get("rest_length_m", TS2_SPRING_LENGTH_M))
		_hook_arm_m = float(record.get("hook_arm_m", TS2_HOOK_ARM_M))


## The clip time on the set stroke's descent where the table first reaches `depth` below home.
func _descent_time_for(depth: float) -> float:
	if _descent.is_empty():
		return 0.0
	for i: int in range(1, _descent.size()):
		var before: Vector2 = _descent[i - 1]
		var after: Vector2 = _descent[i]
		if after.y >= depth:
			if after.y - before.y <= 0.000001:
				return after.x
			return lerpf(before.x, after.x, (depth - before.y) / (after.y - before.y))
	return _descent[_descent.size() - 1].x


## The clip time on the set stroke's rise where the table is `depth` below home.
func _rise_time_for(depth: float) -> float:
	if _rise.is_empty():
		return 0.0
	for i: int in range(1, _rise.size()):
		var before: Vector2 = _rise[i - 1]
		var after: Vector2 = _rise[i]
		if after.y <= depth:
			if before.y - after.y <= 0.000001:
				return after.x
			return lerpf(before.x, after.x, (before.y - depth) / (before.y - after.y))
	return _rise[_rise.size() - 1].x


func _swap_moving_bodies() -> void:
	# Multiple animation tracks can cover the same subtree. Replacing a
	# body frees the original and can retire another collider on tree exit.
	# Keep stable keys and resolve each surviving body just before its swap.
	# Machine components only collide with inventory, people and loose
	# items. Avoid internal reaction pairs between bolted-together parts.
	for body: StaticBody3D in glb_root.find_children("*", "StaticBody3D", true, false):
		body.collision_mask &= ~PhysicsLayers.WORLD
	var seen: Dictionary[int, bool] = {}
	var moving := driver.animated_nodes()
	# The damped hinges and solenoid have their own mechanical solver.
	# Their contact bodies must transmit motion on both sides of a pair.
	for part: StringName in [PairReturn.PIT_BOARD, &"ball_return.ball_door", &"ball_return.ball_door_solenoid",
			&"switch_cluster.cam", &"switch_cluster.magnetic_activator", ElevatorRearGuard.COMPONENT, SharkDrive.LINKAGE]:
		var mount := _rig_node(part)
		if mount != null:
			moving.append(mount)
	for node: Node3D in moving:
		for body: Node in node.find_children("*", "StaticBody3D", true, false):
			seen[body.get_instance_id()] = true
	for id: int in seen:
		var body := instance_from_id(id) as StaticBody3D
		if body != null and body.get_parent() != null:
			_links.append(_fit_link(body))


func part_id(id: StringName) -> StringName:
	return id if number == 1 else ComponentRegistry.instance_id(id, number)


func physical(id: StringName, field: StringName) -> Variant:
	return LaneController.find(get_tree()).physical_field(part_id(id), field)


func bounds_of(id: StringName) -> AABB:
	return ComponentRegistry.world_aabb(part_id(id))


func _rig_node(id: StringName) -> Node3D:
	return ComponentRegistry.node_of(part_id(id))


func _table_pivot() -> Node3D:
	return ComponentRegistry.pivot_node(part_id(TABLE))


func _on_lane_condition(source: int, id: StringName, field: StringName, value: Variant) -> void:
	if String(id).begins_with(LaneController.ACCELERATOR_PREFIX):
		# The odd view hosts shared equipment even when the affected lane
		# is the right machine. Never leave duplicate plugs or grab handles.
		if number % 2 == 0 or source < number or source > number + 1:
			return
	elif source != number:
		return
	_on_component_state_changed(id, field, value)


func _on_lane_phase(source: int, from: StringName, to: StringName) -> void:
	if source == number:
		_on_machine_state_changed(from, to)


func _report_ts1(id: StringName, closed: bool) -> void:
	LaneController.find(get_tree()).machine_input(number, &"switch_changed", {"component_id": id, "closed": closed})


func _payload_mass(sweep: bool) -> float:
	if sweep:
		return guard_probe.swept_mass()
	var kg := 0.0
	if deck != null:
		for pin: Pin in deck.pins:
			if pin.state == Pin.State.HOLDER or pin.state == Pin.State.GRIPPED:
				kg += pin.mass
	return kg


func _collect_sweep_bodies() -> void:
	var sweep: Node3D = _rig_node(&"sweep.assembly")
	if sweep == null:
		push_error("PinsetterView: sweep.assembly not registered")
		return
	for body: Node in sweep.find_children("*", "CollisionObject3D", true, false):
		_sweep_bodies[body] = (body as Node3D).global_position.z
	_solidify_board()


## Use the same open steelwork on a parked and a powered board.
func _solidify_board() -> void:
	var board := _rig_node(&"sweep.board")
	sweep_contact = board.get_node("sweep_board__col") as RigidBody3D
	_board_rest_material = sweep_contact.physics_material_override
	_board_push_material.absorbent = true
	_board_push_material.bounce = Pin.BOUNCE
	if _board_rest_material != null:
		_board_push_material.friction = _board_rest_material.friction
	sweep_contact.collision_layer |= PhysicsLayers.SWEEP_BOARD
	_update_board_shape()


func _update_board_shape() -> void:
	if sweep_contact == null:
		return
	var powered := not driver.paused and driver.is_active(NexgenCycle.SWEEP, &"sweep_once")
	var rubber := _board_push_material if powered else _board_rest_material
	if sweep_contact.physics_material_override != rubber:
		sweep_contact.physics_material_override = rubber


## The sweep pushes pins toward the pit on its back stroke. On the return stroke toward the foul
## line its parts pass over the pit and the pit edge, where the deadwood it pushed now lies; a
## sweep collider moving forward would throw those pins back down the lane. gameplay_assumption:
## a sweep part travelling toward the foul line does not touch pins (it is on the TABLE layer for
## that frame; the GLB's simplified colliders cannot ride over them as the real parts do).
func _update_sweep_contact() -> void:
	for body: Variant in _sweep_bodies:
		var node: CollisionObject3D = body as CollisionObject3D
		if not is_instance_valid(node):
			continue
		var z: float = node.global_position.z
		var forward: bool = z > float(_sweep_bodies[body]) + 0.0001
		_sweep_bodies[body] = z
		var layer := PhysicsLayers.TABLE if forward else PhysicsLayers.WORLD
		node.collision_layer = layer | PhysicsLayers.SWEEP_BOARD if node == sweep_contact else layer


## Only session and save placement may re-seat an entire mechanism.
func _reset_bearings() -> void:
	for link: Link in _links:
		if is_instance_valid(link):
			link.reset_bearing()


## A sweep at rest touches pins again (the guard stops pins and the ball).
func _restore_sweep_contact() -> void:
	_update_board_shape()
	for body: Variant in _sweep_bodies:
		var node: CollisionObject3D = body as CollisionObject3D
		if is_instance_valid(node):
			node.collision_layer = PhysicsLayers.WORLD | PhysicsLayers.SWEEP_BOARD if node == sweep_contact else PhysicsLayers.WORLD
			_sweep_bodies[body] = node.global_position.z


func _move_table_to_layer() -> void:
	var table: Node3D = _rig_node(&"table.assembly")
	if table == null:
		push_error("PinsetterView: table.assembly not registered")
		return
	for body: Node in table.find_children("*", "CollisionObject3D", true, false):
		(body as CollisionObject3D).collision_layer = PhysicsLayers.TABLE


static func _fit_link(body: StaticBody3D) -> Link:
	var replacement := Link.new()
	replacement.physics_material_override = body.physics_material_override
	replacement.name = body.name
	replacement.transform = body.transform
	replacement.collision_layer = body.collision_layer
	replacement.collision_mask = body.collision_mask
	for meta: StringName in body.get_meta_list():
		replacement.set_meta(meta, body.get_meta(meta))
	for child: Node in body.get_children():
		body.remove_child(child)
		replacement.add_child(child)
	var parent: Node = body.get_parent()
	var index: int = body.get_index()
	parent.remove_child(body)
	body.free()
	parent.add_child(replacement)
	parent.move_child(replacement, index)
	var component := String(ComponentRegistry.base_id(ComponentRegistry.component_of(replacement)))
	var kg := 2.4
	var moment := 0.048
	if component == "elevator.rear_guard":
		kg = ElevatorRearGuard.PANEL_KG
		moment = 2.2
	elif component == "sweep.board":
		kg = 26.0
		moment = 4.8
	elif component == "ball_accelerator.front_pulley":
		kg = 3.45
		moment = 0.019
	elif component == "ball_return.ball_cushion":
		kg = 22.0
		moment = 3.8
	elif component == "shark.solenoid_linkage":
		kg = 0.36
		moment = 0.0018
		replacement.lock_rotation = true
		replacement.axis_lock_linear_y = true
		replacement.axis_lock_linear_z = true
	elif component == "ball_return.ball_door":
		kg = 3.5
		moment = 0.074
	elif component.begins_with("table.pinholder.") or component.begins_with("table.spotting_tong."):
		kg = 9.0
		moment = 0.19
	elif component.begins_with("sweep.") or component == "table.rack":
		kg = 12.0
		moment = 1.4
	replacement.install(kg, moment, replacement.transform, true)
	return replacement


func _bind_mirrors() -> void:
	var record: Dictionary = ComponentRegistry.build_record(ASSET)
	var pivots: Dictionary = record.get("pivots", {})
	for id: Variant in pivots:
		var pivot: Dictionary = pivots[id]
		var mirror: Variant = pivot.get("mirror")
		if not (mirror is Dictionary):
			continue
		var owner_node: Node3D = _rig_node(StringName(str(id)))
		if owner_node == null:
			continue
		var mirror_node: Node3D = null
		for sibling: Node in owner_node.get_parent().get_children():
			if sibling.get_meta(ComponentRegistry.META_ROLE, &"") == ComponentRegistry.ROLE_MIRROR and sibling.get_meta(ComponentRegistry.META_COMPONENT, "") == part_id(StringName(str(id))):
				mirror_node = sibling as Node3D
		if mirror_node == null:
			push_error("PinsetterView: mirror arm of %s not found" % id)
			continue
		var axis_values: Array = pivot.get("axis_vector", [0.0, 0.0, 1.0])
		# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
		var axis: Vector3 = Vector3(float(axis_values[0]), float(axis_values[2]), -float(axis_values[1]))
		driver.add_mirror(owner_node, mirror_node, axis, float((mirror as Dictionary).get("factor", -1.0)))


static func _read_json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
