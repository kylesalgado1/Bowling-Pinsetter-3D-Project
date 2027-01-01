class_name NexgenCycle
extends RefCounted
## Lane-local Nexgen switch sampler. 47-902735-000 pp. 2-3 through 2-12,
## Figs. 4-7, 4-9 and 4-12. Scene motions delimit completed strokes. Individual
## cam edges follow the powered shaft. Nominal events support older saves.
## A commanded contact and the reading after wiring / mechanism faults are
## separate. Only observations (never a selected scenario number) feed the display.

const ShaftContacts := preload("res://scripts/core/shaft_contacts.gd")
var live_action: StringName = &""
var live_phase := 0
var live_mask := 0
var _pending_oor := false
var _holder_baseline := 0
var detected_pins := 0
const TS1 := &"table.switch_ts1"
const TS2 := &"tower.switch_ts2"
## Retain the initiating switch while reverse motion unloads the linkage.
var reverse_contact: StringName = &""
var reverse_ms := 0
var reverse_finished := false
var lift_bound := false

const A: StringName = &"table.switch_a"
const B: StringName = &"switch_cluster.switch_b"
const C: StringName = &"switch_cluster.switch_c"
const D: StringName = &"switch_cluster.switch_d"
const SM: StringName = &"sweep.switch_sm"
const G: StringName = &"sweep.switch_g"
const ST: StringName = &"table.switch_st"
const OOR: StringName = &"tower.switch_oor"
const CONTACTS: Array[StringName] = [A, B, C, D, SM, G, ST, OOR]
const TRACE_CONTACTS: Array[StringName] = [A, B, C, D, SM, G, ST, OOR, TS1, TS2]
const SURFACE: StringName = &"lane.playing_surface"
const SWEEP: StringName = &"sweep.assembly"
const TABLE: StringName = &"table.assembly"
const FULL_RACK: int = 1023

## Legacy stroke summaries, shared with the Rust completion sampler. Both the
## switch tolerances and the approximation of the B/C/D cam by carriage
## travel are simulation choices (OSM 2-4, 2-6, 2-9, 2-12 and 4-11).
const LEFT_HOME := 1
const AT_HOME := 2
const FULL_TRAVEL := 4
const AT_GUARD := 8
const DESCENT_D := 16
const RETURN_B := 32
const NORMAL_STROKE := LEFT_HOME | AT_HOME | FULL_TRAVEL | DESCENT_D | RETURN_B

var _store: ComponentStore
var _sensors: SensorModel
var _monitors: ControllerMonitors
var _safety: SafetyState
var _standing: int = FULL_RACK
var _guard_down: bool = false
## A rigid body sensed under the moving blade. Independent of staged
## service objects so an actual ball never spawns a second jammed pin.
var guard_resisted: bool = false
## A drive that has not moved from home under load. A retry samples
## the same switch until the physical drive can turn again.
var resisted_drive: StringName = &""
var _parked_for_fault: bool = false
var _tongs_closed: bool = false
## The failed sample is retained until the failed stroke is retried.
var failed_contact: StringName = &""
var expected_closed: bool = false
var missed_pin: int = 0
var oor_at_b: bool = false


func _init(store: ComponentStore, sensors: SensorModel, monitors: ControllerMonitors, safety: SafetyState) -> void:
	_store = store
	_sensors = sensors
	_monitors = monitors
	_safety = safety


static func is_cycle_code(code: String) -> bool:
	return code == "P0" or (code.is_valid_int() and ((int(code) >= 50 and int(code) <= 67) or (int(code) >= 70 and int(code) <= 76)))


static func is_detector_test(code: String) -> bool:
	return code.is_valid_int() and int(code) >= 50 and int(code) <= 59


static func is_interruption(code: String) -> bool:
	return code.is_valid_int() and int(code) >= 90 and int(code) <= 95


static func is_load(code: String) -> bool:
	return code.is_valid_int() and int(code) >= 1 and int(code) <= 10


