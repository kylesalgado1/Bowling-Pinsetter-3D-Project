class_name MachineProbabilities
extends RefCounted
## Event-driven service exercises. Each physical cause has its own lane-local
## random stream. The configured rate is a conditional probability per
## opportunity and never a frequency per frame. No method here raises a code.
## See docs/GS_NEXGEN_DIAGNOSTICS.md and GS-TS Tables 6-1, 6-2.

const EVENT: StringName = &"probability_opportunity"
const HISTORY_LIMIT := 256
const GROUPS := {
	"guard": ["65", "75"],
	"detect": ["P0", "66", "67"],
	"sweep": ["64", "74"],
	"set": ["60", "61", "62", "63", "70", "71", "72", "73", "76", "J1"],
	"lift": ["J2"],
	"elevator": ["EJ"],
	"shark": ["EL"],
	"accelerator": ["JAM", "BA"],
	"diagnostic": ["50", "51", "52", "53", "54", "55", "56", "57", "58", "59"],
	"interrupted": ["90", "91", "92", "93", "94", "95"],
}
## These profiles use repeatable, serviceable causes from the documented
## lists. Cold JAM reuses the object only. It never stages a thermal trip.
const VARIANTS := {
	"J1": "pin_in_table", "J2": "pin_wedged", "EJ": "pin_at_bottom",
	"EL": "pin_jam_at_shark_guides", "BA": "as_cable_disconnected",
	"JAM": "ball_in_accelerator",
}
const CONTACT_NAMES := ["A", "B", "C", "D", "SM", "G", "ST", "OOR"]

var configured := false
var enabled := false
var number := 0
var seed_value := 0
var cooldown_ms := 0
var drive_wear := 0.0
var rates: Dictionary = {}
var history: Array[Dictionary] = []
var _streams: Dictionary = {}
var _last_activation: Dictionary = {}
var _pending: Dictionary = {}
## A, SM and the rear holder shaft are checked on their return. Reserve a
## winning trial while its stroke runs, with no live fault or history yet.
var _home_trial: FaultDraw


static func opportunity_for(code: String) -> String:
	if NexgenCycle.is_load(code) and code == "%02d" % int(code):
		return "load"
	for group: String in GROUPS:
		if GROUPS[group].has(code):
			return group
	return ""


static func _detector_position(code: String) -> int:
	return 10 if code == "50" else int(code) - 50


static func sensor_for(code: String) -> String:
	match code:
		"J1": return "table.switch_ts1"
		"J2": return "tower.switch_ts2"
		"EJ": return "elevator.switch_ec"
		"EL": return "shark.pin_count_switch"
		"BA": return "ball_accelerator.as_cable"
		"JAM": return "ball_accelerator.motor"
		"P0": return String(NexgenCycle.OOR)
	if NexgenCycle.is_load(code):
		return String(NexgenCycle.holder(int(code)))
	if NexgenCycle.is_detector_test(code):
		return String(NexgenCycle.holder(_detector_position(code)))
	if NexgenCycle.is_interruption(code):
		return "A/G/SM/ST"
	if NexgenCycle.is_cycle_code(code):
		return String(NexgenCycle.CONTACTS[int(code) % 10])
	return ""


static func label_for(code: String) -> String:
	match code:
		"J1": return "Pin lodged at the rear swing shaft"
		"J2": return "Pin wedged above the setting table"
		"EJ": return "Pin caught at the bottom of the elevator"
		"EL": return "Pin stuck in the shark guides"
		"BA": return "Accelerator AS cable disconnected"
		"JAM": return "Ball jam in the accelerator"
		"P0": return "Off-spot pin blocks table detection"
		"75": return "Pin prevents the sweep dropping to guard"
	if NexgenCycle.is_load(code):
		return "Pin jam at station %d" % int(code)
	if NexgenCycle.is_detector_test(code):
		return "Detector plate %d out of adjustment" % _detector_position(code)
	if NexgenCycle.is_interruption(code):
		return "Interrupted clear, position %d" % (int(code) - 90)
	if NexgenCycle.is_cycle_code(code):
		return "%s switch %s" % [CONTACT_NAMES[int(code) % 10], "shorted" if int(code) < 70 else "open circuit"]
	return ""


