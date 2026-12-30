extends GutTest
## What the player sees of the assistant's actions on the real main scene: the names in the hall, the
## list of what is on the screen, the past stops of a lane, one contact over time and the strip of a cycle.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const TS1: String = "table.switch_ts1"
const SM: String = "sweep.switch_sm"
const MOTOR: String = "sweep.motor"

var center: BowlingCenter = null
var web: FakeBackend = null
var ui: UiRoot = null
var actions: AssistantActions = null
var station: Workstation = null
var panel: AssistantPanel = null
var labels: PartLabels = null
var lane: LaneController = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	web = FakeBackend.new()
	add_child_autofree(web)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	center.assistant.backend_url_override = DEAD_URL
	ui = UiRoot.find(get_tree())
	ui.close_all()
	station = ui.panel("workstation") as Workstation
	panel = ui.panel("assistant_panel") as AssistantPanel
	panel.set_expanded(true)
	labels = ui.panel("part_labels") as PartLabels
	actions = center.actions
	lane = center.lane.controller
	await wait_process_frames(2)


func after_each() -> void:
	center = null
	await wait_physics_frames(1)
	Config.set_assistance_level(&"beginner")
	ComponentRegistry.clear()


func _show(name_: String, arguments: Dictionary = {}) -> void:
	assert_eq(actions.show_action({"name": name_, "arguments": arguments}, 1, ""), "", "%s %s" % [name_, arguments])


func _until(done: Callable, limit_ms: int = 6000) -> bool:
	var end: int = Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < end:
		if done.call():
			return true
		await get_tree().process_frame
	return bool(done.call())


## The labels in the hall as they stand now: [lane, name, reading].
func _tags() -> Array:
	labels._look()
	return labels.tags.map(func(tag: PartLabels.Tag) -> Array: return [tag.code, tag.caption, tag.state])


func _printed(key: int) -> String:
	(station.panels[key] as StationPanel).queue_redraw()
	await wait_process_frames(2)
	return "\n".join((station.panels[key] as StationPanel).printed)


# --- names in the hall --------------------------------------------------------------------------

