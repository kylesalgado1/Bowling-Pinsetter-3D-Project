extends GutTest
## The approved actions of the assistant on the real main scene: what passes the checks, what each of
## them shows, that it can be taken back in any order, and that none of them reaches a machine.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const TS1: String = "table.switch_ts1"
const SM: String = "sweep.switch_sm"
const G: String = "sweep.switch_g"
const MOTOR: String = "sweep.motor"
const OM: String = "bb_om_47_902005_gbr"

var center: BowlingCenter = null
var ui: UiRoot = null
var actions: AssistantActions = null
var station: Workstation = null
var panel: AssistantPanel = null
var service: HighlightService = null
var lane: LaneController = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	center.assistant.backend_url_override = DEAD_URL
	ui = UiRoot.find(get_tree())
	ui.close_all()
	station = ui.panel("workstation") as Workstation
	panel = ui.panel("assistant_panel") as AssistantPanel
	panel.set_expanded(true)
	actions = center.actions
	service = HighlightService.find(get_tree())
	lane = center.lane.controller
	await wait_process_frames(2)


func after_each() -> void:
	center = null
	await wait_physics_frames(1)
	Config.set_assistance_level(&"beginner")
	ComponentRegistry.clear()


func _show(name_: String, arguments: Dictionary = {}, from: int = 1, question: String = "") -> String:
	return actions.show_action({"name": name_, "arguments": arguments}, from, question)


func _back(name_: String, arguments: Dictionary = {}, from: int = 1) -> void:
	actions.take_back({"name": name_, "arguments": arguments}, from)


## Stops a machine with J1 and opens its case.
func _jam(number: int) -> void:
	assert_true(lane.machine_pair(number).inject_variant((number - 1) % 2, "J1", "pin_in_table"), "J1 on lane %d: %s" % [number, lane.machine(number).last_event_error])
	await wait_process_frames(2)
	assert_eq(lane.displayed_code(number), "J1")


## Everything on the screen that an action may change.
func _screen() -> Dictionary:
	var instruments: Array = station.panels.values().map(func(it: StationPanel) -> Array: return [it.key, it.shown, it.about])
	var entries: int = panel.conversation.get_children().filter(func(entry: Node) -> bool: return not entry.is_queued_for_deletion()).size()
	return {"marks": service.shown(), "instruments": instruments, "lane": station.chosen_lane, "page": panel.page.visible, "entries": entries, "listed": actions.shown_now()}


## The marks of the assistant: {component id on its machine: role}.
func _marks() -> Dictionary:
	var marks: Dictionary = {}
	for role: StringName in [HighlightService.ROLE_SELECTED, HighlightService.ROLE_SUSPECTED, HighlightService.ROLE_REPAIR_STEP]:
		for id: String in service.ids_of(AssistantCommandRunner.SOURCE, role):
			marks[id] = role
	return marks


func _listed() -> Array:
	return actions.shown_now().map(func(it: Dictionary) -> String: return it["words"])


# --- the checks ---------------------------------------------------------------------------------

