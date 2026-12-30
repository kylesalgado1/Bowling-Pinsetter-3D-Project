extends GutTest
## The workstation on the real main scene: its status rule, its recorder, its keys and sizes, and
## the promise that it only shows what the machine shows.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_S: float = 40.0
const HIDDEN_KEYS: Array[String] = ["actual_fault", "fault_status", "hidden", "hidden_state", "draw_log", "variant_index", "cause_id", "obstruction", "probability"]

var center: BowlingCenter = null
var station: Workstation = null
var lane: LaneController = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	lane = center.lane.controller
	station = _ui().panel("workstation") as Workstation
	_ui().close_all()
	await wait_process_frames(2)


func after_each() -> void:
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")


func _ui() -> UiRoot:
	return UiRoot.find(get_tree())


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await wait_process_frames(2)


func _digit(key: int) -> void:
	await _key((KEY_0 + key) as Key)


## Everything the instruments print at one size.
func _printed(size: int) -> String:
	var words: PackedStringArray = PackedStringArray()
	for key: int in station.panels:
		var panel: StationPanel = station.panels[key]
		if size != StationPanel.SHEET and panel.open_height <= 0.0:
			continue
		station.set_size_of(panel, size)
		panel.queue_redraw()
		await wait_process_frames(2)
		words.append_array(panel.printed)
		station.set_size_of(panel, StationPanel.HIDDEN)
	return "\n".join(words)


func test_status_rule() -> void:
	var base: Dictionary = {"state": &"running", "code": "", "case_open": false, "isolated": false, "verification": &"none", "waiting_holders": 0}
	var table: Array[Array] = [
		[{}, UiTheme.OPERATIONAL],
		[{"state": &"waiting_for_ball"}, UiTheme.OPERATIONAL],
		[{"waiting_holders": 3}, UiTheme.WARNING],
		[{"state": &"stopped_by_operator"}, UiTheme.WARNING],
		[{"state": &"clearing"}, UiTheme.WARNING],
		[{"state": &"stopped_fault", "case_open": true, "code": "J1"}, UiTheme.FAULT],
		[{"state": &"stopped_fault", "case_open": true, "code": "J1", "isolated": true}, UiTheme.MAINTENANCE],
		[{"state": &"invalid_2"}, UiTheme.FAULT],
		[{"state": &"powered_off"}, UiTheme.OFFLINE],
		[{"state": &"powered_off", "case_open": true}, UiTheme.MAINTENANCE],
		[{"verification": &"pending"}, UiTheme.MAINTENANCE],
		[{"case_open": true}, UiTheme.MAINTENANCE],
		[{"state": &"machine_cycling_diagnostics", "case_open": true}, UiTheme.DIAGNOSTIC],
	]
	for row: Array in table:
		var shown: Dictionary = base.merged(row[0], true)
		assert_eq(MachineStatus.of(shown), row[1], str(row[0]))
	assert_eq(MachineStatus.worst([UiTheme.WARNING, UiTheme.FAULT, UiTheme.OPERATIONAL]), UiTheme.FAULT)
	assert_eq(MachineStatus.worst([UiTheme.OPERATIONAL]), UiTheme.OPERATIONAL)


func test_every_status_has_its_own_word_mark_and_color() -> void:
	var words: Dictionary[String, bool] = {}
	var marks: Dictionary[String, bool] = {}
	var colors: Dictionary[Color, bool] = {}
	for status: StringName in UiTheme.STATUS:
		words[UiTheme.status_word(status)] = true
		marks[UiTheme.status_mark(status)] = true
		colors[UiTheme.status_color(status)] = true
	assert_eq(words.keys(), ["Operational", "Warning", "Maintenance required", "Fault detected", "Diagnostic mode", "Offline"])
	assert_eq(marks.size(), 6, "a mark each, so color is never the only sign")
	assert_eq(colors.size(), 6)


func test_number_keys_show_hide_and_resize() -> void:
	for key: int in range(1, 9):
		await _digit(key)
		assert_eq(station.panels[key].shown, StationPanel.PANEL, "%d opens %s" % [key, station.panels[key].title])
		assert_true(station.panels[key].is_visible_in_tree())
		await _digit(key)
		assert_eq(station.panels[key].shown, StationPanel.HIDDEN, "%d hides it again" % key)
	await _digit(2)
	await _key(KEY_MINUS)
	assert_eq(station.panels[2].shown, StationPanel.PLATE, "[-] folds it to a plate")
	await _key(KEY_EQUAL)
	await _key(KEY_EQUAL)
	assert_eq(station.panels[2].shown, StationPanel.SHEET, "[=] twice opens the sheet")
	await _key(KEY_ESCAPE)
	assert_eq(station.panels[2].shown, StationPanel.PANEL, "Esc puts the sheet back where it was")
	assert_false((_ui().panel("main_menu") as MainMenu).visible, "and does not open the menu")
	await _digit(9)
	assert_true((_ui().panel("assistant_panel") as AssistantPanel).is_expanded(), "9 is the assistant")
	await _digit(9)
	assert_false((_ui().panel("assistant_panel") as AssistantPanel).is_expanded())


