extends GutTest
## Events reaching the core (Track 3 tests): every "* -> core" input of docs/EVENTS.md, emitted on
## the EventBus with a valid payload, lands in the lane simulation's event_log (LaneController is
## the only forwarder), and the bowling events reach Scoring.
##
## A bare LaneController (no scene) keeps the scene's own listeners out of the event log. Its game
## clock is stopped here (clock_running false), so its EC chain model sends no elevator_pulsed of
## its own between two emitted events: each test counts exactly the events it emits.

## One valid payload per input event, in emission order (a sequence the core accepts).
const PAYLOADS: Array = [
	["ball_released", [&"ball_14lb", 14.0]],
	["foul_detected", []],
	["gutter_entered", [&"left"]],
	["ball_detected", []],
	["pins_settled", [1023]],
	["ball_returned", [&"ball_14lb"]],
	["switch_changed", [&"table.switch_ts1", false]],
	["pin_count_pulsed", []],
	["elevator_pulsed", []],
	["pin_loaded", [3]],
	["motion_sampled", [&"table.assembly", &"lower_to_set", 500, 1000, false]],
	["motion_completed", [&"table.assembly", &"lower_to_set"]],
	["motion_blocked", [&"table.assembly", &""]],
	["timer_expired", [&"pin_load_90s"]],
	["stop_run_changed", [false]],
	["diagnostic_mode_changed", [&"machine_cycling", false]],
	["mechanic_stop_switch_changed", [false]],
	["controller_reset", []],
	["component_interacted", [&"table.swing_shaft", &"inspect", &""]],
	["main_power_switch_changed", [false]],
	["main_power_lockout_changed", [true]],
	["photosensor_restart_pressed", []],
	["safety_restart_pressed", []],
	["emergency_stop_changed", [true]],
]
## Headings of the input tables of docs/EVENTS.md (a heading may carry a suffix).
const INPUT_SECTIONS: PackedStringArray = ["## Physics → core", "## Sensors and timers → core", "## Operator → core"]

var lane: LaneController = null
var delivered: Array = []
var scored: Array = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	delivered = []
	scored = []
	lane = LaneController.new()
	lane.clock_running = false
	add_child_autofree(lane)
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.frame_scored.connect(_on_frame_scored)


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery_recorded)
	EventBus.frame_scored.disconnect(_on_frame_scored)
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _on_delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	delivered.append([frame, ball, pinfall, foul, next_mask, game_over])


func _on_frame_scored(frame: int, frame_score: int, total: int) -> void:
	scored.append([frame, frame_score, total])


func _emit(event: String, args: Array) -> void:
	var call_args: Array = [StringName(event)]
	call_args.append_array(args)
	Callable(EventBus, &"emit_signal").callv(call_args)


## The input event names of docs/EVENTS.md, read from the contract file itself.
func _contract_inputs() -> PackedStringArray:
	var path: String = ProjectSettings.globalize_path("res://").path_join("../docs/EVENTS.md").simplify_path()
	assert_true(FileAccess.file_exists(path), "docs/EVENTS.md readable")
	var result: PackedStringArray = PackedStringArray()
	var in_input: bool = false
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		if line.begins_with("## "):
			in_input = false
			for section: String in INPUT_SECTIONS:
				if line.begins_with(section):
					in_input = true
			continue
		if in_input and line.begins_with("| `"):
			result.append(line.get_slice("`", 1))
	return result


func test_every_contract_input_has_a_payload_here() -> void:
	var contract: PackedStringArray = _contract_inputs()
	assert_eq(contract.size(), 24, "docs/EVENTS.md lists 24 inputs including live shaft feedback")
	var covered: PackedStringArray = PackedStringArray()
	for item: Array in PAYLOADS:
		covered.append(str(item[0]))
	for event: String in contract:
		assert_true(covered.has(event), "%s has a test payload" % event)
		assert_true(EventBus.has_signal(StringName(event)), "%s is an EventBus signal" % event)
	var core_inputs: PackedStringArray = LaneSimulation.input_event_names()
	covered.sort()
	core_inputs.sort()
	assert_eq(covered, core_inputs, "the core accepts exactly the contract inputs")


func test_every_input_on_the_bus_lands_in_the_event_log() -> void:
	for item: Array in PAYLOADS:
		var event: String = item[0]
		var args: Array = item[1]
		var before: int = lane.sim.event_log.size()
		_emit(event, args)
		assert_eq(lane.sim.last_event_error, "", "%s accepted" % event)
		assert_eq(lane.sim.event_log.size(), before + 1, "%s logged once" % event)
		var entry: Dictionary = lane.sim.event_log[lane.sim.event_log.size() - 1]
		assert_eq(str(entry["event"]), event)
		var spec: Dictionary = LaneSimulation.INPUT_EVENTS[StringName(event)]
		var payload: Dictionary = entry["payload"]
		assert_eq(payload.size(), spec.size(), "%s payload keys" % event)
		var i: int = 0
		for key: String in spec:
			assert_eq(payload[key], args[i], "%s.%s forwarded" % [event, key])
			i += 1


func test_bowling_events_reach_scoring() -> void:
	# A clean delivery: 7 pins down (pins 1, 2, 3, 5, 6, 8, 9 fall; 4, 7, 10 stand).
	var standing: int = (1 << 3) | (1 << 6) | (1 << 9)
	_emit("ball_released", [&"ball_14lb", 14.0])
	_emit("ball_detected", [])
	_emit("pins_settled", [standing])
	assert_eq(delivered.size(), 1, "the delivery was recorded")
	assert_eq(delivered[0], [1, 1, 7, false, standing, false])
	assert_eq(lane.scoring.rolls(), PackedInt32Array([7]))
	assert_eq(lane.last_delivery_error, "")
	# A foul on the second ball: the pins it knocked do not count (Scoring's rule).
	_emit("ball_released", [&"ball_14lb", 14.0])
	_emit("foul_detected", [])
	_emit("gutter_entered", [&"right"])
	_emit("pins_settled", [0])
	assert_eq(delivered.size(), 2)
	assert_eq(delivered[1][3], true, "the foul reached Scoring")
	assert_eq(delivered[1][2], 0)
	assert_eq(lane.scoring.current_frame(), 2)
	assert_eq(scored.size(), 1, "frame 1 was scored")
	assert_eq(scored[0], [1, 7, 7])
	# A pinsetter respot settle with no open delivery reaches the core only.
	var rolls_before: PackedInt32Array = lane.scoring.rolls()
	_emit("pins_settled", [1023])
	assert_eq(lane.scoring.rolls(), rolls_before, "no delivery without a release")
	var last: Dictionary = lane.sim.event_log[lane.sim.event_log.size() - 1]
	assert_eq(str(last["event"]), "pins_settled", "but the core heard it")


func test_an_invalid_payload_is_rejected_by_the_core() -> void:
	var before: int = lane.sim.event_log.size()
	_emit("pin_loaded", [11])
	assert_push_error("pin_loaded: position must be in 1..10")
	assert_eq(lane.sim.event_log.size(), before, "nothing logged")