## The causes of the additional entries, from the abnormal physical preconditions
## of the registered service steps. The rest of the manual's candidate causes stay
## visible as diagnostic references.
##
## A random fault always draws the first procedure's first step, one reproducible
## cause per code. With `practice` every procedure is a cause, and every step that
## shares the first step's order is a variant of it: one part or the other can fail.
static func profiles(data: CoreData, practice: bool = false) -> Dictionary:
	var result: Dictionary = {}
	for code: String in data.code_order:
		if not (is_cycle_code(code) or is_interruption(code) or is_load(code)):
			continue
		var entry: Dictionary = data.error_codes[code]
		var causes: Dictionary = {}
		for procedure: Dictionary in data.procedures.get(code, []):
			var cause_id := str(procedure["cause_id"])
			var named := _registered_variants(entry, cause_id)
			var cause: Dictionary = {"source": entry["source"], "variants": [], "variant_ids": [], "variant_notes": []}
			var steps: Array = procedure["steps"]
			for step: Dictionary in steps:
				if step["order"] != steps[0]["order"]:
					continue
				var index: int = cause.variants.size()
				var prec: Dictionary = step["precondition"]
				cause.variants.append([{"component_id": prec["component_id"], "field": prec["field"], "value": prec["value"]}])
				cause.variant_ids.append(named[index]["variant_id"] if index < named.size() else "gs_" + code.to_lower() + "_" + cause_id)
				cause.variant_notes.append({"source_tag": named[index]["source_tag"] if index < named.size() else "gameplay_assumption"})
				if not practice:
					break
			causes[cause_id] = cause
			if not practice:
				break
		if not causes.is_empty():
			result[code] = causes
	return result


## The variants error_codes.json lists for one cause, in step order. [] when it has only one.
static func _registered_variants(entry: Dictionary, cause_id: String) -> Array:
	for cause: Dictionary in entry["causes"]:
		if str(cause["cause_id"]) == cause_id:
			return cause.get("variants", [])
	return []


func standing_mask() -> int:
	return _standing


## Gameplay assumption. A CPU stop releases the guard while the lane
## still has power, without commanding a clearing stroke. EJ leaves it
## where it is. A failed stroke keeps its original contact evidence.
func park_on_fault(code: String) -> void:
	if _guard_down or code in ["EJ", "75"] or is_interruption(code):
		return
	if _safety.is_isolated() or _safety.main_power_off or _safety.main_power_locked_out:
		return
	if _sensors.reading_for(SM) != "closed":
		return
	for part: StringName in [SWEEP, &"sweep.release", &"sweep.release_solenoid"]:
		if _store.get_field(part, ComponentStore.FIELD_FAULT_STATUS) != "none":
			return
	if not _has_power_path(&"sweep.release_solenoid"):
		return
	_parked_for_fault = true
	_guard_down = true
	_sensors.position_contact(G, true)


## A normal cycle that had already lowered the guard owns its own lift.
func resume_after_fault() -> void:
	if _parked_for_fault:
		_parked_for_fault = false
		_guard_down = false
		_sensors.position_contact(G, false)


func tongs_closed() -> bool:
	return _tongs_closed


static func measured_stroke(component: StringName, action: StringName) -> bool:
	if component == TABLE:
		return action in [&"lower_to_detect", &"lower_to_set", &"respot"]
	return component == SWEEP and action in [&"lower_guard", &"raise_waiting", &"sweep_once"]


func _stroke_contacts(payload: Dictionary) -> int:
	# Compressed test cycles and old recordings have no travel samples.
	if not payload.has("excursion"):
		return AT_GUARD if payload.action == &"lower_guard" else NORMAL_STROKE
	var excursion: int = payload.excursion
	var endpoint: int = payload.endpoint
	if _monitors.native != null:
		return _monitors.native.stroke_contacts(excursion, endpoint)
	var contacts := LEFT_HOME if excursion > 20 else 0
	if endpoint <= 20:
		contacts |= AT_HOME
	if excursion >= 980:
		contacts |= FULL_TRAVEL
	if endpoint >= 980:
		contacts |= AT_GUARD
	if excursion >= 600:
		contacts |= DESCENT_D
		if endpoint <= 600:
			contacts |= RETURN_B
	return contacts



