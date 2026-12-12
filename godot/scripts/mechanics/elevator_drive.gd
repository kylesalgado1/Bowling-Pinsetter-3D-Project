class_name ElevatorDrive
extends Node
## The pin elevator in motion and the EC switch it pulses (GS-TS-47-902739-000 p.6-12, EJ:
## "Elevator shovels not rotating properly. "EC" switch on elevator not being pulsed by a pin shovel
## at least once every 6 seconds"). Owned by PinsetterView.
##
## - What turns is the core's: the elevator moves only while LaneController.physical_field says
##   elevator.assembly operational_status is "running" (SensorModel.DRIVE_RULES: the distributor
##   motor runs and nothing jams or slips). When the core says stopped or failed the chain and the
##   shovels stop where they are. Nothing here decides a code.
## - The motion is the build record's path elevator.chain (assets/README.md "Elevator"): one number,
##   the chain advance since rest. Shovel k sits at s = path_rest_s_m + advance (mod length_m) on the
##   pitch line, turned about X by attitude(s) - path_rest_angle_deg; the chain's scroll material
##   moves by advance * u_per_metre.
## - EC: every shovel's left track wheel touches the EC switch leaf once per pitch of chain travel,
##   while advance mod pitch_m is inside ec_switch.advance_window_mod_pitch_m. Entering that window
##   is one elevator_pulsed (docs/EVENTS.md) from the real motion: a stopped elevator sends none,
##   so the core's 6 s watchdog runs out. This chain is the playable lane's one source of EC pulses:
##   it attaches itself to the LaneController (attach_ec_chain), whose chain-travel model then
##   stands down for that lane.
## - Time: the chain moves on LaneController.game_time_passed, the game time the core's clock is
##   sent, never on its own frame delta, so the chain and the core's 6 s EJ watchdog stay on one
##   clock (a stopped game clock stops the chain; LaneController.advance_clock moves it). A save
##   keeps the chain's EC phase (ec_phase_ms) and a load puts it back (restore_ec_phase_ms).
## - Speed: "The EC switch is actuated about every 2.5 seconds" (bb_osm_47_902735_000 p.1-10, read
##   with the build record's ec_switch note), so the chain moves one pitch (0.254 m) per 2.5 s.
## - EJ item 1 (shovel_wedged: elevator.shovel mechanical_condition "binding"): one shovel at the
##   bottom of the return run, just above the lower gear, is shown flipped up and wedged. Where:
##   GS-X OM p.38 step 3c, "Check at the bottom of the elevator for a shovel that has flipped over"
##   (FLIP_AT_S). Its attitude (FLIP_DEG) is gameplay_assumption. Its tray carries a work handle: grabbing it is "adjust" on
##   elevator.shovel (EJ.json step free_flipped_shovel), decided by the core. Once the core says
##   "ok" it drops back to its place on the chain. GS-X OM p.38 step 4 also says to "manually rotate
##   the elevator in the reverse direction" to bring the flipped shovel where it can be turned back:
##   the core has no such step (only adjust on elevator.shovel), so turning the elevator by hand is
##   not modelled (listed as undone).
## - The distributor belt and the accelerator's flat belt scroll while their motors run (the core's
##   distributor.motor / ball_accelerator.motor operational_status); their speeds are
##   gameplay_assumption (TODO(UNVERIFIED): no belt speed is printed).