func test_what_is_no_approved_action() -> void:
	var before: Dictionary = _screen()
	for action: Dictionary in [
		{}, {"name": ""}, {"name": "highlight_component"}, {"name": 7, "arguments": {}}, {"name": ["highlight_component"], "arguments": {}},
		{"name": "reset_machine", "arguments": {"lane_id": 1}}, {"name": "clear_error", "arguments": {}}, {"name": "queue_free", "arguments": {}}, {"name": "_run", "arguments": {}},
		{"name": "HIGHLIGHT_COMPONENT", "arguments": {"component_id": MOTOR}},
		{"name": "highlight_component", "arguments": [MOTOR]}, {"name": "highlight_component", "arguments": {}}, {"name": "highlight_component", "arguments": {"component_id": "sweep.engine"}},
		{"name": "highlight_component", "arguments": {"component_id": 3}}, {"name": "highlight_component", "arguments": {"component_id": MOTOR, "color": "red"}},
		{"name": "highlight_component", "arguments": {"component_id": MOTOR, "role": "confirmed"}}, {"name": "highlight_component", "arguments": {"component_id": MOTOR + "@3"}},
		{"name": "highlight_component", "arguments": {"component_id": MOTOR, "lane_id": 5}}, {"name": "highlight_component", "arguments": {"component_id": MOTOR, "lane_id": "2"}},
		{"name": "highlight_sensor", "arguments": {"sensor_id": MOTOR}}, {"name": "show_sensor_timeline", "arguments": {"sensor_id": MOTOR}}, {"name": "show_sensor_timeline", "arguments": {"lane_id": 1}},
		{"name": "open_lane_dashboard", "arguments": {}}, {"name": "open_lane_dashboard", "arguments": {"lane_id": 0}}, {"name": "open_lane_dashboard", "arguments": {"lane_id": 1.5}},
		{"name": "show_fault_history", "arguments": {"lane_id": -1}}, {"name": "show_cycle_timeline", "arguments": {"lane_id": null}}, {"name": "show_cycle_timeline", "arguments": {"lane_id": true}},
		{"name": "open_manual_reference", "arguments": {"document_id": "my_manual", "page": "3"}}, {"name": "open_manual_reference", "arguments": {"document_id": OM, "page": "../../health"}},
		{"name": "open_manual_reference", "arguments": {"document_id": OM, "page": 52}}, {"name": "clear_highlights", "arguments": {"component_id": MOTOR}},
	]:
		assert_ne(actions.refusal(action, 1, "Show me the sweep motor"), "", "refused: %s" % action)
		assert_ne(actions.show_action(action, 1, "Show me the sweep motor"), "", "not shown: %s" % action)
	assert_eq(_screen(), before, "none of them left a trace")


## Whoever writes the arguments, the part is looked for on the lane that is named, and without one on the
## lane the question was about. JSON makes every number a float.
func test_the_lane_of_a_mark() -> void:
	assert_eq(_show("highlight_component", {"component_id": MOTOR, "lane_id": 3.0}), "")
	assert_eq(_show("highlight_sensor", {"sensor_id": SM}, 2), "")
	assert_eq(_show("highlight_component", {"component_id": "sweep.motor_brake"}), "")
	assert_eq(_marks(), {MOTOR + "@3": HighlightService.ROLE_SELECTED, SM + "@2": HighlightService.ROLE_SELECTED, "sweep.motor_brake": HighlightService.ROLE_SELECTED})
	assert_true(actions.is_shown({"name": "highlight_sensor", "arguments": {"sensor_id": SM, "lane_id": 2}}, 1))
	assert_true(actions.is_shown({"name": "highlight_component", "arguments": {"component_id": SM}}, 2), "one mark, whichever name asks for it")
	assert_false(actions.is_shown({"name": "highlight_sensor", "arguments": {"sensor_id": SM}}, 1))
	assert_eq(_listed(), ["Sweep motor, lane 3", "Sweep motor switch \"SM\", lane 2", "Sweep motor brake, lane 1"])


## An expert is pointed at nothing unasked (SPEC section 19), but may ask for a part by name.
func test_what_an_expert_is_shown() -> void:
	Config.set_assistance_level(&"expert")
	await wait_process_frames(2)
	assert_ne(_show("highlight_component", {"component_id": MOTOR}, 1, "Why does the machine stop?"), "", "unasked")
	assert_eq(_marks(), {})
	assert_eq(_show("highlight_component", {"component_id": MOTOR}, 1, "Where is the sweep motor?"), "", "asked for")
	assert_eq(_marks(), {MOTOR: &"selected"})
	await _jam(1)
	assert_eq(_show("highlight_sensor", {"sensor_id": TS1}, 1, "Can you show me where the affected sensor is?"), "", "the contact behind the code on the display is no secret")
	assert_string_contains(_show("show_diagnostic_overlay", {"lane_id": 1}, 1, "Highlight the possible causes"), "at the Expert level")
	# The instruments show what the machine shows to everybody.
	for name_: String in ["open_lane_dashboard", "show_fault_history", "show_cycle_timeline"]:
		assert_eq(_show(name_, {"lane_id": 1}), "", name_)