## The scene only sends a sample when a contact window changes or the
## drive stops. Record inputs, not switch decisions, for cross-engine replay.
func observe_motion(payload: Dictionary) -> void:
	var action: StringName = payload.action
	var drive := ShaftContacts.axis(action)
	var phase: int = payload.phase
	var travel: int = payload.travel
	var mask := ShaftContacts.contacts(_monitors.native, drive, phase, travel)
	var first := live_action != action
	if first and _sensors.service != null:
		_sensors.service.vibrate()
		if action == &"lower_to_set":
			_sensors.service.pulse(&"table.stroke_limiter_solenoid")
		if drive == ShaftContacts.GUARD:
			_sensors.service.pulse(&"sweep.release_solenoid")
	var previous := 0 if first else live_mask
	var backed_off := not first and phase < live_phase
	live_action = action
	live_mask = mask
	live_phase = phase
	if payload.get("lift_bind", false):
		lift_bound = true
		resisted_drive = TABLE
		_sensors.position_contact(TS2, true)
	if not reverse_contact.is_empty():
		# The cam crosses the same switches in the opposite direction.
		# The only expected closure while backing out is C.
		for i: int in 4:
			_sensors.position_contact(CONTACTS[i], (mask & (1 << i)) != 0)
		if drive == ShaftContacts.DETECT:
			_sensors.position_contact(OOR, (mask & 128) != 0 and _store.get_field(SURFACE, &"obstruction") == "none")
		reverse_ms = int(payload.get("reverse_ms", reverse_ms))
		# A powered but immobilized shaft consumes the reverse timer
		# without unloading the chain or releasing the TS2 lever.
		if lift_bound and backed_off:
			_sensors.position_contact(TS2, false)
		var at_c := _sensors.reading_for(C) == "closed"
		reverse_finished = _monitors.native.reverse_complete(at_c, reverse_ms) if _monitors.native != null else at_c or reverse_ms >= 1500
		return
	if drive == ShaftContacts.GUARD or drive == ShaftContacts.LIFT:
		_guard_down = (mask & 32) != 0 and not guard_resisted and _store.get_field(SWEEP, &"obstruction") == "none"
		_sensors.position_contact(G, _guard_down)
		if not first and (mask ^ previous) & 32:
			_sample(G, drive == ShaftContacts.GUARD, int(_guard_down))
	elif drive == ShaftContacts.SWEEP:
		_sample(SM, (mask & 16) != 0)
	else:
		var detect := drive == ShaftContacts.DETECT
		if first and detect:
			_sample(OOR, false)
			_holder_baseline = 0
			detected_pins = 0
			for spot: int in range(1, 11):
				if _sensors.reading_for(holder(spot)) == "closed":
					_holder_baseline |= 1 << (spot - 1)
		if payload.has("tong_open"):
			if _sensors.service != null and ((detect and phase >= 420) or (not detect and phase >= 230)):
				_sensors.service.pulse(&"table.tong_solenoid")
			_tongs_closed = not payload.tong_open
			_sensors.position_contact(ST, payload.tong_open)
		if first or (mask ^ previous) & 1:
			_sample(A, (mask & 1) != 0)
			if _pending_oor and (mask & 1) and failed_contact.is_empty():
				oor_at_b = true
				_pending_oor = false
		if detect:
			_sensors.position_contact(OOR, (mask & 128) != 0 and _store.get_field(SURFACE, &"obstruction") == "none")
		for index: int in [1, 2, 3]:
			var bit := 1 << index
			if not ((mask ^ previous) & bit):
				continue
			_sample(CONTACTS[index], (mask & bit) != 0)
			if detect and index == 1 and mask & bit and not _failed():
				# Service 4-15. Continue to A with the grippers open.
				_pending_oor = _sensors.reading_for(OOR) != "closed"
				if not _pending_oor:
					_read_holders(int(payload.get("fingers", -1)))
		if (mask & ShaftContacts.TONG_CHECK) and not (previous & ShaftContacts.TONG_CHECK) and not _pending_oor:
			var expect_open := not detect or (_standing == 0 and not payload.has("tong_open"))
			_tongs_closed = not bool(payload.get("tong_open", expect_open))
			_sample(ST, expect_open, int(not _tongs_closed))
	if payload.stalled:
		resisted_drive = payload.component_id
		var overdue := ShaftContacts.overdue(_monitors.native, drive, phase, travel)
		var contact := CONTACTS[overdue & 7]
		_sample(contact, (overdue & 8) != 0, int(_sensors.position_closed(contact)))


## Only a retained stroke can resume with its own departure switch open.
## The other drive, reported electrical overrides and interrupted clearing
## guards still apply. No contact is forced to home for a restart.
func resumable_axis() -> StringName:
	if live_action.is_empty() or not resisted_drive.is_empty():
		return &""
	var drive := ShaftContacts.axis(live_action)
	if drive == ShaftContacts.SWEEP and not (live_mask & 16):
		return SWEEP
	if drive <= ShaftContacts.SET and not (live_mask & 1):
		return TABLE
	return &""