func test_a_mark_has_a_name() -> void:
	assert_eq(_tags(), [])
	_show("highlight_component", {"component_id": MOTOR, "lane_id": 3})
	_show("highlight_sensor", {"sensor_id": SM, "lane_id": 2})
	assert_eq(_tags(), [["LANE 3", "Sweep motor", ""], ["LANE 2", "Sweep motor switch \"SM\"", lane.sensor_reading(StringName(SM), 2)]])
	for tag: PartLabels.Tag in labels.tags:
		assert_eq(tag.color, UiTheme.ACCENT)
	assert_true(ComponentRegistry.world_aabb(StringName(MOTOR + "@3")).grow(0.01).has_point(labels.tags[0].place()), "the label points at the motor of lane 3")
	assert_eq(labels.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	assert_eq(labels.get_index(), 0, "under every panel")
	actions.take_back_all()
	assert_eq(_tags(), [])


## Ten pin holders are one thing: one label, one button in the answer, one line in the list.
func test_a_kind_of_part_has_one_name() -> void:
	for n: int in range(1, 11):
		_show("highlight_component", {"component_id": "table.pinholder.%02d" % n, "lane_id": 2})
	assert_eq(_tags(), [["LANE 2", "10 × Pin holder", ""]])
	assert_eq(labels.tags[0].nodes.size(), 10)
	assert_eq(panel.on_screen.words, PackedStringArray(["10 × Pin holder, lane 2"]))
	_show("open_lane_dashboard", {"lane_id": 4})
	assert_eq(panel.on_screen.words, PackedStringArray(["10 × Pin holder, lane 2", "Readings, lane 4"]))
	assert_true(panel.on_screen.visible)
	(panel.on_screen.get_child(1) as Button).pressed.emit()
	assert_eq(_tags(), [], "one press takes the ten back")
	assert_eq(panel.on_screen.words, PackedStringArray(["Readings, lane 4"]))
	(panel.on_screen.get_child(1) as Button).pressed.emit()
	assert_false(panel.on_screen.visible, "nothing is left")
	assert_eq(station.panels[2].shown, StationPanel.HIDDEN)


## "Show me the sweep motor and the history of switch SM": the second must not hide the first.
func test_a_mark_behind_an_open_instrument() -> void:
	var eye: Camera3D = Camera3D.new()
	add_child_autofree(eye)
	eye.make_current()
	_show("highlight_component", {"component_id": MOTOR, "lane_id": 2})
	labels._look()
	# The picture of a run without a window is square, so the part is brought to its upper half.
	eye.look_at_from_position(labels.tags[0].place() + Vector3(0.0, 0.4, -4.0), labels.tags[0].place() - Vector3(0.0, 1.4, 0.0))
	await wait_process_frames(2)
	assert_eq(labels.plates.size(), 1)
	var spot: Vector2 = eye.unproject_position(labels.tags[0].place())
	assert_lt(labels.plates[0].spot.distance_to(spot), 1.0, "in sight, so the ring is on the part")
	_show("show_sensor_timeline", {"sensor_id": SM, "lane_id": 2})
	await wait_process_frames(2)
	labels._look()
	await wait_process_frames(2)
	var open: Rect2 = (station.panels[5] as StationPanel).get_global_rect()
	assert_true(open.has_point(spot), "the instrument lies over the part: %s %s" % [open, spot])
	assert_eq(labels.plates.size(), 1)
	assert_eq(labels.plates[0].spot.x, open.position.x - PartLabels.ARROW_GAP, "an arrow beside it shows the way")
	assert_lte(labels.plates[0].rect.end.x, open.position.x)
	actions.take_back({"name": "show_sensor_timeline", "arguments": {"sensor_id": SM, "lane_id": 2}}, 1)
	labels._look()
	await wait_process_frames(2)
	assert_lt(labels.plates[0].spot.distance_to(spot), 1.0)


func test_the_list_takes_all_back() -> void:
	for id: String in [MOTOR, SM, "sweep.motor_brake", "elevator.switch_ec", "tower.switch_ts2", "table.switch_a"]:
		_show("highlight_component", {"component_id": id})
	var texts: Array = panel.on_screen.get_children().slice(1).map(func(button: Node) -> String: return (button as Button).text)
	assert_eq(texts.size(), ShownStrip.MAX_SHOWN + 1)
	assert_eq(texts.back(), "Take all 6 back", "the sixth has no room of its own")
	(panel.on_screen.get_children().back() as Button).pressed.emit()
	assert_eq([_tags(), panel.on_screen.visible], [[], false])


func test_short_names() -> void:
	assert_eq(PartNames.of(&"table.switch_ts1@3"), "Jam switch TS1")
	assert_eq(PartNames.family(&"table.pinholder.03@2"), "table.pinholder")
	assert_eq(PartNames.family(&"sweep.motor"), "")
	assert_eq(PartNames.of_all(PackedStringArray(["table.pinholder.03"])), "Pin holder 3")
	assert_eq(PartNames.lane_words(&"sweep.motor@4"), "LANE 4")
	var shared: StringName = ComponentRegistry.mounted_id(&"nexgen.controller", 2)
	assert_eq(shared, &"nexgen.controller", "one controller for the pair")
	assert_eq(PartNames.lane_words(shared), "LANES 1+2")
	for id: String in Config.core_data().components:
		assert_false(PartNames.of(StringName(id)).is_empty(), id)


## At Beginner the mechanic's own yellow marker names the part to check next. It gets no second name.
func test_a_possible_cause_is_named_once() -> void:
	assert_true(lane.inject_variant("J1", "pin_in_table"), lane.last_event_error())
	PlayerController.find(get_tree()).set_role(PlayerController.ROLE_MECHANIC)
	await wait_seconds(0.5)
	_show("show_diagnostic_overlay", {"lane_id": 1})
	var marked: PackedStringArray = HighlightService.find(get_tree()).ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SUSPECTED)
	var tags: Array = _tags()
	assert_gt(tags.size(), 0)
	var named: PackedStringArray = labels._named_by_the_mechanic()
	for tag: PartLabels.Tag in labels.tags:
		assert_eq(tag.color, UiTheme.WARN_COLOR)
		for id: String in marked:
			if tag.nodes.has(ComponentRegistry.node_of(StringName(id))) and tag.nodes.size() == 1:
				assert_false(named.has(id), "%s has two names" % id)


# --- the past stops -----------------------------------------------------------------------------

func _stops(session: String) -> String:
	return JSON.stringify({"lane_id": 2, "more": false, "faults": [
		{"session_id": session, "lane_id": 2, "code": "J1", "title": "Jam switch TS1", "sim_ms": 400000, "recorded_at": "2026-12-24T11:30:05.250000Z", "resolved_at": null, "resolved_sim_ms": null},
		{"session_id": "older", "lane_id": 2, "code": "EJ", "title": "Elevator jam", "sim_ms": 100000, "recorded_at": "2026-12-20T20:01:00Z", "resolved_at": "2026-12-20T20:05:00Z", "resolved_sim_ms": 305000},
		{"session_id": "older", "lane_id": 2, "code": "J1", "title": "Jam switch TS1", "sim_ms": 20000, "recorded_at": "2026-12-20T19:59:00Z", "resolved_at": null, "resolved_sim_ms": null},
	]})