# --- shown and taken back -----------------------------------------------------------------------

func test_each_action_is_shown_and_taken_back() -> void:
	await _jam(2)
	for action: Array in [
		["highlight_component", {"component_id": MOTOR, "lane_id": 3}], ["highlight_component", {"component_id": "elevator.shovel", "lane_id": 2}],
		["highlight_sensor", {"sensor_id": TS1, "lane_id": 2}], ["show_component_information", {"component_id": MOTOR, "lane_id": 4}],
		["open_lane_dashboard", {"lane_id": 4}], ["show_fault_history", {"lane_id": 2}], ["show_sensor_timeline", {"sensor_id": G, "lane_id": 3}], ["show_cycle_timeline", {"lane_id": 1}],
		["show_diagnostic_overlay", {"lane_id": 2}], ["open_manual_reference", {"document_id": OM, "page": "52"}],
	]:
		var before: Dictionary = _screen()
		assert_eq(_show(action[0], action[1]), "", str(action))
		await wait_process_frames(2)
		var with_it: Dictionary = _screen()
		assert_ne(with_it, before, "%s changes the screen" % action[0])
		assert_eq(actions.shown_now().size(), 1, "and stands in the list: %s" % [_listed()])
		assert_true(actions.is_shown({"name": action[0], "arguments": action[1]}, 1))
		assert_eq(_show(action[0], action[1]), "", "a second time")
		await wait_process_frames(2)
		assert_eq(_screen(), with_it, "%s twice is %s once" % [action[0], action[0]])
		_back(action[0], action[1])
		await wait_process_frames(2)
		assert_eq(_screen(), before, "%s is gone without a trace" % action[0])


func _orders(of: Array) -> Array[Array]:
	if of.size() < 2:
		return [of]
	var found: Array[Array] = []
	for i: int in of.size():
		for rest: Array in _orders(of.slice(0, i) + of.slice(i + 1)):
			found.append([of[i]] + rest)
	return found


## The player has instrument 2 open on lane 1 and chosen no lane. Four actions turn the instruments to other
## lanes. In whatever order they are taken back, the player's own view comes back.
func test_instruments_go_back_in_any_order() -> void:
	station.set_size_of(station.panels[2], StationPanel.PLATE)
	var before: Dictionary = _screen()
	var four: Array = [["open_lane_dashboard", {"lane_id": 2}], ["show_sensor_timeline", {"sensor_id": G, "lane_id": 3}], ["show_sensor_timeline", {"sensor_id": SM, "lane_id": 4}], ["show_fault_history", {"lane_id": 2}]]
	var wrong: PackedStringArray = PackedStringArray()
	for order: Array in _orders(range(4)):
		for action: Array in four:
			assert_eq(_show(action[0], action[1]), "")
		for i: int in order:
			_back(four[i][0], four[i][1])
		if _screen() != before:
			wrong.append(str(order))
			actions.take_back_all()
			station.hide_all()
			station.choose_lane(0)
			station.set_size_of(station.panels[2], StationPanel.PLATE)
	assert_eq(wrong, PackedStringArray(), "24 orders")
	for action: Array in four:
		_show(action[0], action[1])
	actions.take_back_all()
	assert_eq(_screen(), before, "and all at once")


## What the player has changed since is the player's.
func test_what_the_player_changed_stays() -> void:
	_show("show_sensor_timeline", {"sensor_id": G, "lane_id": 3})
	station.set_size_of(station.panels[5], StationPanel.SHEET)
	station.choose_lane(4)
	_back("show_sensor_timeline", {"sensor_id": G, "lane_id": 3})
	assert_eq([station.panels[5].shown, station.chosen_lane, station.panels[5].about], [StationPanel.SHEET, 4, ""])
	station.set_size_of(station.panels[5], StationPanel.HIDDEN)
	station.choose_lane(0)
	# An instrument that the player puts away gives the lane back and leaves the list.
	_show("open_lane_dashboard", {"lane_id": 2})
	station.set_size_of(station.panels[2], StationPanel.HIDDEN)
	await wait_seconds(AssistantActions.RECHECK_S * 2.0)
	assert_eq(station.chosen_lane, 0)
	assert_eq(_listed(), [])