## Service 2-13 and 2-14. A live table return can back out. A static
## exercise or already stopped drive has no commanded shaft to reverse.
func check_jam() -> void:
	if not reverse_contact.is_empty() or _failed() or live_phase < 520:
		return
	if live_action not in [&"lower_to_detect", &"lower_to_set", &"respot"]:
		return
	for contact: StringName in [TS1, TS2]:
		if _sensors.reading_for(contact) == "closed":
			reverse_contact = contact
			reverse_ms = 0
			reverse_finished = _sensors.reading_for(C) == "closed"
			return


func lift_lever_loaded() -> bool:
	return lift_bound and _sensors.position_closed(TS2)


func reversing() -> bool:
	return not reverse_contact.is_empty() and not reverse_finished


func release_jam_latch() -> void:
	reverse_contact = &""
	reverse_ms = 0
	reverse_finished = false


func _complete_live(action: StringName) -> void:
	var drive := ShaftContacts.axis(action)
	# Sample the actual final contact again. A wiring break may have
	# occurred on the last step, after the window was first entered.
	if drive == ShaftContacts.SWEEP:
		_sample(SM, true, int((live_mask & 16) != 0))
	elif drive <= ShaftContacts.SET:
		_sample(A, true, int((live_mask & 1) != 0))
		oor_at_b = oor_at_b or _pending_oor
		_pending_oor = false
	else:
		_sample(G, drive == ShaftContacts.GUARD, int(_guard_down))
	live_action = &""
	live_mask = 0
	live_phase = 0


func phase(event: StringName, payload: Dictionary) -> void:
	match event:
		&"ball_detected":
			if not _guard_down:
				_ready_contacts()
		&"pins_settled":
			_standing = int(payload["standing_mask"])
			if _safety.diagnostic_mode:
				# Retry the rack. A new sample can confirm or supersede the
				# original miss without moving its deadline.
				clear_sample()
				_stroke(true)
		&"pin_loaded":
			loaded(int(payload["position"]))
		&"motion_completed":
			var target: String = str(payload["component_id"])
			if live_action == payload.action and measured_stroke(payload.component_id, live_action):
				_complete_live(live_action)
				return
			match StringName(str(payload["action"])):
				&"holder_emptied":
					# The next rack waits in the distributor. No load is due before the
					# table asks for it, so neither timing starts its deadline here.
					if target.begins_with("table.pinholder."):
						_sensors.position_contact(holder(int(target.get_slice(".", 2))), false)
				&"request_load", &"holder_released":
					if target.begins_with("table.pinholder."):
						var spot := int(target.get_slice(".", 2))
						if payload.action == &"holder_released" and not _monitors.manual_timing:
							# The training interval starts when a transfer is
							# requested or blocked. Travel through the pit and
							# elevator is not a failed holder transfer.
							_sensors.position_contact(holder(spot), false)
						else:
							request_load(spot)
				&"lower_guard":
					if target == String(SWEEP):
						_lower_guard(_stroke_contacts(payload))
				&"lower_to_detect":
					if target == String(TABLE):
						_stroke(true, _stroke_contacts(payload))
				&"lower_to_set", &"respot":
					if target == String(TABLE):
						_stroke(false, _stroke_contacts(payload))
				&"sweep_once":
					if target == String(SWEEP):
						_sweep(_stroke_contacts(payload))
				&"raise_waiting":
					if target == String(SWEEP):
						_raise_guard(_stroke_contacts(payload))


func request_load(spot: int) -> void:
	if spot < 1 or spot > 10:
		return
	_sensors.position_contact(holder(spot), false)
	_monitors.request_load(spot)


func loaded(spot: int) -> void:
	if jammed(spot):
		return
	_sensors.position_contact(holder(spot), true)
	if _sensors.reading_for(holder(spot)) == "closed":
		_monitors.finish_load(spot)
	else:
		# The body arrived but the circuit never reported a made contact.
		_monitors.request_load(spot)


func jammed(spot: int) -> bool:
	return _store.get_field(station(spot), &"obstruction") != "none"


static func station(spot: int) -> StringName:
	return StringName("distributor.pin_station.%02d" % spot)


static func holder(spot: int) -> StringName:
	return StringName("table.pinholder_switch.%02d" % spot)