static func _integer(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value) and floorf(value) == value)


## Validate the entire event before changing any state. JSON represents the
## 64-bit seed as text to avoid truncation in a save / load round trip.
static func payload_error(payload: Dictionary) -> String:
	var event: String = str(payload.get("opportunity", ""))
	var allowed: Array = ["opportunity"]
	match event:
		"accelerator":
			allowed.append("feed_side")
			if payload.has("feed_side") and (not _integer(payload.feed_side) or int(payload.feed_side) not in [0, 1]):
				return "feed_side must be 0 or 1"
		"configure":
			allowed.append_array(["seed", "number", "rates", "cooldown_ms", "enabled", "drive_wear"])
			var wear: Variant = payload.get("drive_wear", 0.0)
			if not (wear is float or wear is int) or not is_finite(wear) or wear < 0 or wear > 1:
				return "drive_wear must be between 0 and 1"
			var value: Variant = payload.get("seed")
			if not (_integer(value) or (value is String and value.is_valid_int())):
				return "seed must be an integer"
			var lane: Variant = payload.get("number")
			if not _integer(lane) or int(lane) < 1 or int(lane) > 4:
				return "number must be 1 to 4"
			var cooldown: Variant = payload.get("cooldown_ms", 0)
			if not _integer(cooldown) or int(cooldown) < 0:
				return "cooldown_ms must be a nonnegative integer"
			if not (payload.get("enabled", true) is bool):
				return "enabled must be a boolean"
			if not (payload.get("rates") is Dictionary):
				return "rates must be a dictionary"
			var values: Dictionary = payload["rates"]
			for code: Variant in values:
				if not (code is String or code is StringName) or opportunity_for(str(code)).is_empty():
					return "unsupported probability code '%s'" % str(code)
				var rate: Variant = values[code]
				if not (rate is float or rate is int) or not is_finite(rate) or rate < 0.0 or rate > 1.0:
					return "probability for %s must be between 0 and 1" % str(code)
		"load":
			allowed.append("position")
			var position: Variant = payload.get("position")
			if not _integer(position) or int(position) < 1 or int(position) > 10:
				return "load position must be 1 to 10"
		"detect", "diagnostic", "set":
			allowed.append_array(["standing_mask", "uses_tongs"])
			var mask: Variant = payload.get("standing_mask", 0)
			if not _integer(mask) or int(mask) < 0 or int(mask) > NexgenCycle.FULL_RACK:
				return "standing_mask must be 0 to 1023"
			if not (payload.get("uses_tongs", false) is bool):
				return "uses_tongs must be a boolean"
		_:
			if not GROUPS.has(event):
				return "unknown opportunity '%s'" % event
	for key: Variant in payload:
		if not allowed.has(str(key)):
			return "unexpected %s key '%s'" % [event, str(key)]
	return ""


static func normalize(payload: Dictionary) -> Dictionary:
	var event := str(payload["opportunity"])
	var result := {"opportunity": event}
	if event == "configure":
		var values: Dictionary = {}
		for code: Variant in payload["rates"]:
			values[str(code)] = float(payload["rates"][code])
		result["rates"] = values
		result["number"] = int(payload["number"])
		result["seed"] = str(int(payload["seed"]))
		result["enabled"] = bool(payload.get("enabled", true))
		result["cooldown_ms"] = int(payload.get("cooldown_ms", 0))
		if payload.has("drive_wear"):
			result["drive_wear"] = float(payload.drive_wear)
	for key: String in ["position", "standing_mask", "feed_side"]:
		if payload.has(key):
			result[key] = int(payload[key])
	if payload.has("uses_tongs"):
		result["uses_tongs"] = bool(payload["uses_tongs"])
	return result