func test_panels_leave_the_lane_and_the_mouse_alone() -> void:
	for key: int in range(1, 9):
		station.toggle(key)
	await wait_process_frames(3)
	for key: int in range(1, 9):
		var panel: StationPanel = station.panels[key]
		assert_eq(panel.mouse_filter, Control.MOUSE_FILTER_IGNORE, "%s does not catch the pointer" % panel.title)
		assert_eq(panel.focus_mode, Control.FOCUS_NONE)
		assert_true(Rect2(Vector2.ZERO, station.size).grow(1.0).encloses(Rect2(panel.position, panel.size)), "%s stays on the screen" % panel.title)
	for a: int in range(1, 9):
		for b: int in range(a + 1, 9):
			var first := Rect2(station.panels[a].position, station.panels[a].size)
			assert_false(first.intersects(Rect2(station.panels[b].position, station.panels[b].size)), "%d and %d do not overlap" % [a, b])
	assert_false(_ui().is_capturing(), "bowling goes on under open panels")
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S))
	assert_true(center.lane.bowler.can_throw())


func test_digits_typed_into_a_field_stay_in_the_field() -> void:
	var assistant: AssistantPanel = _ui().panel("assistant_panel") as AssistantPanel
	assistant.toggle()
	assistant.line_edit.grab_focus()
	await wait_process_frames(2)
	await _digit(1)
	await _key(KEY_MINUS)
	assert_eq(station.panels[1].shown, StationPanel.HIDDEN, "a typed 1 opens no instrument")
	assistant.toggle()


func test_a_sheet_holds_the_player_but_not_the_machine() -> void:
	station.set_size_of(station.panels[7], StationPanel.SHEET)
	await wait_process_frames(2)
	assert_true(_ui().has_modal())
	assert_true(center.lane.bowler.ui_captured)
	assert_false(get_tree().paused)
	center.lane.cycle.run_cycle(1023, true, true)
	var before: int = lane.clock_ms()
	assert_true(await wait_until(func() -> bool: return not center.lane.cycle.running, MAX_S, "the cycle ends"), "the machine finishes its cycle under the sheet")
	assert_gt(lane.clock_ms(), before + 1000)
	station.close()
	await wait_process_frames(2)
	assert_false(_ui().has_modal())
	assert_false(center.lane.bowler.ui_captured)
	assert_eq(station.panels[7].shown, StationPanel.HIDDEN, "the sheet goes back to the size it was opened from")


func test_the_recorder_keeps_cycles_contacts_and_drives() -> void:
	var recorder: TelemetryRecorder = center.telemetry
	assert_eq(recorder.events[0]["kind"], "session")
	assert_eq(str(recorder.session["id"]).length(), 36)
	center.lane.cycle.run_cycle(1023, true, true)
	assert_true(await wait_until(func() -> bool: return recorder.lane(1).full_cycles == 1, MAX_S, "one full cycle"))
	var cycle: Dictionary = recorder.lane(1).cycles[-1]
	assert_eq(cycle["result"], "", "a full cycle has no stopping code")
	assert_between(int(cycle["duration_ms"]), 2000, 30000)
	assert_eq(recorder.mean_cycle_ms(1), int(cycle["duration_ms"]))
	for id: StringName in [&"table.switch_a", &"sweep.switch_g"]:
		assert_gt(recorder.lane(1).edges[id].size(), 1, "%s changed during the cycle" % id)
	assert_gt(recorder.lane(1).starts[&"table"], 0)
	assert_gt(recorder.lane(1).starts[&"sweep"], 0)
	assert_eq(recorder.lane(3).cycle_count, 0, "the other lanes stood still")
	for number: int in range(1, 5):
		var last: Dictionary = lane.sensor_readings(number)
		for id: StringName in recorder.lane(number).edges:
			assert_eq((recorder.lane(number).edges[id][-1] as Array)[1], last[String(id)] == "closed", "lane %d %s" % [number, id])


func test_the_recorder_has_limits() -> void:
	var recorder: TelemetryRecorder = center.telemetry
	for i: int in TelemetryRecorder.MAX_EVENTS + 50:
		recorder._note(&"clock", 0, {"paused": false, "rate": 1.0})
	assert_eq(recorder.events.size(), TelemetryRecorder.MAX_EVENTS)
	assert_gt(recorder.dropped, 49, "and the dropped entries are counted")
	for i: int in TelemetryRecorder.MAX_EDGES * 2 + 1:
		recorder._on_component(1, &"table.switch_a", ComponentStore.FIELD_SENSOR_STATE, "open" if i % 2 == 0 else "closed")
	assert_true(recorder.lane(1).edges[&"table.switch_a"].size() <= TelemetryRecorder.MAX_EDGES)


