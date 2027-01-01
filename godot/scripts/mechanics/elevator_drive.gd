class_name ElevatorDrive
extends Node
## The pin elevator in motion and the EC switch it pulses (GS-TS-47-902739-000 p.6-12, EJ:
## "Elevator shovels not rotating properly. "EC" switch on elevator not being pulsed by a pin shovel
## at least once every 6 seconds"). Owned by PinsetterView.
##
## - The core enables the drive when elevator.assembly is "running". The actual
##   travel also depends on motor speed, belt transmission, chain condition
##   and slack. Stopping the chain holds each axle but leaves the pan free to pivot.
## - The native chain wraps each link around the drive and deflection
##   sprockets. Every eighteenth roller is the axle of a cam-guided shovel.
##   The script fallback uses the original smooth path and scrolling strip.
## - EC: every shovel's left track wheel touches the EC switch leaf once per pitch of chain travel,
##   while advance mod pitch_m is inside ec_switch.advance_window_mod_pitch_m. Entering that window
##   is one elevator_pulsed (docs/EVENTS.md) from the real motion: a stopped elevator sends none,
##   so the core's 6 s watchdog runs out. Each mounted chain registers as its
##   lane's EC source. Only a lane without a rig gets synthetic pulses.
## - Time: the chain moves on LaneController.game_time_passed, the game time the core's clock is
##   sent, never on its own frame delta, so the chain and the core's 6 s EJ watchdog stay on one
##   clock (a stopped game clock stops the chain; LaneController.advance_clock moves it). A save
##   keeps the chain's position and condition. Older saves use ec_phase_ms.
## - Speed: "The EC switch is actuated about every 2.5 seconds" (bb_osm_47_902735_000 p.1-10, read
##   with the build record's ec_switch note). One shovel pitch (0.28575 m) per 2.5 s is nominal.
## - EJ item 1 (shovel_wedged: elevator.shovel mechanical_condition "binding"): one shovel at the
##   bottom of the return run, just above the lower gear, is shown flipped up and wedged. Where:
##   GS-X OM p.38 step 3c, "Check at the bottom of the elevator for a shovel that has flipped over".
##   Its attitude (FLIP_DEG) is gameplay_assumption. Grabbing its work handle is "adjust" on
##   elevator.shovel (EJ.json step free_flipped_shovel), decided by the core. Once the core says
##   "ok" it drops back to its place on the chain. GS-X OM p.38 step 4 also says to "manually rotate
##   the elevator in the reverse direction" to bring the flipped shovel where it can be turned back:
##   the core has no such step (only adjust on elevator.shovel), so turning the elevator by hand is
##   modelled separately as an isolated EC field action on an unblocked chain.
## - EJ item 2 (pin_caught): a pin that holds back a shovel anywhere past the lifting run makes the
##   clutch slip just as a load on the way up does. So a real pin underneath the elevator, or one
##   wedged against the structure on top, stops the chain (Kyle, 2026-12-31). A hand that pulls on
##   the clamped pin turns the stopped elevator back (turn_back, HandGrab). The manual names that
##   step for a flipped shovel only. For a pin it is a gameplay_assumption.
## - The distributor belt and the accelerator's flat belt scroll while their motors run (the core's
##   distributor.motor / ball_accelerator.motor operational_status); their speeds are
##   gameplay_assumption (TODO(UNVERIFIED): no belt speed is printed).

## Match the extended lift in the build record at paths["elevator.chain"].
const PATH_ID: String = "elevator.chain"
const PULSE_INTERVAL_S: float = 2.5
const FALLBACK_LENGTH_M: float = 4.0005
const FALLBACK_PITCH_M: float = 0.28575
const FALLBACK_LINKS_PER_PITCH := 18
const FALLBACK_EC_WINDOW: Vector2 = Vector2(0.12957, 0.15618)

## A pressure plate under the pit belt engages the faster chain sprocket.
## The dashpot filters individual impacts. Weight on a rising flight holds
## the clutch in until the last load is off the chain. Estimated tuning.
class FeedClutch:
	const HIGH_RATIO := 2.10
	const TAKEUP_PER_S := 2.8
	const DAMPING_S := 0.14
	const ENGAGE_N := 39.0 # between the weight of two and three pins
	const RELEASE_N := 2.0
	var ratio := 1.0
	var pressure_n := 0.0
	var engaged := false

	func reset() -> void:
		ratio = 1.0
		pressure_n = 0.0
		engaged = false

	func step(dt: float, force_n: float, payload_kg: float) -> void:
		pressure_n = lerpf(pressure_n, force_n, 1.0 - exp(-dt / DAMPING_S))
		if pressure_n >= ENGAGE_N:
			engaged = true
		elif pressure_n < RELEASE_N and payload_kg == 0.0:
			engaged = false
		ratio = move_toward(ratio, HIGH_RATIO if engaged else 1.0, dt * TAKEUP_PER_S)

	func capture() -> Dictionary:
		return {"pressure_n": pressure_n, "ratio": ratio, "engaged": engaged}

	func takeup() -> float:
		return clampf((ratio - 1.0) / (HIGH_RATIO - 1.0), 0.0, 1.0)

	static func valid(record: Variant) -> bool:
		if not record is Dictionary or record.size() != 3 or not record.get("engaged") is bool:
			return false
		for key: String in ["pressure_n", "ratio"]:
			var value: Variant = record.get(key)
			if not (value is int or value is float) or not is_finite(value) or value < 0.0:
				return false
		return record.ratio >= 1.0 and record.ratio <= HIGH_RATIO

	func restore(record: Dictionary) -> void:
		pressure_n = record.pressure_n
		ratio = record.ratio
		engaged = record.engaged