## The path's own numbers (build record paths["elevator.chain"]) with the printed fallbacks.
const PATH_ID: String = "elevator.chain"
const PULSE_INTERVAL_S: float = 2.5
const FALLBACK_LENGTH_M: float = 3.556
const FALLBACK_PITCH_M: float = 0.254
const FALLBACK_EC_WINDOW: Vector2 = Vector2(0.1137, 0.1403)
const ELEVATOR: StringName = &"elevator.assembly"
const SHOVEL: StringName = &"elevator.shovel"
const DISTRIBUTOR_MOTOR: StringName = &"distributor.motor"
const ACCELERATOR_MOTOR: StringName = &"ball_accelerator.motor"
## EJ item 1: where the flipped shovel is shown (s, metres) and its attitude. The shovel nearest
## FLIP_AT_S is at the bottom of the return run (s 1.778 .. 3.380 runs from the top gear down to the
## lower gear; with 14 shovels at 0.254 m pitch the nearest is between s 3.12 and 3.38, 0 to 0.26 m
## above the lower gear): OM p.38 step 3c, the bottom of the elevator. FLIP_DEG (degrees about X
## from the hanging attitude) is gameplay_assumption: tray swung up and back against the return
## run, where the mechanic sees it from behind with the rear guard off.
const FLIP_AT_S: float = 3.25
const FLIP_DEG: float = -150.0
## Belt speeds (gameplay_assumption, see the header).
const BELT_SPEED_M_S: float = 0.6

## Chain travel since rest (metres) and the pulses sent.
var advance: float = 0.0
var pulses_sent: int = 0
## The shovel shown flipped (EJ item 1), or null.
var flipped_shovel: Node3D = null

var _view: PinsetterView = null
var _length: float = FALLBACK_LENGTH_M
var _pitch: float = FALLBACK_PITCH_M
var _ec_window: Vector2 = FALLBACK_EC_WINDOW
var _segments: Array = []
var _upper_centre: Vector2 = Vector2(20.27852, 1.37)
var _lower_centre: Vector2 = Vector2(20.27852, -0.23207)
var _radius: float = 0.056
var _attitude_keys: Array[Vector2] = []
## [{"node", "rest": Transform3D (global), "rest_s", "rest_angle"}]
var _shovels: Array = []
var _u_per_metre: float = 31.49606
## [{"material": BaseMaterial3D, "u_per_metre", "status_of", "advance"}]
var _scrolls: Array = []
var _chain_material: BaseMaterial3D = null
var _in_window: bool = false
var _flip_handle: StaticBody3D = null
## The LaneController this chain pulses EC for (attached), or null.
var _lane: LaneController = null


func setup(view: PinsetterView) -> void:
	_view = view
	var record: Dictionary = (ComponentRegistry.build_record(PinsetterView.ASSET).get("paths", {}) as Dictionary).get(PATH_ID, {})
	_length = float(record.get("length_m", FALLBACK_LENGTH_M))
	_pitch = float(record.get("pitch_m", FALLBACK_PITCH_M))
	var ec: Dictionary = record.get("ec_switch", {})
	var window: Array = ec.get("advance_window_mod_pitch_m", [FALLBACK_EC_WINDOW.x, FALLBACK_EC_WINDOW.y])
	_ec_window = Vector2(float(window[0]), float(window[1]))
	_segments = record.get("segments", [])
	var upper: Array = (record.get("upper_gear", {}) as Dictionary).get("centre", [0.0, _upper_centre.x, _upper_centre.y])
	var lower: Array = (record.get("lower_gear", {}) as Dictionary).get("centre", [0.0, _lower_centre.x, _lower_centre.y])
	_upper_centre = Vector2(float(upper[1]), float(upper[2]))
	_lower_centre = Vector2(float(lower[1]), float(lower[2]))
	_radius = float((record.get("upper_gear", {}) as Dictionary).get("pitch_radius_m", _radius))
	for key: Variant in (record.get("attitude", {}) as Dictionary).get("keys", []):
		_attitude_keys.append(Vector2(float((key as Array)[0]), float((key as Array)[1])))
	for index: int in range(1, int(record.get("shovels", 14)) + 1):
		var id: StringName = StringName("elevator.shovel.%02d" % index)
		var node: Node3D = ComponentRegistry.node_of(id)
		if node == null:
			continue
		var pivot: Dictionary = ComponentRegistry.pivot_of(id)
		_shovels.append({"node": node, "rest": node.global_transform, "rest_s": float(pivot.get("path_rest_s_m", 0.0)), "rest_angle": float(pivot.get("path_rest_angle_deg", 0.0))})
	var driven: Dictionary = ComponentRegistry.build_record(PinsetterView.ASSET).get("driven_materials", {})
	var chain_entry: Dictionary = driven.get("scroll_elevator_chains", {})
	_u_per_metre = float(chain_entry.get("u_per_metre", _u_per_metre))
	_chain_material = _own_material(&"elevator.chain", "scroll_elevator_chains")
	for entry: Array in [["scroll_distributor_belt", &"distributor.belt", DISTRIBUTOR_MOTOR], ["scroll_accelerator_flat_belt", &"ball_accelerator.flat_belt", ACCELERATOR_MOTOR]]:
		var material: BaseMaterial3D = _own_material(entry[1] as StringName, str(entry[0]))
		if material != null:
			_scrolls.append({"material": material, "u_per_metre": float((driven.get(str(entry[0]), {}) as Dictionary).get("u_per_metre", 10.0)), "status_of": entry[2], "advance": 0.0})


