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
##   bb_om_47_902005_gbr p.46 (Table 1) lists BA "AcelOff". No timing and no physical sensor: a
##   boolean flag.
## - field_experience (Kyle): BA clears per pair; turn both lanes off, wait 5 seconds, turn both
##   back on. The manual flow (OM p.40) instead cuts the Nexgen power at the Safety Power
##   Controller, restarts and clears PF; power_lost() models it (docs/adr/0006).
##
## Model (layer 2; nothing here writes a root condition or a code):
## - energized: any lane of the pair is running (the motor runs whenever either pinsetter runs).
## - overload signal: energized AND some lane's store shows an accelerator cause condition
##   (LANE_FAULT: an object in the accelerator, or the AS cable not connected / not ok). Reading a
##   broken or unplugged AS cable as an overload is inferred from p.6-12 ("accelerator cable not
##   connected" is a BA condition). Immediate: no timing is given (gameplay_assumption).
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
## A lane's accelerator condition (p.6-12 BA items 1-2), predicate shape of common.schema.json.
const LANE_FAULT: Dictionary = {"any": [
	{"component_id": "ball_accelerator.assembly", "field": "obstruction", "op": "neq", "value": "none"},
	{"component_id": "ball_accelerator.as_cable", "field": "connection_status", "op": "neq", "value": "connected"},
	{"component_id": "ball_accelerator.as_cable", "field": "electrical_condition", "op": "neq", "value": "ok"},
]}

var slots: int = 1
var latched: bool = false
## Bumped whenever energized() or latched changes, so a lane can tell it must settle again.
var version: int = 0
var _running: Array[bool] = []
var _off: Array[bool] = []
var _fault: Array[bool] = []
var _off_elapsed_ms: int = 0
var _energized: bool = false


func _init(slot_count: int = 1) -> void:
	slots = maxi(1, slot_count)
	for i: int in slots:
		_running.append(false)
		_off.append(false)
		_fault.append(false)


## The accelerator condition of one lane's store.
static func lane_fault(store: ComponentStore) -> bool:
	return Predicate.evaluate(LANE_FAULT, store, null)


## One lane's inputs: its machine runs, its STOP/RUN switch is at STOP, its store shows an
## accelerator cause condition. Recomputes the outputs.
func set_lane(slot: int, running: bool, off: bool, fault: bool) -> void:
	if slot < 0 or slot >= slots:
		push_error("AcceleratorLink: no slot %d" % slot)
		return
	_running[slot] = running
	_off[slot] = off
	_fault[slot] = fault
	update()


func update() -> void:
	var energized_now: bool = _running.has(true)
	var changed: bool = energized_now != _energized
	_energized = energized_now
	if _energized and _fault.has(true) and not latched:
		latched = true
		changed = true
	if not all_off():
		_off_elapsed_ms = 0
	if changed:
		version += 1


## The motor is energized (some lane of the pair runs).
func energized() -> bool:
	return _energized


## Every lane of the pair has its STOP/RUN switch at STOP.
func all_off() -> bool:
	return not _off.has(false)


## The AS overload signal as the controller reads it right now.
func overload_signal() -> bool:
	return _energized and _fault.has(true)


## Advances the both-lanes-off wait by `ms`; returns true when the latch cleared.
func advance(ms: int) -> bool:
	if ms <= 0 or not latched or not all_off():
		return false
	_off_elapsed_ms += ms
	if _off_elapsed_ms >= OFF_CLEAR_MS:
		_off_elapsed_ms = 0
		latched = false
		version += 1
		return true
	return false


## Milliseconds until the latch clears with every lane off, or -1 when it is not counting.
func next_deadline_ms() -> int:
	if not latched or not all_off():
		return -1
	return maxi(0, OFF_CLEAR_MS - _off_elapsed_ms)


## The Nexgen lost its power (GS-X Safety Power Controller: main power off or a trip): the
## latched overload is lost with it (inferred from bb_om_47_902005_gbr p.40, whose ball return
## clear flow cuts the Nexgen power, restarts and clears PF with no other BA reset; not stated in
## any manual). An overload still present is read again when the accelerator is energized.
func power_lost() -> void:
	if latched or _off_elapsed_ms != 0:
		latched = false
		_off_elapsed_ms = 0
		version += 1


func off_elapsed_ms() -> int:
	return _off_elapsed_ms


func snapshot() -> Dictionary:
	return {
		"energized": _energized,
		"faults": _fault.duplicate(),
		"latched": latched,
		"off": _off.duplicate(),
		"off_elapsed_ms": _off_elapsed_ms,
		"running": _running.duplicate(),
		"slots": slots,
	}