## 252 links move a marked tooth by ten pockets on a 22-tooth wheel.
## Both material identities repeat after eleven chain circuits.
const TOOTH_PERIOD := 11
const Links := preload("res://scripts/mechanics/elevator_links.gd")
const ELEVATOR: StringName = &"elevator.assembly"
const SHOVEL: StringName = &"elevator.shovel"
const DISTRIBUTOR_MOTOR: StringName = &"distributor.motor"
const ACCELERATOR_MOTOR: StringName = &"ball_accelerator.motor"
## EJ item 1 swings the tray up and back against the return run, visible
## from behind with the rear guard off. The angle is a gameplay assumption.
const FLIP_DEG: float = -150.0
## Belt speeds (gameplay_assumption, see the header).
const BELT_SPEED_M_S: float = 0.6

## The original lower shaft was 88 mm above the belt, allowing the
## bead to push a pin away but never pass beneath its belly. Mount
## the entire pair of sprockets lower, retaining chain pitch and EC
## timing. The fixed upper cam and ejector keep their world heights.
const DROP_M := 0.106

## Chain travel since rest (metres) and the pulses sent.
var advance: float = 0.0
var pulses_sent: int = 0
## The shovel shown flipped (EJ item 1), or null.
var flipped_shovel: Node3D = null

var _view: PinsetterView = null
var _number: int = 1
var _parts: Dictionary[StringName, Node3D] = {}
const TABLE_MOTOR := &"table.motor"
const SWEEP_MOTOR := &"sweep.motor"
var _length: float = FALLBACK_LENGTH_M
var _pitch: float = FALLBACK_PITCH_M
var _ec_window: Vector2 = FALLBACK_EC_WINDOW
var _segments: Array = []
var _upper_centre: Vector2 = Vector2(20.27852, 1.59225)
var _lower_centre: Vector2 = Vector2(20.27852, -0.23207)
var _radius: float = 0.056
var _attitude_keys: Array[Vector2] = []
## [{"node", "rest": Transform3D (global), "rest_s", "rest_angle"}]
var _shovels: Array = []
const Flight := preload("res://scripts/mechanics/elevator_flight.gd")
var _flights: Array[Flight] = []
var _u_per_metre: float = 31.49606
## [{"material": BaseMaterial3D, "u_per_metre", "status_of", "advance"}]
var _scrolls: Array = []
var _chain_material: BaseMaterial3D = null
var _links: Links
var _payloads := PackedFloat32Array()
var _links_per_pitch := FALLBACK_LINKS_PER_PITCH
var _link_pitch: float:
	get:
		return _pitch / _links_per_pitch
var _in_window: bool = false
var _flip_handle: StaticBody3D = null
## The LaneController this chain pulses EC for (attached), or null.
var _lane: LaneController = null


## All four mounts use the same mechanical source of EC roller crossings.
var physics := GsPhysics.create(&"GsCirculation")
var motor_rpm := 0.0
var torque_nm := 0.0
var slip := 0.0
var deflection := 0.0
## Lag of a shovel that a body holds back beyond the lifting run, and that
## shovel once the clutch has lost nearly all of its drive to it.
const STALLED := 0.9
var obstruction_m := 0.0
var held_flight: Flight = null
var chain_speed := 0.0
var belt_speed := PinDeck.PATH_SPEED
var chain_tension := 2
var chain_wear := 0.0
var _ratio := 1.0
var feed_clutch := FeedClutch.new()
var _pan_load_kg := 0.0


func follow_machine(controller: LaneController, number: int, root: Node3D, view: PinsetterView) -> void:
	_view = view
	_number = number
	_parts = MachinePairAssembly.components(root)
	_lane = controller
	_bind()
	restore_ec_phase_ms(controller.machine_phase_ms(_number))
	controller.attach_ec_chain(_number - 1, self)


func setup(view: PinsetterView) -> void:
	_view = view
	_bind()