func configure(payload: Dictionary) -> void:
	var new_seed := int(payload["seed"])
	var new_number := int(payload["number"])
	if new_seed != seed_value or number != new_number:
		_streams.clear()
	seed_value = new_seed
	number = new_number
	cooldown_ms = int(payload["cooldown_ms"])
	drive_wear = float(payload.get("drive_wear", 0.0))
	enabled = bool(payload["enabled"])
	rates = payload["rates"].duplicate()
	if not enabled or (_home_trial != null and float(rates.get(_home_trial.code, 0.0)) == 0.0):
		_home_trial = null
	configured = true


func _roll(code: String) -> float:
	if not _streams.has(code):
		var stream := RandomNumberGenerator.new()
		stream.seed = hash("%s/%d/%s" % [str(seed_value), number, code])
		_streams[code] = stream
	var rng: RandomNumberGenerator = _streams[code]
	return float(rng.randi()) / 4294967296.0


## One interruption per table/sweep train. A loading station, shark or
## elevator can simultaneously carry a different physical problem.
static func _resource(code: String) -> String:
	if NexgenCycle.is_load(code) or code in ["EL", "EJ"]:
		return code
	if code in ["BA", "JAM"]:
		return "accelerator"
	return "table_sweep"


func _eligible(sim: LaneSimulation, code: String, event: String, payload: Dictionary) -> bool:
	if _last_activation.has(code) and sim.clock_ms - int(_last_activation[code]) < cooldown_ms:
		return false
	if _pending.has(code):
		return false
	var active := sim.faults.active_codes()
	for other: String in active:
		if _resource(other) == _resource(code):
			return false
	if _resource(code) == "table_sweep":
		if _home_trial != null:
			return false
		for id: StringName in [NexgenCycle.SURFACE, NexgenCycle.SWEEP, NexgenCycle.TABLE, &"table.swing_shaft"]:
			if sim.store.get_field(id, ComponentStore.FIELD_OBSTRUCTION) != "none":
				return false
	if event == "accelerator":
		if number % 2 == 0 or sim.accelerator_slot != 0 or sim.accelerator.blocked() or sim.accelerator.latched or not sim.accelerator.energized():
			return false
	elif event == "detect":
		var has_pins := int(payload.get("standing_mask", sim.cycle.standing_mask())) != 0
		if code == "P0" and not has_pins:
			return false
		if code == "66" and (not has_pins or not bool(payload.get("uses_tongs", has_pins))):
			return false
	elif event == "set":
		var respot := bool(payload.get("uses_tongs", sim.cycle.tongs_closed()))
		# OSM 1-23, 2-13: only setting new pins rotates the holder shafts.
		if (code == "J1" and respot) or (code == "76" and not respot):
			return false
	elif event == "diagnostic":
		var mask := int(payload.get("standing_mask", NexgenCycle.FULL_RACK))
		if (mask & (1 << (_detector_position(code) - 1))) == 0:
			return false
	var phase: StringName = &"clearing" if event == "interrupted" else sim.state()
	if event == "accelerator":
		# The shared motor's running state follows either lane (OSM 2-26).
		phase = &"running"
	var profile := "BA" if code == "JAM" else code
	return sim.faults.eligibility_reasons(profile, phase, active, sim.store, sim.safety).is_empty()


