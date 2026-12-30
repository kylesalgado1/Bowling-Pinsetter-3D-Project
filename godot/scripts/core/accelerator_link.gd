class_name AcceleratorLink
extends RefCounted
## The ball accelerator shared by the two pinsetters of a lane pair, as the Nexgen Controller sees
## it (docs/adr/0005): the BA overload flag and its reset.
##
## Facts (data/documentation/fault_facts.json has every source tag):
## - manual (GS-TS-47-902739-000 p.6-12): BA = "Thermal protection activated or accelerator cable
##   not connected"; causes: a ball or pin stuck in the accelerator, the AS cable broken or
##   disconnected. Table 6-1 (p.6-5): "Accelerator Motor (overload)". Nexgen only.
## - manual, Kyle 2026-12-11, located 2026-12-11 in bb_osm_47_902735_000 p.2-26 (Ball
##   Accelerator): the accelerator motor runs continuously whenever either pinsetter operates; the
##   Nexgen monitors an overload through the "AS" cable; both pinsetters shut off. GS-X OM
##   bb_om_47_902005_gbr p.46 (Table 1) lists BA "AcelOff". The mechanical
##   heating time is unspecified, so STALL_TRIP_MS is a game assumption.
## - field_experience (Kyle): BA clears per pair; turn both lanes off, wait 5 seconds, turn both
##   back on. The manual flow (OM p.40) instead cuts the Nexgen power at the Safety Power
##   Controller, restarts and clears PF; power_lost() models it (docs/adr/0006).
##
## Simulator variation: a blockage at a known lane entry can trip only its
## panel. A common overload or missing AS cable still trips the pair. Both
## kinds interrupt the one physical return. Only affected switches count
## toward the five-second reset. The pair-wide rules below are the baseline.
##
## Model (layer 2; nothing here writes a root condition or a code):
## - energized: any lane of the pair is running (the motor runs whenever either pinsetter runs).
## - The AS input is open on cable loss or thermal trip (6-12). A blockage
##   alone is not an electrical failure. A sustained powered stall can heat
##   the motor sufficiently to trip its protection. This delay is simulated.
## - latch: the signal sets it; it clears only after every lane of the pair has had its STOP/RUN
##   switch at STOP continuously for OFF_CLEAR_MS (field_experience: "turn both lanes off, wait 5
##   seconds"). "Lane off" = STOP/RUN at STOP on the Nexgen (Figure 6-1 shows one per lane)
##   is a gameplay_assumption. Turning a lane back on earlier keeps the latch: the lane's restart
##   derives BA again. A controller reset changes nothing here.
## - SensorModel writes the latch as ball_accelerator.motor operational_status "failed" (the
##   controller's view of the overload); BA's registry sensor_conditions read that value.
## A solo LaneSimulation gets a one-slot link (its pair partner is not simulated); LanePair shares
## one two-slot link between both lanes. The link holds no reference to any lane (no RefCounted
## cycle): lanes push their inputs with set_lane() and read the outputs.

const CODE: String = "BA"
## field_experience (Kyle 2026-12-11): wait 5 seconds with both lanes off.
const OFF_CLEAR_MS: int = 5000
## Gameplay assumption. Brunswick does not specify a trip time in 6-12.
const STALL_TRIP_MS: int = 4000
## Simulated excess heat above normal running temperature. A powered
## stall adds five units per ms. A free, tripped or unpowered drive loses
## one per ms (20 s to cool fully). Integer units preserve partial cooling
## across clock merges, interrupted jams and a change of feeding lane.
const STALL_HEAT_PER_MS := 5
const TRIP_HEAT := STALL_TRIP_MS * STALL_HEAT_PER_MS
## A lane's accelerator condition (p.6-12 BA items 1-2), predicate shape of common.schema.json.
const LANE_FAULT: Dictionary = {"any": [
	{"component_id": "ball_accelerator.motor", "field": "electrical_condition", "op": "eq", "value": "overloaded"},
	{"component_id": "ball_accelerator.as_cable", "field": "connection_status", "op": "neq", "value": "connected"},
	{"component_id": "ball_accelerator.as_cable", "field": "electrical_condition", "op": "neq", "value": "ok"},
]}