## Training incidents may start part way through a machine cycle, with no
## delivery in flight. Sample an entire test rack to find the first bad edge.
## Diagnostic-only misses still require an actual pins_settled test mask.
func test_cycle(preserve_standing: bool = false) -> void:
	# A prior strike must not suppress the tong check on an independent
	# test rack. Preserve the last actual delivery for a resumed cycle.
	var previous_mask: int = _standing
	_standing = FULL_RACK
	clear_sample()
	_ready_contacts()
	_lower_guard()
	_stroke(true)
	# OSM 4-15 step 10. After an out-of-range stop, leave the sweep
	# forward so it cannot knock down standing pins on recovery.
	if not preserve_standing:
		_sweep()
	_stroke(false)
	_raise_guard()
	_standing = previous_mask


func clear_sample() -> void:
	if failed_contact == ST:
		# An interrupted grip has to reach ST on the resumed stroke.
		live_mask &= ~ShaftContacts.TONG_CHECK
	if _monitors.native != null:
		_monitors.native.clear_sample()
	failed_contact = &""
	expected_closed = false
	missed_pin = 0
	oor_at_b = false


func _ready_contacts() -> void:
	_sample(G, false)
	_sample(OOR, false)
	for cam: StringName in [B, C, D]:
		_sample(cam, false)
	if not _tongs_closed:
		_sample(ST, true)


func _has_power_path(id: StringName) -> bool:
	return _sensors.service == null or _sensors.service.pulse(id)


func _lower_guard(contacts: int = AT_GUARD) -> void:
	if _failed():
		return
	_guard_down = _has_power_path(&"sweep.release_solenoid") and (contacts & AT_GUARD) != 0 and not guard_resisted and _store.get_field(SWEEP, &"obstruction") == "none"
	_sample(G, true, int(_guard_down))


func observe_guard_stop(blocked: bool) -> void:
	guard_resisted = blocked
	if blocked:
		_lower_guard()


func observe_drive_stop(component: StringName, blocked: bool) -> void:
	if blocked:
		resisted_drive = component
		_sample(A if component == TABLE else SM, false, 1)
	elif component == resisted_drive:
		resisted_drive = &""
		if lift_bound:
			lift_bound = false
			_sensors.position_contact(TS2, false)


func _raise_guard(contacts: int = NORMAL_STROKE) -> void:
	if _failed():
		return
	_guard_down = (contacts & AT_GUARD) != 0
	_sample(G, false, int(_guard_down))


func _sweep(contacts: int = NORMAL_STROKE) -> void:
	if _failed():
		return
	_sample(SM, false, int(resisted_drive == SWEEP or (contacts & LEFT_HOME) == 0))
	var forward := (contacts & AT_HOME) != 0
	_sample(SM, true, int(forward))
	_sensors.position_contact(SM, forward)


## Detection moves A-B-C-D-A. Respot / set reverses the drive to A-D-C-B-A.
## A missed OOR edge at B suppresses the holder read. The table returns to A
## before the CPU stops, with the sweep left in guard (Fig. 4-9).
func _stroke(detect: bool, contacts: int = NORMAL_STROKE) -> void:
	if _failed():
		return
	if detect:
		# OOR may have stuck closed since the prior ready sample.
		_sample(OOR, false)
	_sample(A, false, int(resisted_drive == TABLE or (contacts & LEFT_HOME) == 0))
	var in_range: bool = (contacts & FULL_TRAVEL) != 0 and _store.get_field(SURFACE, &"obstruction") == "none"
	if detect:
		_sensors.position_contact(OOR, in_range)
	var cams: Array[StringName] = [B, C, D]
	if not detect:
		cams.reverse()
	for cam: StringName in cams:
		# OSM 4-15: the detection cam can turn past B even when
		# the table stops on a pin. A short stroke then misses OOR.
		var window := DESCENT_D if cam == D else (FULL_TRAVEL if cam == C else RETURN_B)
		_sample(cam, true, int(detect or (contacts & window) != 0))
		if cam == B and detect and not _failed():
			oor_at_b = _sensors.reading_for(OOR) != "closed"
			if not oor_at_b:
				_read_holders()
		if cam == D and detect and _standing != 0 and not _failed():
			_tongs_closed = _has_power_path(&"table.tong_solenoid")
			_sample(ST, false, int(not _tongs_closed))
		if cam == B and not detect and not _failed():
			if _has_power_path(&"table.tong_solenoid"):
				_tongs_closed = false
			_sample(ST, true, int(not _tongs_closed))
		_sample(cam, false)
	_sensors.position_contact(OOR, false)
	var home := (contacts & AT_HOME) != 0
	_sample(A, true, int(home))
	# The physical cam continues to home even on a missed OOR / detector edge.
	_sensors.position_contact(A, home)
	for cam: StringName in [B, C, D]:
		_sensors.position_contact(cam, false)