func _bind() -> void:
	var record: Dictionary = (ComponentRegistry.build_record(PinsetterView.ASSET).get("paths", {}) as Dictionary).get(PATH_ID, {})
	_length = float(record.get("length_m", FALLBACK_LENGTH_M))
	_pitch = float(record.get("pitch_m", FALLBACK_PITCH_M))
	_links_per_pitch = int(record.get("links_per_pitch", FALLBACK_LINKS_PER_PITCH))
	var ec: Dictionary = record.get("ec_switch", {})
	var window: Array = ec.get("advance_window_mod_pitch_m", [FALLBACK_EC_WINDOW.x, FALLBACK_EC_WINDOW.y])
	_ec_window = Vector2(float(window[0]), float(window[1]))
	_segments = record.get("segments", [])
	var upper: Array = (record.get("upper_gear", {}) as Dictionary).get("centre", [0.0, _upper_centre.x, _upper_centre.y])
	var lower: Array = (record.get("lower_gear", {}) as Dictionary).get("centre", [0.0, _lower_centre.x, _lower_centre.y])
	_upper_centre = Vector2(float(upper[1]), float(upper[2]) - DROP_M)
	_lower_centre = Vector2(float(lower[1]), float(lower[2]) - DROP_M)
	_radius = float((record.get("upper_gear", {}) as Dictionary).get("pitch_radius_m", _radius))
	for key: Variant in (record.get("attitude", {}) as Dictionary).get("keys", []):
		var travel := float((key as Array)[0])
		if travel > 0.0 and travel < _upper_centre.y - _lower_centre.y - 0.001:
			travel += DROP_M
		_attitude_keys.append(Vector2(travel, float((key as Array)[1])))
	# The guide roller rides over the ejector nub once on the front
	# run. Estimated 3 mm deflection at the 40 mm lever. Move the
	# tray itself so a loose load responds through its own contacts.
	if record.has("ejector"):
		var bump := float(record.ejector.s_m) + DROP_M
		_attitude_keys.insert(1, Vector2(bump + 0.012, 0.0))
		_attitude_keys.insert(1, Vector2(bump, -4.3))
		_attitude_keys.insert(1, Vector2(bump - 0.012, 0.0))
	if physics != null:
		var contact: Array = ec.get("s_window_m", [2.44557, 2.47218])
		physics.configure(_upper_centre, _lower_centre, _radius, _length, _pitch,
			Vector2(contact[0], contact[1]), PackedVector2Array(_attitude_keys))
	for index: int in range(1, int(record.get("shovels", 14)) + 1):
		var id: StringName = StringName("elevator.shovel.%02d" % index)
		var node: Node3D = ComponentRegistry.node_of(id) if _number == 1 else _parts.get(id)
		if node == null:
			continue
		var pivot: Dictionary = ComponentRegistry.pivot_of(id)
		_shovels.append({"node": node, "rest": node.global_transform, "rest_s": float(pivot.get("path_rest_s_m", 0.0)), "rest_angle": float(pivot.get("path_rest_angle_deg", 0.0))})
		if physics != null:
			physics.add_flight(node.global_transform, _shovels.back().rest_s, _shovels.back().rest_angle)
	var driven: Dictionary = ComponentRegistry.build_record(PinsetterView.ASSET).get("driven_materials", {})
	var chain_entry: Dictionary = driven.get("scroll_elevator_chains", {})
	_u_per_metre = float(chain_entry.get("u_per_metre", _u_per_metre))
	_chain_material = _own_material(&"elevator.chain", "scroll_elevator_chains")
	if _view != null and not _shovels.is_empty():
		_view._rig_node(&"elevator.chain").position.y -= DROP_M
		_view._rig_node(&"elevator.switch_ec").position.y -= DROP_M
	if physics != null and not _shovels.is_empty():
		_payloads.resize(_shovels.size())
		_links = Links.new(_view, record, physics)
		_links.pose(physics, advance)
	for key: String in driven:
		var data: Dictionary = driven[key]
		if not key.begins_with("scroll_") or key == "scroll_elevator_chains":
			continue
		var material := _own_material(StringName(data["component_id"]), key)
		if material == null:
			continue
		var motor := DISTRIBUTOR_MOTOR
		if key.begins_with("scroll_accelerator"):
			motor = ACCELERATOR_MOTOR
		elif key.begins_with("scroll_table"):
			motor = TABLE_MOTOR
		elif key.begins_with("scroll_sweep"):
			motor = SWEEP_MOTOR
		elif key.begins_with("scroll_transport") or key == "scroll_distributor_transport_drive":
			motor = ELEVATOR
		_scrolls.append({"material": material, "key": key, "u_per_metre": float(data.get("u_per_metre", 10.0)), "status_of": motor, "advance": 0.0})


## Chain advance back to rest (a new lane, a load): the shovels at home, EC not pulsed.
func reset() -> void:
	chain_tension = 2
	chain_wear = 0.0
	_set_chain_visible()
	_ratio = 1.0
	feed_clutch.reset()
	belt_speed = PinDeck.PATH_SPEED
	chain_speed = 0.0
	motor_rpm = 0.0
	torque_nm = 0.0
	slip = 0.0
	if physics != null:
		physics.restore(Vector2.ZERO)
	advance = 0.0
	_update_payloads()
	_in_window = _window_has(0.0)
	_pose_chain()
	sync_from_core()


## Re-reads the core's EJ item 1 condition (the flipped shovel).
func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	_set_flipped(str(lane.machine(_number).store.get_field(SHOVEL, ComponentStore.FIELD_MECHANICAL)) == "binding")


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if id == SHOVEL and field == ComponentStore.FIELD_MECHANICAL:
		_set_flipped(str(value) == "binding")


## True when the chain's scroll material was found and made this machine's own (it scrolls).
func has_chain_scroll() -> bool:
	return _chain_material != null


## The number of machine-local belt, band and chain scrolls in addition to the elevator.
func belt_scroll_count() -> int:
	return _scrolls.size()


## The rebuilt belt meshes are UV-mapped in metres around the pulleys.
## Keep the existing drive, lane ownership and component picking IDs.
func fit_belt(node: MeshInstance3D, mesh: ArrayMesh, shader: Shader) -> ShaderMaterial:
	var original := node.get_active_material(0)
	var finish := ShaderMaterial.new()
	finish.shader = shader
	finish.set_shader_parameter(&"grain_map", preload("res://shaders/belt_grain.tres"))
	finish.resource_name = original.resource_name
	for drive: Dictionary in _scrolls:
		if drive.material == original:
			drive.material = finish
			break
	mesh.surface_set_material(0, finish)
	node.mesh = mesh
	node.set_surface_override_material(0, null)
	return finish


## Whether the transmission permits travel. Actual speed can still be zero during take-up.
func is_turning() -> bool:
	if _view != null and _view.deck != null and _view.shark != null and _view.shark.pinched():
		# Once the cam starts tipping, a loose pin can roll off even
		# with the chain stopped. Hold a loaded pan at the cam entry
		# until the pinched guide clears. Empty pans can continue.
		if loaded_at_cam():
			return false
	return chain_wear < 1.0 and chain_tension > 0 and _status(ELEVATOR) == "running"