func test_the_recorder_ignores_hidden_facts() -> void:
	var recorder: TelemetryRecorder = center.telemetry
	watch_signals(recorder)
	recorder._on_component(1, &"table.swing_shaft", ComponentStore.FIELD_OBSTRUCTION, "foreign_object")
	recorder._on_component(1, &"table.switch_a", ComponentStore.FIELD_OPERATIONAL_STATUS, "faulty")
	assert_signal_not_emitted(recorder, "event_added")


func test_no_instrument_tells_an_expert_the_cause() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"expert", 9), "")
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"), str(lane.sim.last_event_error))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(1) == "J1", 5.0, "J1 shows"))
	await wait_seconds(0.5)
	assert_eq(station.status_of(1), UiTheme.FAULT)
	for size: int in [StationPanel.PLATE, StationPanel.PANEL, StationPanel.SHEET]:
		var words: String = await _printed(size)
		assert_string_contains(words, "J1", "the code itself is public")
		for cause: Dictionary in Config.core_data().error_codes["J1"]["causes"]:
			assert_false(words.contains(str(cause["description"]).left(24)), "size %d does not name %s" % [size, cause["cause_id"]])
		assert_false(words.to_lower().contains("shorted"), "size %d" % size)
	var stored: String = JSON.stringify(center.telemetry.events)
	for hidden: String in HIDDEN_KEYS:
		assert_false(stored.contains("\"%s\"" % hidden), "the history has no %s" % hidden)


func test_a_beginner_sees_suspects_and_steps_on_the_fault_sheet() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 9), "")
	assert_true(lane.inject_variant("J1", "ts1_switch_shorted"), str(lane.sim.last_event_error))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(1) == "J1", 5.0))
	station.set_size_of(station.panels[4], StationPanel.SHEET)
	await wait_process_frames(3)
	var words: String = "\n".join(station.panels[4].printed)
	assert_string_contains(words, "Suspected causes")
	assert_string_contains(words, "GS-TS-47-902739-000", "the code's page is cited")
	assert_false(words.contains("Confirmed cause"), "nothing is confirmed before an inspection")
	assert_eq(station.panels[4].rail_status(), UiTheme.FAULT)


func test_lane_choice_follows_the_mechanic_until_a_lane_is_picked() -> void:
	assert_eq(station.number(), 1)
	await _key(KEY_PERIOD)
	await _key(KEY_PERIOD)
	assert_eq(station.number(), 2)
	await _key(KEY_COMMA)
	await _key(KEY_COMMA)
	assert_eq(station.chosen_lane, 0, "back to following")


func test_set_up_changes_the_picture_and_the_view() -> void:
	station.toggle(0)
	await wait_process_frames(2)
	var form: Control = station.panels[0]
	assert_eq(form.shown, StationPanel.SHEET, "set-up needs the cursor")
	var picker: OptionButton = form.preset_picker
	picker.select(GraphicsSettings.Preset.LOW)
	picker.item_selected.emit(GraphicsSettings.Preset.LOW)
	assert_eq(center.graphics.preset, GraphicsSettings.Preset.LOW)
	form.lights.button_pressed = false
	assert_false(center.graphics.overhead_lights)
	form.lights.button_pressed = true
	var before: float = Config.fov_deg
	form.view_slider.value = 80.0
	assert_eq(Config.fov_deg, 80.0)
	form.view_slider.value = before
	await _digit(0)
	assert_eq(form.shown, StationPanel.HIDDEN)


func test_the_assistant_tab_is_cell_nine_of_the_rail() -> void:
	await wait_process_frames(20)
	var assistant: AssistantPanel = _ui().panel("assistant_panel") as AssistantPanel
	var rail: Control = station.get_node("Rail") as Control
	var cell := Rect2(rail.global_position + Vector2(0.0, Workstation.cell_offset(Workstation.ASK_KEY)), Vector2.ONE * Workstation.CELL)
	assert_almost_eq(assistant.tab_button.global_position, cell.position, Vector2.ONE)
	assert_almost_eq(assistant.tab_button.size, cell.size, Vector2.ONE)
	assistant.toggle()
	await wait_process_frames(3)
	assert_almost_eq(assistant.tab_button.global_position, cell.position, Vector2.ONE, "the tab stays put when the conversation opens")
	assert_lt(assistant.body.get_global_rect().end.x, cell.position.x)
	assistant.toggle()