func _read_holders(fingers: int = -1) -> void:
	for spot: int in range(1, 11):
		var bit := 1 << (spot - 1)
		if (_standing & bit) == 0 and (fingers == -1 or not (fingers & bit)):
			continue
		var id: StringName = holder(spot)
		# The same switch opens if already loaded and closes if empty
		# (Fig. 2-8). Only a change from its starting position is a detection.
		var resting := _sensors.bare_contact(id)
		var was_closed: bool = _sensors.reading_for(id) == "closed" if fingers < 0 else (_holder_baseline & bit) != 0
		var plate: StringName = StringName("table.pin_detector_plate.%02d" % spot)
		var moved: bool = _store.get_field(plate, &"mechanical_condition") == "ok"
		if fingers >= 0:
			moved = moved and (fingers & bit) != 0
		_sensors.position_contact(id, not resting if moved else resting)
		var changed: bool = (_sensors.reading_for(id) == "closed") != was_closed
		_sensors.position_contact(id, resting)
		if changed and fingers >= 0:
			detected_pins |= bit
		# Preserve evidence of an unchanged contact independently of the
		# switch's resting polarity. A good test clears the sampled failure.
		_store.set_field(id, ComponentStore.FIELD_OPERATIONAL_STATUS, "idle" if changed else "failed")
		if _safety.diagnostic_mode and _safety.enable_50_err and not changed:
			missed_pin = spot
			return


## Electrical or mechanical faults override the intended edge. State reported
## by a physical scene sensor also takes precedence over the simulated cam.
func _sample(id: StringName, closed: bool, physical: int = -1) -> void:
	if _failed():
		return
	_sensors.position_contact(id, closed if physical == -1 else physical == 1)
	var actual := _sensors.reading_for(id) == "closed"
	var mismatch: bool = _monitors.native.sample_contact(CONTACTS.find(id), closed, actual) if _monitors.native != null else actual != closed
	if mismatch:
		failed_contact = id
		expected_closed = closed


func _failed() -> bool:
	return not failed_contact.is_empty() or missed_pin != 0 or oor_at_b


## A momentary reading alone is insufficient. The mismatch must be sampled
## during the corresponding command, not during an unrelated machine state.
func detected() -> String:
	if not failed_contact.is_empty():
		var index: int = CONTACTS.find(failed_contact)
		return str((70 if expected_closed else 60) + index)
	if oor_at_b:
		return "P0"
	if missed_pin != 0 and _safety.diagnostic_mode and _safety.enable_50_err:
		var code := str(50 + missed_pin % 10)
		if _monitors.is_tripped(code):
			return code
	return ""


## A stopped machine left mid-cycle. These are mechanical positions, not
## direct switch writes. The same inputs pass through the contact fault model
## and are compared by MachineStateMachine with all six Table 6-2 rows.
func interrupted_pose(table_home: bool, guard_down: bool, tongs_open: bool, sweep_forward: bool) -> void:
	_guard_down = guard_down
	_tongs_closed = not tongs_open
	_sensors.position_contact(A, table_home)
	_sensors.position_contact(ST, tongs_open)
	_sensors.position_contact(G, guard_down)
	_sensors.position_contact(SM, sweep_forward)


func snapshot() -> Dictionary:
	return {"holder_baseline": _holder_baseline, "detected_pins": detected_pins,
		"reverse_contact": String(reverse_contact), "reverse_finished": reverse_finished, "reverse_ms": reverse_ms,
		"lift_bound": lift_bound, "live_action": String(live_action), "live_phase": live_phase, "live_mask": live_mask, "pending_oor": _pending_oor,
		"standing": _standing, "guard_down": _guard_down, "guard_resisted": guard_resisted, "resisted_drive": String(resisted_drive), "tongs_closed": _tongs_closed,
		"failed_contact": String(failed_contact), "expected_closed": expected_closed,
		"missed_pin": missed_pin, "oor_at_b": oor_at_b, "positions": _sensors.positions()}