func loaded_at_cam() -> bool:
	var stop_at := _view.deck._tip_at - PinDeck.ShovelLoad.CAM_LENGTH
	for entry: Dictionary in _view.deck._on_path.values():
		if entry.tray > 0 and entry.get("lift_s", 0.0) >= stop_at:
			return true
	return false


## The shovel within 6 mm of this point of the chain, or null.
func flight_at(s: float) -> Flight:
	for i: int in _flights.size():
		if absf(shovel_s(i + 1) - s) < 0.006:
			return _flights[i]
	return null


## True while one of the shovels touches this pin.
func touches(pin: Pin) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		var shovel := state.get_contact_collider_object(i) as Flight
		if shovel != null and _flights.has(shovel):
			return true
	return false


## Sets the nearest shovel to this point of the chain, for an exercise that
## starts with a wedged pin. The pin appears in the same instant. Without a
## load on the shovels: weigh them again, the last reading is from the game
## before the restart. No EC pulse comes from it.
func stand_at(s: float) -> void:
	_update_payloads()
	if _flights.is_empty() or _pan_load_kg > 0.0:
		return
	var step := fposmod(s - shovel_s(1), _pitch)
	advance = fposmod(advance + step - (_pitch if step > _pitch * 0.5 and advance >= _pitch else 0.0), _length * TOOTH_PERIOD)
	_in_window = _window_has(advance)
	_pose_chain()


## The chain advance at which shovel `index` (1..14) is at s (metres).
func shovel_s(index: int) -> float:
	if index < 1 or index > _shovels.size():
		return 0.0
	return fposmod(float(_shovels[index - 1]["rest_s"]) + advance, _length)


## Continue across the zero of the loop as the shovel scoops from
## below the sheet. Keep the rest of the chain in normal path units.
func pickup_travel(index: int) -> float:
	var travel := shovel_s(index)
	return travel - _length if travel > _length - _pitch else travel


## Service tools can inspect an approaching shovel as it rounds the lower
## gear. A tray on that bend is not yet at the loading station.
func empty_tray(used: Dictionary, approaching := false) -> int:
	if physics != null:
		var mask := 0
		for occupied: int in used:
			mask |= 1 << (occupied - 1)
		var tray: int = physics.pickup(advance, mask)
		return tray if approaching or shovel_s(tray) <= 0.045 else 0
	for index: int in range(1, _shovels.size() + 1):
		var s := pickup_travel(index) if approaching else shovel_s(index)
		if not used.has(index) and s >= -0.165 and s <= 0.045 and _shovels[index - 1].node != flipped_shovel:
			return index
	return 0


func pin_center(s: float) -> Vector3:
	if physics != null:
		return physics.seat(s, MachinePairAssembly.center(_number - 1))
	var at := path_point(s)
	var angle := deg_to_rad(attitude(s))
	var tip := clampf(angle / 0.7, 0.0, 1.0) if fposmod(s, _length) > _length - 0.12 else 0.0
	var offset := Basis(Vector3.RIGHT, angle) * Vector3(0, 0.068 - 0.003 * tip, 0.060 - 0.014 * tip)
	return Vector3(MachinePairAssembly.center(_number - 1), at.y, -at.x) + offset


## Moves the chain by `metres`: the shovels follow, EC pulses on each window entry. Private: only
## on_game_time calls it, and only while the core says the elevator turns, so every pulse is sent
## on the game clock (tests step the chain with LaneController.advance_clock).
func _move(metres: float) -> void:
	if metres <= 0.0:
		return
	if physics != null:
		var count: int = physics.crossings(advance, advance + metres)
		advance += metres
		_in_window = physics.contact(advance)
		_pose_chain(false)
		for i: int in count:
			_send_pulse()
		return
	var remaining: float = metres
	# Small steps so a window is never jumped over.
	while remaining > 0.0:
		var part: float = minf(remaining, (_ec_window.y - _ec_window.x) * 0.5)
		advance += part
		remaining -= part
		var inside: bool = _window_has(advance)
		if inside and not _in_window:
			_send_pulse()
		_in_window = inside
	_pose_chain(false)


## The mechanic turns the stopped elevator back by hand, as GS-X OM p.38
## step 4 does for a flipped shovel. The shovel comes off the pin it
## clamps. The EC contact follows, and an unpowered machine counts nothing.
func turn_back(metres: float) -> void:
	if is_turning():
		return
	advance = fposmod(advance - metres, _length * TOOTH_PERIOD)
	_in_window = _window_has(advance)
	_pose_chain(false)


func _send_pulse() -> void:
	pulses_sent += 1
	if _number == 1:
		EventBus.elevator_pulsed.emit()
	else:
		_lane.machine_input(_number, &"elevator_pulsed")


## Attaches to the scene's LaneController as the playable lane's EC source (once it exists; a new
## controller replaces a freed one).
func _physics_process(delta: float) -> void:
	# Measure extension once per solve. The game clock may emit
	# several slices before the physics server advances the steel.
	deflection = 0.0
	obstruction_m = 0.0
	held_flight = null
	for i: int in _flights.size():
		var s := shovel_s(i + 1)
		if s < _length * 0.5 - PI * _radius:
			deflection = maxf(deflection, _flights[i].extension())
			continue
		# Over the top, on the way down and around the foot a shovel carries
		# nothing. Only a body in its way holds it back, and the same strands
		# feel it. The last eighth of a turn already belongs to the pickup.
		if s > _length - PI * _radius * 0.25:
			continue
		var lag := _flights[i].lag(_travel(s))
		if lag > obstruction_m:
			obstruction_m = lag
			held_flight = _flights[i] if Flight.clutch_slip(lag) > STALLED else null
	var preload_fraction := feed_clutch.takeup()
	for i: int in _flights.size():
		_flights[i].preload_fraction = preload_fraction
		_flights[i].step(shovel_s(i + 1), delta, _shovels[i].node == flipped_shovel)
	if _links != null:
		_links.sync_highlights()
	if _view == null or (_lane != null and is_instance_valid(_lane)):
		return
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	_lane = lane
	lane.attach_ec_chain(_number - 1, self)