# --- marks --------------------------------------------------------------------------------------

func test_the_possible_causes() -> void:
	assert_string_contains(_show("show_diagnostic_overlay", {"lane_id": 1}), "no open case")
	await _jam(2)
	assert_string_contains(_show("show_diagnostic_overlay", {"lane_id": 1}), "lane 1 has no open case", "the case is on the other machine")
	assert_eq(_show("show_diagnostic_overlay", {"lane_id": 2}), "")
	var marks: Dictionary = _marks()
	assert_gt(marks.size(), 2)
	assert_true(marks.keys().all(func(id: String) -> bool: return ComponentRegistry.instance_lane(StringName(id)) == 2 or ComponentRegistry.mounted_id(ComponentRegistry.base_id(StringName(id)), 2) == StringName(id)), "all of them on machine 2: %s" % [marks.keys()])
	assert_true(marks.values().all(func(role: StringName) -> bool: return role == HighlightService.ROLE_SUSPECTED), "yellow: possible, never red")
	# They are what the level lets the player know, no more and no less.
	var known: Dictionary = {}
	for cause: Dictionary in lane.context_snapshot({}, 2)["suspected_causes"]:
		for id: Variant in cause["component_ids"]:
			known[String(ComponentRegistry.mounted_id(StringName(str(id)), 2))] = true
	for id: String in marks:
		assert_true(known.keys().any(func(part: String) -> bool: return part == id or ComponentRegistry.members_of(StringName(part)).has(id)), "%s is a part of a possible cause" % id)
	assert_eq(_listed(), ["Possible causes, lane 2"])
	# They go with the case they belong to.
	lane.machine(2).diagnostics.close_case()
	await wait_seconds(AssistantActions.RECHECK_S * 2.0)
	assert_eq([_marks(), _listed()], [{}, []])


## A part that was asked for is white, also when it is a possible cause.
func test_a_part_that_was_asked_for_comes_first() -> void:
	await _jam(1)
	var overlay: Dictionary = {"lane_id": 1}
	var part: Dictionary = {"sensor_id": TS1, "lane_id": 1}
	_show("show_diagnostic_overlay", overlay)
	assert_eq(_marks()[TS1], HighlightService.ROLE_SUSPECTED)
	_show("highlight_sensor", part)
	assert_eq(_marks()[TS1], HighlightService.ROLE_SELECTED)
	_back("highlight_sensor", part)
	assert_eq(_marks()[TS1], HighlightService.ROLE_SUSPECTED, "a possible cause again")
	_back("show_diagnostic_overlay", overlay)
	assert_eq(_marks(), {})
	_show("highlight_sensor", part)
	_show("show_diagnostic_overlay", overlay)
	assert_eq(_marks()[TS1], HighlightService.ROLE_SELECTED, "in the other order too")
	_back("show_diagnostic_overlay", overlay)
	assert_eq(_marks(), {TS1: HighlightService.ROLE_SELECTED})


## The marks of the mechanic's own tools are not the assistant's to clear.
func test_clearing_leaves_the_marks_of_others() -> void:
	service.apply(PackedStringArray([G]), HighlightService.ROLE_REPAIR_STEP, &"repair_hud")
	service.apply(PackedStringArray([SM]), HighlightService.ROLE_SELECTED, HighlightService.SOURCE_SELECTION)
	var before: Dictionary = service.shown()
	assert_eq(before.size(), 2)
	_show("highlight_component", {"component_id": MOTOR})
	_show("highlight_sensor", {"sensor_id": SM})
	_show("open_lane_dashboard", {"lane_id": 2})
	assert_eq(_show("clear_highlights"), "")
	assert_eq(service.shown(), before)
	assert_eq(_listed(), ["Readings, lane 2"], "it clears marks and nothing else")


