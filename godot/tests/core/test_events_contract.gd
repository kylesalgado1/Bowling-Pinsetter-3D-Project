extends GutTest
## docs/EVENTS.md is the event contract: every input event is accepted by LaneSimulation with the
## documented payload keys, and every core -> scenes event is a LaneSimulation signal with the
## documented argument names (frame_scored belongs to Scoring and is not forwarded here).

const INPUT_SECTIONS: PackedStringArray = ["## Physics", "## Sensors and timers", "## Operator"]
const OUTPUT_SECTION: String = "## Core"
const NOT_FORWARDED: PackedStringArray = ["frame_scored"]


## section heading prefix -> {event name: PackedStringArray of payload key names}
func _parse() -> Dictionary:
	var text: String = FileAccess.get_file_as_string("res://docs/EVENTS.md")
	assert_false(text.is_empty(), "res://docs/EVENTS.md is readable")
	var result: Dictionary = {}
	var section: String = ""
	var regex: RegEx = RegEx.create_from_string("^\\|\\s*`([a-z_]+)`\\s*\\|([^|]*)\\|")
	var key_regex: RegEx = RegEx.create_from_string("([a-z_0-9]+):\\s*[A-Za-z]+")
	for line: String in text.split("\n"):
		if line.begins_with("## "):
			section = line
			result[section] = {}
			continue
		var found: RegExMatch = regex.search(line)
		if found == null or section.is_empty():
			continue
		var keys: PackedStringArray = PackedStringArray()
		for key_match: RegExMatch in key_regex.search_all(found.get_string(2)):
			keys.append(key_match.get_string(1))
		(result[section] as Dictionary)[found.get_string(1)] = keys
	return result


func _events_in(parsed: Dictionary, prefix: String) -> Dictionary:
	var events: Dictionary = {}
	for section: String in parsed:
		if section.begins_with(prefix):
			events.merge(parsed[section] as Dictionary)
	return events


func test_every_input_event_is_accepted_with_its_payload_keys() -> void:
	var parsed: Dictionary = _parse()
	var documented: Dictionary = {}
	for prefix: String in INPUT_SECTIONS:
		documented.merge(_events_in(parsed, prefix))
	assert_eq(documented.size(), 24, "6 physics + 8 sensor/timer + 5 operator + 5 GS-X safety controller events")
	var accepted: PackedStringArray = LaneSimulation.input_event_names()
	for event: String in documented:
		assert_true(accepted.has(event), "LaneSimulation accepts %s" % event)
		var spec: Dictionary = LaneSimulation.INPUT_EVENTS[StringName(event)]
		var keys: PackedStringArray = PackedStringArray()
		for key: Variant in spec:
			keys.append(str(key))
		assert_eq(keys, documented[event], "payload keys of %s" % event)
	for event: String in accepted:
		assert_true(documented.has(event), "%s is documented" % event)


func test_every_output_event_is_a_signal_with_its_arguments() -> void:
	var outputs: Dictionary = _events_in(_parse(), OUTPUT_SECTION)
	assert_eq(outputs.size(), 12)
	var signals: Dictionary = {}
	for sig: Dictionary in LaneSimulation.new(CoreTestSupport.data(), 1).get_signal_list():
		var args: PackedStringArray = PackedStringArray()
		for arg: Dictionary in sig["args"]:
			args.append(str(arg["name"]))
		signals[str(sig["name"])] = args
	for event: String in outputs:
		if NOT_FORWARDED.has(event):
			assert_false(signals.has(event), "%s is emitted by Scoring, not declared here" % event)
			continue
		assert_true(signals.has(event), "LaneSimulation declares %s" % event)
		assert_eq(signals.get(event, PackedStringArray()), outputs[event], "arguments of %s" % event)


func test_every_accepted_event_runs() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1, &"free_bowling")
	var payloads: Dictionary = {
		&"ball_released": {"ball_id": &"b", "weight_lb": 14.0},
		&"gutter_entered": {"side": &"left"},
		&"pins_settled": {"standing_mask": 1023},
		&"ball_returned": {"ball_id": &"b"},
		&"switch_changed": {"component_id": &"sweep.switch_g", "closed": true},
		&"pin_loaded": {"position": 7},
		&"motion_sampled": {"component_id": &"sweep.assembly", "action": &"sweep_once", "phase": 0, "travel": 0, "stalled": false},
		&"motion_completed": {"component_id": &"sweep.assembly", "action": &"sweep"},
		&"motion_blocked": {"component_id": &"table.assembly", "blocker_id": &""},
		&"timer_expired": {"timer_id": &"pin_load_90s"},
		&"stop_run_changed": {"run": false},
		&"mechanic_stop_switch_changed": {"on": true},
		&"diagnostic_mode_changed": {"mode": &"off", "enable_50_err": false},
		&"component_interacted": {"component_id": &"nexgen.diagnostic_display", "interaction": &"inspect", "tool": &""},
		&"main_power_switch_changed": {"on": true},
		&"main_power_lockout_changed": {"locked": false},
		&"emergency_stop_changed": {"pressed": false},
	}
	for event: String in LaneSimulation.input_event_names():
		sim.handle_event(StringName(event), payloads.get(StringName(event), {}))
		assert_eq(sim.last_event_error, "", event)
	assert_eq(sim.event_log.size(), 24)
	assert_eq(sim.faults.active_faults.size(), 0, "free_bowling: multiplier 0, no faults")