func _exit_tree() -> void:
	if is_instance_valid(_lane) and _lane.ec_chain(_number - 1) == self:
		_lane.detach_ec_chain(_number - 1)
	_lane = null


## In continuous-distribution mode the distributor and its belt drive
## the transport and elevator. The demand is estimated from pins in transit
## and a slipping belt if the shovels cannot turn. Only an actual loss of
## drive is reported. The EC watchdog still judges the resulting motion.
func _distributor_duty(seconds: float) -> void:
	var motor := _view.driver.distributor_condition
	var sim := _lane.machine(_number)
	var powered := sim.sensors.distributor_energized and motor.available(false) and not motor.constrained()
	var running := is_turning()
	if physics != null:
		var mass := _view.deck.carried_mass() if _view.deck != null else 0.0
		# The native motor model already includes the chain torque at
		# normal reduction. Reflect the extra work of the faster lift.
		mass += _pan_load_kg * (feed_clutch.ratio - 1.0)
		var driven := powered and (motor.locked() or motor.uncoupled() or _status(DISTRIBUTOR_MOTOR) == "running")
		var step: Vector4 = physics.drive(seconds, driven, motor.locked(), not motor.uncoupled(),
			not running and chain_wear < 1.0, mass, motor.wear, motor.extra_slip(), motor.belt_drag(), chain_tension)
		motor_rpm = step.y * 1800.0
		torque_nm = step.x * 0.5 * 745.7 * 0.78 / (PI * 60.0)
		slip = step.z
		_ratio = step.w
		if driven:
			motor.load_step(seconds, step.x, step.y, step.z, false)
		else:
			motor.rest(seconds)
	elif not powered:
		motor.rest(seconds)
	elif motor.locked():
		motor.load_step(seconds, 1.0, 0.0, 0.0, false)
	elif motor.uncoupled():
		motor.load_step(seconds, 0.05, 0.99, 1.0, false)
	elif _status(DISTRIBUTOR_MOTOR) != "running":
		motor.rest(seconds)
	else:
		var pins := mini(_view.deck.pins_on_path(), 10) if _view.deck != null else 0
		var torque := 0.46 + 0.025 * pins + 0.24 * motor.wear if running else 0.95
		slip = motor.wear * 0.15 if running else 0.35
		_ratio = 1.0 - slip - motor.extra_slip()
		motor.load_step(seconds, torque + motor.belt_drag(), 0.97 if running else 0.5, slip + motor.extra_slip(), false)
	if running:
		# Excess preload fatigues the virtual chain. A normal chain uses
		# a long reference lifetime. Only an individual replacement resets it.
		var wear_rate := 1.0 / 360000.0 if chain_tension != 3 else 1.0 / 14400.0
		chain_wear = minf(1.0, chain_wear + wear_rate * motor.aging * seconds * _ratio)
	report_drive_state()


func drive_ratio() -> float:
	return _ratio


func report_drive_state() -> void:
	var motor := _view.driver.distributor_condition
	var stopped := not motor.available(false) or motor.locked() or motor.constrained() or motor.uncoupled()
	if _lane.machine(_number).sensors.distributor_stopped != stopped:
		_lane.machine_input(_number, &"motion_blocked", {
			"component_id": DISTRIBUTOR_MOTOR, "blocker_id": &"", "distributor_stopped": stopped})


## A pin braced beneath the cushion can fold the pan or compress the
## axle bush straight down. Only contact below the deck loads the lever.
func comb_force() -> float:
	var load := 0.0
	for pan: Flight in _flights:
		if pan.global_position.y >= 0.0 or pan.get_contact_count() == 0:
			continue
		# The overtravel lever sits above the lower sprocket. Below it,
		# only a folded shovel reaches the linkage.
		var overtravel := pan.global_position.y > -0.23 and pan.extension() >= Flight.TRIP_STRETCH_M
		if pan.rotation.x > 0.5 or overtravel:
			load = maxf(load, pan.traction)
	return load


## Measured load goes onto both strands. Include the short interval
## during which a second pin can bear on the same flight.
func _update_payloads() -> void:
	_pan_load_kg = 0.0
	if physics != null:
		_payloads.fill(0.0)
	if _view != null and _view.deck != null:
		for pin: Pin in _view.deck._on_path:
			var load: Dictionary = _view.deck._on_path[pin]
			if load.tray > 0 and load.has("lift_s"):
				_pan_load_kg += pin.mass
				if physics != null:
					_payloads[load.tray - 1] += pin.mass
	if physics != null:
		physics.set_payloads(advance, _payloads, chain_tension if chain_wear < 1.0 else 0)