## Pair-owned service details. No lane or scene references.
var as_lead := {}
## One physical drive for both doors. The same 120 Hz application tick as
## the guided balls integrates this rotor. Replay uses integer AS heat only.
var drum := GsPhysics.create(&"GsReturn")
var belt_speed := 0.0
var drum_rpm := 0.0
var drum_torque := 0.0
var drum_current := 0.0
var grip_n := 0.0
var compression_m := 0.0
var slots: int = 1
var latched: bool = false
## -1 denotes a shared trip. Keep the reporting side after the jam clears.
var trip_slot: int = -1
var _stall_slot: int = -1
var _pending_object: String = ""
## Bumped whenever energized() or latched changes, so a lane can tell it must settle again.
var version: int = 0
var _running: Array[bool] = []
var _off: Array[bool] = []
var _stopped: Array[bool] = []
var _fault: Array[bool] = []
var _stalled: Array[bool] = []
## A pin lies in the shared channel, recorded by this lane. An input only,
## pushed again on every settle, so it is not part of the snapshot.
var _pins: Array[bool] = []
var _stall_ms: int = 0
var _heat: int = 0
var _thermal_open := false
var _practice_window := false
var _off_elapsed_ms: int = 0
var _energized: bool = false


func _init(slot_count: int = 1) -> void:
	slots = maxi(1, slot_count)
	for i: int in slots:
		_running.append(false)
		_off.append(false)
		_stopped.append(false)
		_fault.append(false)
		_stalled.append(false)
		_pins.append(false)


## The accelerator condition of one lane's store.
static func lane_fault(store: ComponentStore) -> bool:
	return Predicate.evaluate(LANE_FAULT, store, null)


static func obstructed(store: ComponentStore) -> bool:
	return store.get_field(&"ball_accelerator.assembly", &"obstruction") != "none"


func blocked() -> bool:
	return not _pending_object.is_empty() or _stalled.has(true)


## A pair has one probability stream, but the incoming ball and its
## repair belong to the lane that fed it. The pair sync delivers it.
func queue_entry(slot: int, object: String) -> void:
	if slot >= 0 and slot < slots and not blocked():
		_pending_object = object
		_stall_slot = slot
		version += 1


func take_entry(slot: int) -> String:
	if _stall_slot != slot:
		return ""
	var object := _pending_object
	_pending_object = ""
	return object


func latched_for(slot: int) -> bool:
	return latched and (trip_slot == -1 or slot == trip_slot)


func reset_switches_off() -> bool:
	return all_off() if trip_slot == -1 else _off[trip_slot]


func thermal_open() -> bool:
	return _thermal_open


func heat_fraction() -> float:
	return float(_heat) / TRIP_HEAT


func step_drum(delta: float) -> void:
	var live := energized() and not latched and not thermal_open() and not has_drive_fault()
	if drum == null:
		belt_speed = 0.6 if live and not blocked() else 0.0
		return
	var grip: Vector2 = drum.grip()
	grip_n = grip.x
	compression_m = grip.y
	var output: Vector4 = drum.drum_step(delta, live, blocked())
	drum_rpm = output.x
	drum_torque = output.y
	drum_current = output.z
	belt_speed = output.w


## Both pinsetters share the channel, so a pin holds the repair of both open.
func pin_left_in() -> bool:
	return _pins.has(true)


func has_drive_fault() -> bool:
	return _fault.has(true)


## A practice start key resets the thermal trip, never the actual obstruction.
## The second pinsetter can start later on the same already-running drive.
func retry_stall() -> void:
	if has_drive_fault() or (not latched and not thermal_open()):
		return
	# Explicit preheated exercises and lane-entry practice retries give
	# the player the original four seconds to free the same object. A
	# common physical jam has only its remaining thermal margin.
	_practice_window = blocked() and (_practice_window or _stall_slot >= 0)
	_thermal_open = false
	latched = false
	trip_slot = -1
	_off_elapsed_ms = 0
	_stall_ms = 0
	version += 1


## The staged lodged-ball variant starts with an already hot motor. Physical
## motion_blocked events inherit the heat already in the shared motor.
func preheat_stall() -> void:
	_stall_ms = STALL_TRIP_MS
	_heat = TRIP_HEAT
	_thermal_open = true
	_practice_window = true


## One lane's inputs: its machine runs, its STOP/RUN switch is at STOP, its store shows an
## accelerator cause condition. Recomputes the outputs.
func set_lane(slot: int, running: bool, off: bool, fault: bool, stalled: bool = false, service_stop: bool = false, pin: bool = false) -> void:
	if slot < 0 or slot >= slots:
		push_error("AcceleratorLink: no slot %d" % slot)
		return
	_running[slot] = running
	_off[slot] = off
	_stopped[slot] = service_stop
	_fault[slot] = fault
	if _pins[slot] and not pin:
		version += 1 # The partner can now verify its own BA, too.
	_pins[slot] = pin
	if _stalled[slot] != stalled:
		_stalled[slot] = stalled
		version += 1
	update()