func test_the_stops_of_every_session() -> void:
	center.chat.forced = true
	center.chat.url_override = web.url()
	web.faults[2] = _stops(str(center.telemetry.session["id"]))
	_show("show_fault_history", {"lane_id": 2})
	var list: StopList = station.panels[6].get(&"_list")
	assert_true(await _until(func() -> bool: return list.whole), "the history arrived")
	assert_eq(web.faults_asked[0], 2)
	var words: String = await _printed(6)
	for part: String in ["Stops of lane 02", "Every session: J1 ×2, EJ ×1", "not repaired yet", "repaired after 3:25", "no repair recorded"]:
		assert_string_contains(words, part)
	station.set_size_of(station.panels[6], StationPanel.SHEET)
	assert_string_contains(await _printed(6), "a repair counts once a restart test has passed")
	# Another lane is asked for anew, and what the backend cannot tell comes from this session.
	station.choose_lane(3)
	assert_true(await _until(func() -> bool: return web.faults_asked.has(3) and list.known), "lane 3 was asked for")
	assert_string_contains(await _printed(6), "No stop in this session. The history of the others is away")
	actions.take_back_all()
	assert_eq(station.panels[6].about, "", "the log is a log again")


func test_the_stops_without_the_history() -> void:
	assert_true(lane.inject_variant("J1", "pin_in_table"), lane.last_event_error())
	await wait_seconds(0.5)
	_show("show_fault_history", {"lane_id": 1})
	assert_true(await _until(func() -> bool: return (station.panels[6].get(&"_list") as StopList).known))
	var words: String = await _printed(6)
	assert_string_contains(words, "This session only, the history is away: J1 ×1")
	assert_string_contains(words, "not repaired yet")
	# What is no answer is treated like none.
	center.chat.forced = true
	center.chat.url_override = web.url()
	for rubbish: String in ["", "[]", "{\"faults\": [7, null]}", "not json"]:
		web.faults[1] = rubbish
		var asked: int = web.faults_asked.size()
		(station.panels[6].get(&"_list") as StopList).look(1)
		assert_true(await _until(func() -> bool: return web.faults_asked.size() > asked))
		await wait_process_frames(6)
		assert_false((await _printed(6)).is_empty(), rubbish)


# --- contacts and cycles over time --------------------------------------------------------------

func test_a_contact_and_a_cycle_over_time() -> void:
	_show("show_cycle_timeline", {"lane_id": 1})
	assert_string_contains(await _printed(7), "No cycle has run in this session.")
	assert_eq(center.lane.cycles[0].running, false)
	center.lane.cycles[0].run_cycle(1023, true, true)
	assert_true(await _until(func() -> bool: return center.telemetry.lane(1).cycles.size() == 1, 60000), "one cycle ran")
	var words: String = await _printed(7)
	for part: String in ["Table", "Sweep", "Elevator", "0 s", "4 s"]:
		assert_string_contains(words, part)
	var figures: GDScript = load("res://scripts/ui/workstation/lane_figures.gd") as GDScript
	var shown: Dictionary = figures.call(&"cycle_shown", station.panels[7], 1)
	assert_eq([shown["running"], shown["result"]], [false, ""])
	assert_eq(int(shown["end_ms"]) - int(shown["start_ms"]), int(center.telemetry.lane(1).cycles[0]["duration_ms"]))
	assert_eq(figures.call(&"cycle_before", station.panels[7], 1), {}, "there is none before the first")
	# One contact, with the drive that works it. It changed as often as the recorder has seen.
	_show("show_sensor_timeline", {"sensor_id": SM, "lane_id": 1})
	var edges: Array = center.telemetry.lane(1).edges[StringName(SM)]
	var closed: int = edges.slice(1).filter(func(edge: Array) -> bool: return edge[1]).size()
	assert_gt(closed, 0, "the sweep has turned")
	words = await _printed(5)
	assert_string_contains(words, "Sweep motor switch \"SM\"")
	assert_string_contains(words, "Closed %s in the last 30 s" % ("once" if closed == 1 else "%d times" % closed))
	assert_string_contains(words, "Sweep")
	assert_eq(station.panels[5].subtitle(), "Lane 01")
	station.set_size_of(station.panels[5], StationPanel.HIDDEN)
	assert_eq(station.panels[5].about, "", "put away, the instrument forgets the contact")