## Game time passed (LaneController.game_time_passed): the chain moves while the core says the
## elevator turns, the belts while their motors run.
func on_game_time(seconds: float) -> void:
	if _view == null and _number == 1:
		return
	_update_payloads()
	if _view != null and _view.deck != null and is_turning():
		var feed := _view.deck.belts
		feed_clutch.step(seconds, 0.0 if feed.ball_at_cushion() else feed.motor.supported_n, _pan_load_kg)
	if _view != null and _view.driver.model_duty and _lane != null:
		_distributor_duty(seconds)
	else:
		_ratio = 1.0
		motor_rpm = 1800.0 if _status(DISTRIBUTOR_MOTOR) == "running" else 0.0
	belt_speed = PinDeck.PATH_SPEED * _ratio if motor_rpm > 0.0 else 0.0
	var traction := 1.0 - Flight.clutch_slip(maxf(deflection, obstruction_m))
	var ratio := _ratio * traction * feed_clutch.ratio if is_turning() else 0.0
	var distance: float
	if physics != null:
		distance = physics.chain_travel(seconds, ratio, chain_tension)
	else:
		distance = _pitch / PULSE_INTERVAL_S * seconds * ratio * (0.34 if chain_tension == 1 else 1.0)
	chain_speed = distance / seconds if seconds > 0.0 else 0.0
	_move(distance)
	var moving: Dictionary = {}
	for scroll: Dictionary in _scrolls:
		var motor: StringName = scroll["status_of"]
		if not moving.has(motor):
			moving[motor] = _status(motor) == "running"
		# Power can be cut while the pit shaft still has momentum.
		# The splice stays on the sheet through the last turn.
		var sheet: bool = scroll.key == "scroll_transport_band" and _view != null and _view.deck != null
		if moving[motor] or sheet:
			var speed := BELT_SPEED_M_S
			if sheet:
				speed = _view.deck.belts.band_speed(0.0)
			elif motor == ELEVATOR:
				speed = BallReturn.BAND_M_S * _ratio
			elif motor == DISTRIBUTOR_MOTOR:
				speed = belt_speed
				if scroll.key == "scroll_distributor_belt" and _view != null and _view.deck != null:
					speed = _view.deck.belts.scroll_speed(speed)
			elif motor == ACCELERATOR_MOTOR and _lane != null:
				speed = _lane.machine_pair(_number).link.belt_speed
			scroll["advance"] = float(scroll["advance"]) + speed * seconds
			if scroll.material is ShaderMaterial:
				scroll.material.set_shader_parameter(&"advance_m", scroll.advance)
			else:
				(scroll["material"] as BaseMaterial3D).uv1_offset.x = fposmod(float(scroll["advance"]) * float(scroll["u_per_metre"]), 1.0)


## Chain travel since the last EC pulse (the last entry into the EC window), in milliseconds at
## the chain's speed (one pitch per PULSE_INTERVAL_S): the lane's EC phase in a save.
func ec_phase_ms() -> int:
	var period_ms: int = roundi(PULSE_INTERVAL_S * 1000.0)
	var travelled: float = fposmod(advance - _ec_window.x, _pitch) / _pitch * float(period_ms)
	return clampi(floori(travelled + 0.001), 0, period_ms - 1)


## A load: the chain put back at the saved EC phase (ec_phase_ms) after the lane reset.
func restore_ec_phase_ms(ms: int) -> void:
	var period_ms: float = PULSE_INTERVAL_S * 1000.0
	advance = fposmod(_ec_window.x + float(ms) / period_ms * _pitch, _pitch)
	_in_window = _window_has(advance)
	_pose_chain()


func _status(id: StringName) -> String:
	var lane: LaneController = _lane if is_instance_valid(_lane) else LaneController.find(get_tree())
	if lane == null:
		return ""
	if id == SWEEP_MOTOR or id == TABLE_MOTOR:
		if _view == null or _view.driver.paused or _view.driver.shaft.rpm <= 0.0:
			return "stopped"
		if id == SWEEP_MOTOR:
			return "running" if _view.driver.is_active(&"sweep.assembly", &"sweep_once") else "stopped"
		for action: StringName in PinsetterView.TABLE_STROKES:
			if _view.driver.is_active(PinsetterView.TABLE, action):
				return "running"
		return "stopped"
	if id == ACCELERATOR_MOTOR and lane.machine_pair(_number).link.blocked():
		return "stopped"
	return str(lane.machine(_number).store.get_field(id, ComponentStore.FIELD_OPERATIONAL_STATUS))


func _window_has(value: float) -> bool:
	if physics != null:
		return physics.contact(value)
	var phase: float = fposmod(value, _pitch)
	return phase >= _ec_window.x and phase <= _ec_window.y


func mount_flights(parent: Node3D) -> void:
	var record: Dictionary = ComponentRegistry.build_record(PinsetterView.ASSET).paths[PATH_ID]
	for entry: Dictionary in _shovels:
		var tray := Flight.new()
		parent.add_child(tray)
		tray.mount(self, entry, float(record.shovel_cam.s_centre_line_m) + DROP_M, float(record.ejector.s_m) + DROP_M)
		_flights.append(tray)
		# The view ray tests the drawn pans where they are now. Any of them selects the
		# shovels as one part, as the EJ procedure does.
		var pan: MeshInstance3D = entry.node
		pan.add_to_group(ComponentRegistry.PICK_MESH_GROUP)
		pan.set_meta(ComponentRegistry.META_PICK_AS, String(_view.part_id(SHOVEL)))
	# The registry's pick collider for the shovels is one body in the imported pose.
	var group := _view._rig_node(SHOVEL)
	var standing: Node = group.get_node_or_null(ComponentRegistry.PICK_BODY_NAME) if group != null else null
	if standing != null:
		standing.add_to_group(ComponentRegistry.LEFT_BEHIND_GROUP)
	# Place the bearings on the installed chain before the first solve.
	_pose_chain()