## Every eligible cause gets an independent trial. Multiple successful
## alternatives on one part compete by conditional rank, avoiding a bias
## toward the first entry. Unrelated opportunities have independent streams.
func evaluate(sim: LaneSimulation, payload: Dictionary) -> FaultDraw:
	var event := str(payload["opportunity"])
	if event == "configure":
		configure(payload)
		return null
	if not enabled or sim.mode == &"free_bowling" or sim.faults.has_forced():
		return null
	if sim.safety.nexgen_power_off or (event != "accelerator" and sim.safety.mechanic_stop_switch_off):
		return null
	if sim.diagnostics.is_case_open():
		return null
	match event:
		"accelerator":
			if sim.state() not in [&"running", &"stopped_by_operator"] or not sim.accelerator.energized():
				return null
		"interrupted":
			if not sim.safety.stop_run_at_stop or sim.state() not in [&"stopped_by_operator", &"clearing", &"power_failure"]:
				return null
		"diagnostic":
			if not sim.safety.diagnostic_mode or not sim.safety.enable_50_err:
				return null
		_:
			if sim.state() != &"running" or sim.safety.is_isolated():
				return null
	# A fresh command supersedes a stroke abandoned before completion.
	if _home_trial != null and event == opportunity_for(_home_trial.code):
		_home_trial = null
	var candidates: Array = ["%02d" % int(payload["position"])] if event == "load" else GROUPS[event]
	var best := 1.0
	var selected: FaultDraw = null
	for code: String in candidates:
		var rate := float(rates.get(code, 0.0))
		if rate == 0.0 or not _eligible(sim, code, event, payload):
			continue
		var roll := _roll(code)
		if roll >= rate or roll / rate >= best:
			continue
		best = roll / rate
		selected = FaultDraw.new()
		selected.event = EVENT
		selected.code = code
		selected.u = roll
		selected.p[code] = rate
	if selected != null:
		var code := selected.code
		var profile := "BA" if code == "JAM" else code
		var variant: String = VARIANTS.get(code, "")
		if variant.is_empty():
			selected.cause_id = FaultEffects.cause_ids(code)[0]
			selected.variant_index = 0
		else:
			var choice := FaultEffects.find_variant(profile, variant)
			selected.cause_id = str(choice["cause_id"])
			selected.variant_index = int(choice["variant_index"])
		if code in ["70", "74", "J1"]:
			_home_trial = selected
			return null
	return selected


## Consumed immediately before the controller samples the matching return.
## Until this point the last completed A/SM sample remains valid for an
## operator pause, loss of power or a stop in an unrelated subsystem.
func home_contact(sim: LaneSimulation, payload: Dictionary) -> FaultDraw:
	if _home_trial == null:
		return null
	var draw := _home_trial
	var target: StringName = payload["component_id"]
	var action: StringName = payload["action"]
	if draw.code == "74":
		if target != NexgenCycle.SWEEP or action != &"sweep_once":
			return null
	elif target != NexgenCycle.TABLE or action not in [&"lower_to_set", &"respot"]:
		return null
	_home_trial = null
	if sim.state() != &"running" or sim.safety.is_isolated() or sim.diagnostics.is_case_open():
		return null
	return draw if _eligible(sim, draw.code, opportunity_for(draw.code), {"uses_tongs": action == &"respot"}) else null


func activated(sim: LaneSimulation, payload: Dictionary, draw: FaultDraw) -> void:
	var code := draw.code
	var profile := "BA" if code == "JAM" else code
	var effect: Dictionary = FaultEffects.variants(profile, draw.cause_id)[draw.variant_index][0]
	var row := {
		"number": number, "shared": _resource(code) == "accelerator",
		"clock_ms": sim.clock_ms, "opportunity": str(payload["opportunity"]),
		"code": code, "probability": draw.p[code], "roll": draw.u,
		"cause_id": draw.cause_id, "variant_id": FaultEffects.variant_id(profile, draw.cause_id, draw.variant_index),
		"component_id": str(effect["component_id"]), "condition": label_for(code),
		"sensor_id": sensor_for(code), "sensor_state": "",
		"detected_code": "", "detected_ms": -1, "resolved": false, "resolved_ms": -1,
	}
	if code == "JAM" and payload.has("feed_side"):
		row["feed_lane"] = number + int(payload.feed_side)
	if history.size() >= HISTORY_LIMIT:
		for i: int in history.size():
			if history[i]["resolved"]:
				history.remove_at(i)
				break
	history.append(row)
	_pending[code] = row
	_last_activation[code] = sim.clock_ms