## Chain advance back to rest (a new lane, a load): the shovels at home, EC not pulsed.
func reset() -> void:
	advance = 0.0
	_in_window = _window_has(0.0)
	_pose_chain()
	sync_from_core()


## Re-reads the core's EJ item 1 condition (the flipped shovel).
func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	_set_flipped(str(lane.physical_field(SHOVEL, ComponentStore.FIELD_MECHANICAL)) == "binding")


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if id == SHOVEL and field == ComponentStore.FIELD_MECHANICAL:
		_set_flipped(str(value) == "binding")


## True when the chain's scroll material was found and made this machine's own (it scrolls).
func has_chain_scroll() -> bool:
	return _chain_material != null


## The number of belt scroll materials driven (distributor belt, accelerator flat belt).
func belt_scroll_count() -> int:
	return _scrolls.size()


## True while the core says the elevator turns.
func is_turning() -> bool:
	return _status(ELEVATOR) == "running"


## The chain advance at which shovel `index` (1..14) is at s (metres).
func shovel_s(index: int) -> float:
	if index < 1 or index > _shovels.size():
		return 0.0
	return fposmod(float(_shovels[index - 1]["rest_s"]) + advance, _length)


## Moves the chain by `metres`: the shovels follow, EC pulses on each window entry. Private: only
## on_game_time calls it, and only while the core says the elevator turns, so every pulse is sent
## on the game clock (tests step the chain with LaneController.advance_clock).
func _move(metres: float) -> void:
	if metres <= 0.0:
		return
	var remaining: float = metres
	# Small steps so a window is never jumped over.
	while remaining > 0.0:
		var part: float = minf(remaining, (_ec_window.y - _ec_window.x) * 0.5)
		advance += part
		remaining -= part
		var inside: bool = _window_has(advance)
		if inside and not _in_window:
			pulses_sent += 1
			EventBus.elevator_pulsed.emit()
		_in_window = inside
	_pose_chain()


## Attaches to the scene's LaneController as the playable lane's EC source (once it exists; a new
## controller replaces a freed one).
func _physics_process(_delta: float) -> void:
	if _view == null or (_lane != null and is_instance_valid(_lane)):
		return
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	_lane = lane
	lane.attach_ec_chain(LaneController.PLAYABLE, self)


func _exit_tree() -> void:
	if _lane != null and is_instance_valid(_lane) and _lane.ec_chain(LaneController.PLAYABLE) == self:
		_lane.detach_ec_chain(LaneController.PLAYABLE)
	_lane = null


## Game time passed (LaneController.game_time_passed): the chain moves while the core says the
## elevator turns, the belts while their motors run.
func on_game_time(seconds: float) -> void:
	if _view == null:
		return
	if is_turning():
		_move(_pitch / PULSE_INTERVAL_S * seconds)
	for scroll: Dictionary in _scrolls:
		if _status(scroll["status_of"] as StringName) == "running":
			scroll["advance"] = float(scroll["advance"]) + BELT_SPEED_M_S * seconds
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
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return ""
	return str(lane.physical_field(id, ComponentStore.FIELD_OPERATIONAL_STATUS))


func _window_has(value: float) -> bool:
	var phase: float = fposmod(value, _pitch)
	return phase >= _ec_window.x and phase <= _ec_window.y