func _pose_chain(initializing := true) -> void:
	if _links != null and physics != null:
		_links.pose(physics, advance)
	for i: int in _shovels.size():
		var entry: Dictionary = _shovels[i]
		var node: Node3D = entry["node"]
		if node == flipped_shovel:
			continue
		if not initializing and i < _flights.size():
			if physics != null:
				_flights[i].drive_axle(physics.axle(i, advance))
			else:
				var at := path_point(shovel_s(i + 1))
				_flights[i].drive_axle(Vector3(entry.rest.origin.x, at.y, -at.x))
			continue
		var pose: Transform3D = physics.flight_pose(i, advance) if physics != null else _shovel_transform(entry, shovel_s(i + 1))
		if i < _flights.size():
			_flights[i].initialize(pose)
		else:
			node.global_transform = pose
	if _chain_material != null:
		_chain_material.uv1_offset.x = fposmod(advance * _u_per_metre, 1.0)


func _shovel_transform(entry: Dictionary, s: float) -> Transform3D:
	var rest: Transform3D = entry["rest"]
	var at: Vector2 = path_point(s)
	var from: Vector2 = path_point(float(entry["rest_s"]))
	# Blender (y, z) arrives in Godot as (z, -y) (ASSET_CONTRACT section 2).
	var delta: Vector3 = Vector3(0.0, at.y - from.y - DROP_M, -(at.x - from.x))
	var angle: float = deg_to_rad(attitude(s) - float(entry["rest_angle"]))
	return Transform3D(Basis(Vector3.RIGHT, angle) * rest.basis, rest.origin + delta)


## The pitch line point at s (Blender y, z), from the build record's segments.
func path_point(s_value: float) -> Vector2:
	if physics != null:
		return physics.path(s_value)
	var s: float = fposmod(s_value, _length)
	for segment_value: Variant in _segments:
		var segment: Dictionary = segment_value
		var s_from: float = float(segment.get("s_from", 0.0))
		var s_to: float = float(segment.get("s_to", 0.0))
		if s < s_from or s > s_to:
			continue
		var name_id: String = str(segment.get("name", ""))
		var a: float = (s - s_from) / _radius
		match name_id:
			"lifting_run":
				return Vector2(float(segment["y"]), float(segment["z_from"]) - DROP_M + (s - s_from))
			"top_gear":
				return Vector2(_upper_centre.x - _radius * cos(a), _upper_centre.y + _radius * sin(a))
			"return_run":
				return Vector2(float(segment["y"]), float(segment["z_from"]) - DROP_M - (s - s_from))
			"lower_gear":
				return Vector2(_lower_centre.x + _radius * cos(a), _lower_centre.y - _radius * sin(a))
	return Vector2(_lower_centre.x - _radius, _lower_centre.y)


## Direction of the chain at s.
func _travel(s: float) -> Vector3:
	var step := path_point(s + 0.0005) - path_point(s - 0.0005)
	return Vector3(0.0, step.y, -step.x).normalized()


## Reference angle for initial placements and calibration. The working
## angle comes from the loaded hinge in ElevatorFlight.
func attitude(s_value: float) -> float:
	if physics != null:
		return physics.attitude(s_value)
	if _attitude_keys.is_empty():
		return 0.0
	var s: float = fposmod(s_value, _length)
	for i: int in range(1, _attitude_keys.size()):
		var a: Vector2 = _attitude_keys[i - 1]
		var b: Vector2 = _attitude_keys[i]
		if s <= b.x:
			return lerpf(a.y, b.y, 0.0 if b.x - a.x <= 0.0 else (s - a.x) / (b.x - a.x))
	return _attitude_keys[_attitude_keys.size() - 1].y


## Wedge the lowest shovel on the straight return run, just above the lower gear.
func _set_flipped(on: bool) -> void:
	if on == (flipped_shovel != null):
		return
	if _flip_handle != null and is_instance_valid(_flip_handle):
		_flip_handle.queue_free()
	_flip_handle = null
	if not on:
		flipped_shovel = null
		_pose_chain()
		return
	# The last full shovel pitch before the lower wrap contains one axle.
	var flip_at := _length - PI * _radius - 0.5 * _pitch
	var best: Dictionary = {}
	var best_gap: float = INF
	for entry: Dictionary in _shovels:
		var gap: float = absf(fposmod(float(entry["rest_s"]) + advance, _length) - flip_at)
		if gap < best_gap:
			best_gap = gap
			best = entry
	if best.is_empty():
		return
	flipped_shovel = best["node"]
	var s: float = fposmod(float(best["rest_s"]) + advance, _length)
	var xform: Transform3D = _shovel_transform(best, s)
	if physics != null:
		xform = physics.flight_pose(_shovels.find(best), advance)
	flipped_shovel.global_transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(FLIP_DEG)) * xform.basis, xform.origin)
	if not _flights.is_empty():
		_flights[_shovels.find(best)].initialize(flipped_shovel.global_transform)
	var box: AABB = _local_mesh_bounds(flipped_shovel)
	# Grown past the shovel's own collider so the ray meets the handle first.
	_flip_handle = StuckObject.work_handle(_view.part_id(SHOVEL), &"adjust", box.grow(0.04))
	flipped_shovel.add_child(_flip_handle)


static func _local_mesh_bounds(root: Node3D) -> AABB:
	var have: bool = false
	var box: AABB = AABB()
	var inverse: Transform3D = root.global_transform.affine_inverse()
	for child: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = child as MeshInstance3D
		if mesh.mesh == null:
			continue
		var part: AABB = (inverse * mesh.global_transform) * mesh.get_aabb()
		box = part if not have else box.merge(part)
		have = true
	return box