func _reading(sim: LaneSimulation, code: String, sensor: String) -> String:
	match code:
		"BA":
			return str(sim.store.get_field(sensor, ComponentStore.FIELD_CONNECTION))
		"JAM":
			return "thermal trip" if sim.accelerator.thermal_open() else "blocked, protection closed"
		"EJ":
			return "no EC pulse for 6 s" if sim.displayed_code() == code else "awaiting EC pulse"
	if NexgenCycle.is_interruption(code):
		var readings := PackedStringArray()
		for id: StringName in [NexgenCycle.A, NexgenCycle.G, NexgenCycle.SM, NexgenCycle.ST]:
			readings.append(str(sim.store.get_field(id, ComponentStore.FIELD_SENSOR_STATE)))
		return "/".join(readings)
	var value := str(sim.store.get_field(sensor, ComponentStore.FIELD_SENSOR_STATE))
	if NexgenCycle.is_detector_test(code) and sim.displayed_code() == code:
		return "unchanged (%s)" % value
	return value


## Capture the observed failure, then preserve it through repair, power loss
## and verification. Do not reveal a code before the controller displays it.
func observe(sim: LaneSimulation) -> void:
	for code: String in _pending.keys():
		var row: Dictionary = _pending[code]
		var display := "BA" if code == "JAM" else code
		if row["sensor_state"] == "" or (row["detected_code"] == "" and sim.displayed_code() == display):
			row["sensor_state"] = _reading(sim, code, str(row["sensor_id"]))
		if row["detected_code"] == "" and sim.displayed_code() == display:
			row["detected_code"] = display
			row["detected_ms"] = sim.clock_ms
		# A pre-trip obstruction can be cleared without ever opening a CPU case.
		if row["detected_code"] == "":
			if code == "JAM" and not sim.accelerator.blocked():
				_resolve(code, sim.clock_ms)
			elif code in ["EL", "EJ"] and sim.faults.active_fault_for(code) == null:
				_resolve(code, sim.clock_ms)


## A cold jam can outlive a stop on its owner. The other pinsetter keeps
## driving the motor and can be the only panel to show and verify BA.
## This updates history without replacing the owner's unrelated case.
func observe_partner(owner: LaneSimulation, partner: LaneSimulation) -> void:
	if not _pending.has("JAM"):
		return
	var row: Dictionary = _pending["JAM"]
	if row["detected_code"] == "" and partner.displayed_code() == "BA" and owner.accelerator.thermal_open():
		row["sensor_state"] = _reading(owner, "JAM", str(row["sensor_id"]))
		row["detected_code"] = "BA"
		row["detected_ms"] = owner.clock_ms
	if row["detected_code"] == "" or owner.accelerator.blocked() or owner.accelerator.latched:
		return
	if owner.diagnostics.is_case_open() and owner.diagnostics.case_code == "BA":
		return
	if partner.diagnostics.case_code == "BA" and partner.diagnostics.verification_status == DiagnosticEngine.STATUS_PASSED:
		_resolve("JAM", owner.clock_ms)


## Verify only the repaired case. A second fault can stop the machine on
## the same restart, and must retain its own open history entry.
func verified(sim: LaneSimulation, displayed: String) -> void:
	for code: String in _pending.keys():
		if _pending[code]["detected_code"] != displayed:
			continue
		var cleared := not sim.accelerator.blocked() if code == "JAM" else sim.faults.active_fault_for(code) == null
		if cleared:
			_resolve(code, sim.clock_ms)


func _resolve(code: String, clock_ms: int) -> void:
	var row: Dictionary = _pending[code]
	row["resolved"] = true
	row["resolved_ms"] = clock_ms
	_pending.erase(code)


func snapshot() -> Dictionary:
	var states := {}
	for code: String in _streams:
		states[code] = str(_streams[code].state)
	return {
		"configured": configured, "enabled": enabled, "number": number, "seed": str(seed_value),
		"rates": rates.duplicate(), "cooldown_ms": cooldown_ms, "streams": states,
		"drive_wear": drive_wear,
		"last_activation": _last_activation.duplicate(), "history": history.duplicate(true),
		"home_trial": _home_trial.to_dict() if _home_trial != null else {},
	}