func _pose_chain() -> void:
	for entry: Dictionary in _shovels:
		var node: Node3D = entry["node"]
		if node == flipped_shovel:
			continue
		node.global_transform = _shovel_transform(entry, fposmod(float(entry["rest_s"]) + advance, _length))
	if _chain_material != null:
		_chain_material.uv1_offset.x = fposmod(advance * _u_per_metre, 1.0)


func _shovel_transform(entry: Dictionary, s: float) -> Transform3D:
	var rest: Transform3D = entry["rest"]
	var at: Vector2 = path_point(s)
	var from: Vector2 = path_point(float(entry["rest_s"]))
	# Blender (y, z) arrives in Godot as (z, -y) (ASSET_CONTRACT section 2).
	var delta: Vector3 = Vector3(0.0, at.y - from.y, -(at.x - from.x))
	var angle: float = deg_to_rad(attitude(s) - float(entry["rest_angle"]))
	return Transform3D(Basis(Vector3.RIGHT, angle) * rest.basis, rest.origin + delta)


## The pitch line point at s (Blender y, z), from the build record's segments.
func path_point(s_value: float) -> Vector2:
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
				return Vector2(float(segment["y"]), float(segment["z_from"]) + (s - s_from))
			"top_gear":
				return Vector2(_upper_centre.x - _radius * cos(a), _upper_centre.y + _radius * sin(a))
			"return_run":
				return Vector2(float(segment["y"]), float(segment["z_from"]) - (s - s_from))
			"lower_gear":
				return Vector2(_lower_centre.x + _radius * cos(a), _lower_centre.y - _radius * sin(a))
	return Vector2(_lower_centre.x - _radius, _lower_centre.y)


## The shovel attitude at s (degrees about X), linear between the record's keys.
func attitude(s_value: float) -> float:
	if _attitude_keys.is_empty():
		return 0.0
	var s: float = fposmod(s_value, _length)
	for i: int in range(1, _attitude_keys.size()):
		var a: Vector2 = _attitude_keys[i - 1]
		var b: Vector2 = _attitude_keys[i]
		if s <= b.x:
			return lerpf(a.y, b.y, 0.0 if b.x - a.x <= 0.0 else (s - a.x) / (b.x - a.x))
	return _attitude_keys[_attitude_keys.size() - 1].y


## EJ item 1 shown (or put back): the shovel nearest FLIP_AT_S turned up and wedged, with a work
## handle for "adjust" on elevator.shovel.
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
	var best: Dictionary = {}
	var best_gap: float = INF
	for entry: Dictionary in _shovels:
		var gap: float = absf(fposmod(float(entry["rest_s"]) + advance, _length) - FLIP_AT_S)
		if gap < best_gap:
			best_gap = gap
			best = entry
	if best.is_empty():
		return
	flipped_shovel = best["node"]
	var s: float = fposmod(float(best["rest_s"]) + advance, _length)
	var xform: Transform3D = _shovel_transform(best, s)
	flipped_shovel.global_transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(FLIP_DEG)) * xform.basis, xform.origin)
	var box: AABB = _local_mesh_bounds(flipped_shovel)
	# Grown past the shovel's own collider so the ray meets the handle first.
	_flip_handle = StuckObject.work_handle(SHOVEL, &"adjust", box.grow(0.04))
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


## The scroll material on a component's meshes, made this machine's own (the neighbour lanes'
## copies share the imported one and stay still).
static func _own_material(component_id: StringName, material_name: String) -> BaseMaterial3D:
	var found: BaseMaterial3D = null
	for mesh: MeshInstance3D in ComponentRegistry.meshes_of(component_id):
		if mesh.mesh == null:
			continue
		for surface: int in mesh.mesh.get_surface_count():
			var material: Material = mesh.get_active_material(surface)
			if material is BaseMaterial3D and (material.resource_name == material_name or material.resource_name.begins_with(material_name)):
				if found == null:
					found = (material as BaseMaterial3D).duplicate() as BaseMaterial3D
				mesh.set_surface_override_material(surface, found)
	return found