## Each lane scrolls a private material only while the corresponding motor turns.
func _own_material(component_id: StringName, material_name: String) -> BaseMaterial3D:
	var found: BaseMaterial3D = null
	var meshes: Array[MeshInstance3D] = []
	if _number == 1:
		meshes = ComponentRegistry.meshes_of(component_id)
	else:
		var node: Node3D = _parts.get(component_id)
		if node == null:
			return null
		if node is MeshInstance3D:
			meshes.append(node)
		for child: Node in node.get_children():
			if child is MeshInstance3D and String(child.name).contains("__mesh_"):
				meshes.append(child)
	for mesh: MeshInstance3D in meshes:
		if mesh.mesh == null:
			continue
		for surface: int in mesh.mesh.get_surface_count():
			var material: Material = mesh.get_active_material(surface)
			if material is BaseMaterial3D and (material.resource_name == material_name or material.resource_name.begins_with(material_name)):
				if found == null:
					found = (material as BaseMaterial3D).duplicate() as BaseMaterial3D
				mesh.set_surface_override_material(surface, found)
	return found


## Physical EC window at this instant, independent of its wire.
func at_switch() -> bool:
	return _in_window


## The original save stored only a pitch fraction in milliseconds. Keep
## that projection for older readers, but retain the individual flight
## identity and rotor state in new checkpoints.
func capture() -> Dictionary:
	var state: Vector2 = physics.state() if physics != null else Vector2.ZERO
	return {"advance": fposmod(advance, _length), "omega": state.x, "slack": state.y,
		"clutch": feed_clutch.capture(),
		"turns": floori(advance / _length) % TOOTH_PERIOD, "tension": chain_tension, "wear": chain_wear}


static func valid_checkpoint(record: Variant) -> bool:
	if not record is Dictionary:
		return false
	if record.is_empty():
		return true
	const LIMIT := {"advance": FALLBACK_LENGTH_M, "omega": 190.0, "slack": 0.019, "tension": 3, "wear": 1.0}
	for key: String in LIMIT:
		var n: Variant = record.get(key)
		if not (n is float or n is int) or not is_finite(n) or n < 0 or n > LIMIT[key]:
			return false
	var turns: Variant = record.get("turns", 0)
	if not (turns is float or turns is int) or not is_finite(turns) or turns < 0 or turns >= TOOTH_PERIOD or turns != int(turns):
		return false
	if record.has("clutch") and not FeedClutch.valid(record.clutch):
		return false
	var fields := LIMIT.size() + int(record.has("turns")) + int(record.has("clutch"))
	return record.size() == fields and record.tension == int(record.tension)


func restore_checkpoint(record: Dictionary) -> void:
	feed_clutch.reset()
	if record.is_empty():
		return
	if record.has("clutch"):
		feed_clutch.restore(record.clutch)
	chain_tension = int(record.tension)
	chain_wear = record.wear
	_set_chain_visible()
	if physics != null:
		physics.restore(Vector2(record.omega, record.slack))
		motor_rpm = record.omega * 30.0 / PI
	advance = record.advance + record.get("turns", 0) * _length
	_update_payloads()
	_in_window = _window_has(advance)
	# Re-select the actual flight at the restored return-side pocket.
	_set_flipped(false)
	_pose_chain()
	sync_from_core()


func _set_chain_visible() -> void:
	var chain := _view._rig_node(&"elevator.chain")
	if chain != null:
		chain.visible = chain_tension != 0
		for shape: CollisionShape3D in chain.find_children("*", "CollisionShape3D", true, false):
			shape.disabled = chain_tension == 0


func chain_actions() -> Dictionary:
	if chain_tension == 0:
		return {"refit_chain": "Refit original chains", "new_chain": "Fit new chains"}
	var actions := {"remove_chain": "Remove chain pair"}
	if chain_wear < 1.0:
		actions.index_chain = "Turn back one link"
		if chain_tension < 3:
			actions.raise_chain = "Increase tension"
		if chain_tension > 1:
			actions.lower_chain = "Reduce tension"
	return actions


func inspect_chain() -> String:
	var names := ["Removed", "Slack", "Normal", "Tight"]
	var condition := "Separated" if chain_wear >= 1.0 else "Wear %.1f%%" % (chain_wear * 100.0)
	return "%s  ·  %s  ·  Roller %s EC" % [names[chain_tension], condition, "at" if at_switch() else "clear of"]


func service_chain(action: String) -> String:
	# FieldStation also checks diagnosis mode, physical reach and selection.
	if not _lane.machine(_number).safety.is_isolated() or not chain_actions().has(action):
		return "Stop the selected virtual lane and inspect the lift."
	if _view.rear_guard.place != ElevatorRearGuard.Place.LOOSE:
		return "Remove the rear guard and set it aside first."
	if _view.deck.elevator_contact.blocking_body() != null or flipped_shovel != null:
		return "The elevator resists movement. Clear the obstruction."
	if action in ["index_chain", "remove_chain"]:
		for load: Dictionary in _view.deck._on_path.values():
			if load.tray > 0:
				return "A shovel is loaded. Remove its pin first."
	match action:
		"remove_chain":
			chain_tension = 0
		"new_chain":
			chain_wear = 0.0
			chain_tension = 1
		"refit_chain":
			chain_tension = 1
		"lower_chain":
			chain_tension -= 1
		"raise_chain":
			chain_tension += 1
		"index_chain":
			# A stopped hand movement can close the EC contact on the
			# ohmmeter, but it cannot verify an energized test.
			advance = fposmod(advance - _link_pitch, _length * TOOTH_PERIOD)
			_in_window = _window_has(advance)
			_pose_chain()
	_set_chain_visible()
	_update_payloads()
	return ""