func update() -> void:
	var energized_now: bool = _running.has(true)
	var changed: bool = energized_now != _energized
	_energized = energized_now
	if not blocked():
		_stall_ms = 0
		_stall_slot = -1
		_thermal_open = false
		_practice_window = false
	if overload_signal() and not latched:
		trip_slot = -1 if _fault.has(true) else _stall_slot
		latched = true
		changed = true
	elif latched and trip_slot >= 0 and _fault.has(true):
		# Losing the common AS signal also stops the other pinsetter.
		trip_slot = -1
		_off_elapsed_ms = 0
		changed = true
	if not reset_switches_off():
		_off_elapsed_ms = 0
	if changed:
		version += 1


## The motor is energized (some lane of the pair runs).
func energized() -> bool:
	return _energized


## Every lane of the pair has its STOP/RUN switch at STOP.
func all_off() -> bool:
	return not _off.has(false)


## Explicit front or rear stops on both machines permit virtual service.
## The five-second reset still uses the original STOP/RUN flags in all_off.
func all_stopped() -> bool:
	return not _stopped.has(false) and not energized()


## The AS overload signal as the controller reads it right now.
func overload_signal() -> bool:
	return _energized and (_fault.has(true) or thermal_open())


func _heating() -> bool:
	# The other pinsetter may still be running after a local trip.
	return _energized and blocked() and not latched and not thermal_open() and not has_drive_fault()


func _trip_in_ms() -> int:
	if _practice_window:
		return STALL_TRIP_MS - _stall_ms
	# Round the remaining margin up to the next powered millisecond,
	# including a retry with no cooling time since the last trip.
	@warning_ignore("integer_division")
	return maxi(1, STALL_TRIP_MS - _heat / STALL_HEAT_PER_MS)


## Advances the affected switches' wait and returns true when the latch clears.
func advance(ms: int) -> bool:
	if ms <= 0:
		return false
	var heating_ms := 0
	if _heating():
		var until_trip := _trip_in_ms()
		heating_ms = mini(ms, until_trip)
		_stall_ms += heating_ms
		_thermal_open = heating_ms == until_trip
		# If the feeding side stopped on an unrelated fault during
		# heating, the running partner must still report the overload.
		if thermal_open() and _stall_slot >= 0 and not _running[_stall_slot]:
			_stall_slot = -1
		update()
	if drum != null:
		_heat = drum.heat_step(_heat, ms, heating_ms, STALL_HEAT_PER_MS, TRIP_HEAT)
	else:
		_heat = maxi(0, mini(TRIP_HEAT, _heat + heating_ms * STALL_HEAT_PER_MS) - (ms - heating_ms))
	if not latched or not reset_switches_off():
		return false
	_off_elapsed_ms += ms
	if _off_elapsed_ms >= OFF_CLEAR_MS:
		_off_elapsed_ms = 0
		latched = false
		trip_slot = -1
		version += 1
		return true
	return false


## Milliseconds until the next thermal trip or reset, or -1 when idle.
func next_deadline_ms() -> int:
	if _heating():
		return _trip_in_ms()
	if not latched or not reset_switches_off():
		return -1
	return maxi(0, OFF_CLEAR_MS - _off_elapsed_ms)


## The Nexgen lost its power (GS-X Safety Power Controller: main power off or a trip): the
## latched overload is lost with it (inferred from bb_om_47_902005_gbr p.40, whose ball return
## clear flow cuts the Nexgen power, restarts and clears PF with no other BA reset; not stated in
## any manual). An overload still present is read again when the accelerator is energized.
func power_lost() -> void:
	if latched or _off_elapsed_ms != 0:
		latched = false
		trip_slot = -1
		_off_elapsed_ms = 0
		version += 1


func off_elapsed_ms() -> int:
	return _off_elapsed_ms


func snapshot() -> Dictionary:
	return {
		"energized": _energized,
		"faults": _fault.duplicate(),
		"latched": latched,
		"trip_slot": trip_slot,
		"stall_slot": _stall_slot,
		"pending_object": _pending_object,
		"off": _off.duplicate(),
		"service_stops": _stopped.duplicate(),
		"off_elapsed_ms": _off_elapsed_ms,
		"running": _running.duplicate(),
		"slots": slots,
		"stalled": _stalled.duplicate(),
		"stall_ms": _stall_ms,
		"heat": _heat,
		"thermal_open": _thermal_open,
		"practice_window": _practice_window,
	}