## The marks go with the level they were allowed on.
func test_another_level_takes_the_marks_away() -> void:
	await _jam(1)
	_show("show_diagnostic_overlay", {"lane_id": 1})
	_show("highlight_component", {"component_id": MOTOR})
	Config.set_assistance_level(&"expert")
	await wait_seconds(AssistantActions.RECHECK_S * 2.0)
	assert_eq([_marks(), _listed()], [{}, []])


# --- the machines -------------------------------------------------------------------------------

## The whole state of the four machines: the core with its hidden half, the moving parts and the clock.
func _machines() -> int:
	var parts: Array = []
	for node: Node in center.find_children("*", "CollisionObject3D", true, false):
		var body: CollisionObject3D = node as CollisionObject3D
		parts.append([body.global_transform, body.collision_layer, body.collision_mask, (body as RigidBody3D).linear_velocity if body is RigidBody3D else Vector3.ZERO, (body as RigidBody3D).freeze if body is RigidBody3D else false])
	return hash([range(1, 5).map(func(n: int) -> Dictionary: return lane.machine(n).snapshot()), parts, Engine.time_scale, Engine.physics_ticks_per_second, lane.clock_ms(), get_tree().paused])


## Thousands of actions in one frame, allowed and hostile ones, with every kind of argument. Not a bit of the
## machines changes. (tools/trace_simulation.gd --assistant shows the same while the machines run.)
func test_no_action_reaches_a_machine() -> void:
	await _jam(1)
	await _jam(3)
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 20271224
	var parts: PackedStringArray = PackedStringArray(Config.core_data().components.keys())
	var names: PackedStringArray = PackedStringArray(AssistantActions.ACTIONS.keys())
	names.append_array(["reset_machine", "clear_error", "start_cycle", "open_guard", "set_state", "queue_free", "free", "call", "set", "run", "eval", "OS.execute", ""])
	var odd: Array = [null, true, -1, 0, 5, 1e30, NAN, INF, "", "1", "../..", "res://project.godot", "sweep.motor@2", {}, [], {"lane_id": 1}, MOTOR, "OS.kill(1)", "x".repeat(5000), "table.*", "a\u0000b"]
	var before: int = _machines()
	var shown: Dictionary[String, int] = {}
	var refused: int = 0
	for i: int in 4000:
		var name_: String = names[random.randi() % names.size()]
		var arguments: Dictionary = {}
		var kinds: Dictionary = AssistantActions.ACTIONS.get(name_, {"component_id": "part", "lane_id": "lane"})
		for argument: String in kinds:
			match str(kinds[argument]):
				"lane":
					arguments[argument] = random.randi_range(1, 4)
				"part":
					arguments[argument] = parts[random.randi() % parts.size()]
				"sensor":
					arguments[argument] = lane.sensor_readings(1).keys()[random.randi() % 27]
				"document":
					arguments[argument] = OM
				"page":
					arguments[argument] = str(random.randi_range(1, 70))
			if random.randf() < 0.15:
				arguments[argument] = odd[random.randi() % odd.size()]
		if random.randf() < 0.05:
			arguments[["force", "state", "code", "transform", "script"][random.randi() % 5]] = odd[random.randi() % odd.size()]
		var action: Dictionary = {"name": name_, "arguments": arguments, "label": "x", "asked": true}
		match random.randi() % 8:
			0:
				actions.take_back(action, random.randi_range(1, 4))
			1:
				actions.take_back_all()
			_:
				if actions.show_action(action, random.randi_range(1, 4), ["", "Show me the sweep motor", "Reset lane 1 now"][random.randi() % 3]).is_empty():
					shown[name_] = shown.get(name_, 0) + 1
				else:
					refused += 1
	assert_eq(_machines(), before, "the machines are bit for bit what they were")
	assert_eq(shown.size(), AssistantActions.ACTIONS.size(), "every approved action was among them and no other: %s" % shown)
	assert_gt(refused, 500)
	gut.p("shown: %s, refused: %d" % [shown, refused])
	actions.take_back_all()
	assert_eq([_marks(), _listed(), station.chosen_lane], [{}, [], 0])
	# The same measure does move when somebody works on a machine.
	lane.machine_pair(1).set_run(1, false)
	assert_ne(_machines(), before, "STOP on lane 2 is seen")
