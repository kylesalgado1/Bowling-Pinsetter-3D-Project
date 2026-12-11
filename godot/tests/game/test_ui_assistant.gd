extends GutTest
## AssistantPanel on the real main scene: docked and collapsed by default, F1 and the tab toggle
## it without making it modal (the player bowls with it open), questions go to the scene's
## AssistantClient, the answer shows who answered (provider, offline badge), its citations and what
## the command runner showed, refusals are shown, and keys typed into the question field never
## reach gameplay (role, tool, throw).

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const TEST_BACKEND_ENV: String = "BOWLINGSIM_TEST_BACKEND_URL"
const ANSWER_S: float = 20.0
const MAX_S: float = 40.0

var center: BowlingCenter = null
var ui: UiRoot = null
var panel: AssistantPanel = null
var client: AssistantClient = null
var releases: int = 0
var answers: Array[Dictionary] = []
var _silent_server: TCPServer = null
var probe: KeyProbe = null


## Records the key presses that reach _unhandled_input. Added after the main scene, so it sees
## unhandled input before any node of the scene: a key it never sees was taken by the GUI.
class KeyProbe:
	extends Node
	var keys: Array[Key] = []

	func _unhandled_input(event: InputEvent) -> void:
		var key: InputEventKey = event as InputEventKey
		if key != null and key.pressed and not key.echo:
			keys.append(key.physical_keycode)


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	releases = 0
	answers = []
	EventBus.ball_released.connect(_on_released)
	EventBus.assistant_answered.connect(_on_answered)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	ui = UiRoot.find(get_tree())
	# Another panel (the main menu) may open as a modal at start: back to the lane first.
	ui.close_all()
	await wait_process_frames(2)
	panel = ui.panel("assistant_panel") as AssistantPanel
	client = center.assistant
	probe = KeyProbe.new()
	add_child_autofree(probe)


func after_each() -> void:
	Input.action_release(&"throw")
	EventBus.ball_released.disconnect(_on_released)
	EventBus.assistant_answered.disconnect(_on_answered)
	if _silent_server != null:
		_silent_server.stop()
		_silent_server = null
	center = null
	probe = null
	ui = null
	panel = null
	client = null
	await wait_physics_frames(1)
	Config.set_assistance_level(&"beginner")
	ComponentRegistry.clear()


func _on_released(_ball_id: StringName, _weight_lb: float) -> void:
	releases += 1


func _on_answered(answer: Dictionary) -> void:
	answers.append(answer)


func _press_action(action: StringName) -> void:
	var down: InputEventAction = InputEventAction.new()
	down.action = action
	down.pressed = true
	Input.parse_input_event(down)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## A physical key event as the OS sends it (keycode, physical keycode, unicode).
func _key_event(code: Key, character: String, pressed: bool) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.unicode = character.unicode_at(0) if pressed and not character.is_empty() else 0
	event.pressed = pressed
	return event


## Presses and releases a key (held for `hold_frames` process frames).
func _key(code: Key, character: String, hold_frames: int = 2) -> void:
	Input.parse_input_event(_key_event(code, character, true))
	await wait_process_frames(hold_frames)
	Input.parse_input_event(_key_event(code, character, false))
	await wait_process_frames(2)


## Waits on the wall clock (the client's timeout is wall-clock; the runner's fixed fps makes
## engine time run faster) for the next answer, up to ANSWER_S seconds.
func _wait_answer(before: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(ANSWER_S * 1000.0)
	while (answers.size() <= before or client.busy) and Time.get_ticks_msec() < deadline:
		await wait_process_frames(1)
	await wait_process_frames(2)
	return answers.size() > before


func _entries(kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in panel.entries:
		if entry["kind"] == kind:
			result.append(entry)
	return result


## True when a Label under `node` shows exactly `text`.
func _shows_label(node: Node, text: String) -> bool:
	for child: Node in node.get_children():
		var label: Label = child as Label
		if label != null and label.text == text and label.is_visible_in_tree():
			return true
		if _shows_label(child, text):
			return true
	return false


func _force_j1_and_stop() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "stopped")
	assert_eq(lane.displayed_code(), "J1")


func _no_red(highlight: HighlightService) -> bool:
	for role: Variant in highlight.shown().values():
		if role == HighlightService.ROLE_CONFIRMED:
			return false
	return true


func test_mounted_collapsed_at_the_right_edge() -> void:
	assert_not_null(panel, "UiRoot mounted the assistant panel")
	assert_true(panel is AssistantPanel)
	assert_false(panel.is_expanded(), "collapsed by default")
	assert_false(panel.body.visible)
	assert_true(panel.tab_button.is_visible_in_tree(), "the slim tab shows")
	assert_eq(panel.mouse_filter, Control.MOUSE_FILTER_IGNORE, "only the tab and the body take the mouse")
	assert_eq(panel.anchor_left, 1.0)
	assert_eq(panel.anchor_right, 1.0)
	assert_lt(panel.size.x, AssistantPanel.TAB_WIDTH + 1.0, "collapsed to the tab's width")
	assert_eq(panel.tab_button.focus_mode, Control.FOCUS_NONE, "the tab never takes the keyboard")
	assert_eq(panel.send_button.focus_mode, Control.FOCUS_NONE)
	assert_false(ui.has_modal())
	assert_eq(panel.quick_buttons.size(), AssistantPanel.QUICK_QUESTIONS.size())
	for button: Button in panel.quick_buttons:
		assert_true(AssistantPanel.QUICK_QUESTIONS.has(button.text), "generic prompt: %s" % button.text)


func test_f1_and_the_tab_toggle_without_blocking_bowling() -> void:
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded(), "F1 expands")
	assert_true(panel.body.is_visible_in_tree())
	await wait_process_frames(2)
	assert_gt(panel.size.x, AssistantPanel.BODY_WIDTH, "expanded to the body's width")
	assert_false(ui.has_modal(), "an open panel is not modal")
	assert_false(ui.is_capturing(), "gameplay keeps the keyboard")
	assert_false(center.lane.bowler.ui_captured)

	# The player bowls with the panel open (the throw key, polled by the Bowler).
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S, "ready"), "ready")
	Input.action_press(&"throw")
	await wait_process_frames(40)
	Input.action_release(&"throw")
	assert_true(await wait_until(func() -> bool: return releases == 1, 5.0, "released"), "released")
	assert_eq(releases, 1, "the ball was bowled with the assistant open")
	assert_true(panel.is_expanded())

	await _press_action(&"toggle_assistant")
	assert_false(panel.is_expanded(), "F1 collapses")
	assert_false(panel.body.visible)
	panel.tab_button.pressed.emit()
	assert_true(panel.is_expanded(), "the tab expands")
	assert_true(panel.body.visible)
	panel.tab_button.pressed.emit()
	assert_false(panel.is_expanded(), "the tab collapses")
	await wait_process_frames(2)
	assert_lt(panel.size.x, AssistantPanel.TAB_WIDTH + 1.0)


func test_backend_off_answer_shows_godot_offline_and_its_citations() -> void:
	client.backend_url_override = DEAD_URL
	await _force_j1_and_stop()
	var lane: LaneController = center.lane.controller
	var highlight: HighlightService = center.services["highlight"] as HighlightService
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded())

	# Type the question into the field, then press Send.
	panel.line_edit.grab_focus()
	await wait_process_frames(2)
	var question: String = "what does this code mean"
	for character: String in question:
		var code: Key = KEY_SPACE if character == " " else OS.find_keycode_from_string(character.to_upper())
		await _key(code, character, 1)
	assert_eq(panel.line_edit.text, question, "the typed text arrived in the field")
	assert_false(panel.send_button.disabled, "Send is enabled with a question")
	var before: int = answers.size()
	panel.send_button.pressed.emit()
	# Busy while the request is out (checked before any frame passes).
	assert_true(client.busy, "the request went to the backend URL")
	assert_true(panel.busy_label.visible, "the busy indicator shows during the request")
	assert_true(panel.send_button.disabled, "no second question while busy")
	assert_eq(client.last_question, question, "the panel's question left Godot")
	assert_eq(panel.line_edit.text, "", "the field is cleared")
	assert_false(panel.is_typing(), "sending gives the keys back")

	assert_true(await _wait_answer(before), "answered")
	var answer: Dictionary = client.last_answer
	assert_eq(answer["provider"], OfflineAssistant.PROVIDER)
	assert_true(bool(answer["offline"]))
	assert_false(panel.busy_label.visible, "not busy after the answer")
	assert_string_contains(panel.provider_label.text, OfflineAssistant.PROVIDER, "the status line names who answered")
	assert_true(panel.offline_badge.is_visible_in_tree(), "the offline badge shows")
	assert_true(panel.failure_label.visible, "why the backend was not used")
	var shown: Array[Dictionary] = _entries("answer")
	assert_eq(shown.size(), 1)
	assert_eq(str(shown[0]["text"]), str(answer["message"]))
	assert_true(_shows_label(panel.conversation, str(answer["message"])), "the message is in the conversation")
	assert_true(_shows_label(panel.conversation, question), "the question is in the conversation")

	# Citations exactly as the answer gives them.
	var citations: Array = answer["citations"]
	assert_gt(citations.size(), 0, "the offline answer cites the manual")
	var cited: Array[Dictionary] = _entries("citation")
	assert_eq(cited.size(), citations.size())
	for i: int in citations.size():
		var citation: Dictionary = citations[i]
		var text: String = str(cited[i]["text"])
		for key: String in ["doc_id", "page", "section"]:
			assert_string_contains(text, str(citation[key]))
		assert_true(_shows_label(panel.conversation, text))
	# What the runner showed, one line per command.
	assert_gt((answer["commands"] as Array).size(), 0, "the answer asked for visualisations")
	assert_eq(_entries("command").size(), (answer["commands"] as Array).size(), "each command run is listed")

	# Asking changed nothing in the game.
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(lane.displayed_code(), "J1")
	assert_ne(lane.verification_status(), &"passed")
	assert_eq(lane.confirmed_root_cause(), {}, "nothing is confirmed by asking")
	assert_true(_no_red(highlight), "no red without an engine-confirmed cause")


func test_backend_on_answer_names_the_backend_provider() -> void:
	var url: String = OS.get_environment(TEST_BACKEND_ENV)
	if url.is_empty():
		pending("%s is not set (BOWLINGSIM_NO_BACKEND=1): the backend-on panel test was not run" % TEST_BACKEND_ENV)
		return
	client.backend_url_override = url
	panel.tab_button.pressed.emit()
	assert_true(panel.is_expanded())
	var before: int = answers.size()
	var quick: Button = panel.quick_buttons[0]
	assert_false(quick.disabled)
	quick.pressed.emit()
	assert_eq(client.last_question, quick.text, "the quick question was asked")
	assert_true(client.busy)
	assert_true(panel.busy_label.visible)
	assert_true(await _wait_answer(before), "answered")
	var answer: Dictionary = client.last_answer
	assert_eq(answer["provider"], "offline_fallback", "the backend's provider answered")
	assert_false(bool(answer["offline"]))
	assert_string_contains(panel.provider_label.text, "offline_fallback")
	assert_false(panel.offline_badge.visible, "no offline badge when the backend answered")
	assert_false(panel.failure_label.visible)
	var shown: Array[Dictionary] = _entries("answer")
	assert_eq(shown.size(), 1, "one answer listed")
	if shown.size() != 1:
		return
	assert_eq(str(shown[0]["text"]), str(answer["message"]))
	assert_true(_shows_label(panel.conversation, str(answer["message"])))


## A backend that accepts the connection and never answers: the client stays busy until its
## wall-clock timeout, so the busy indicator and a refused second question can be observed.
func test_busy_indicator_and_refusal_are_shown() -> void:
	_silent_server = TCPServer.new()
	assert_eq(_silent_server.listen(0, "127.0.0.1"), OK)
	client.backend_url_override = "http://127.0.0.1:%d" % _silent_server.get_local_port()
	client.timeout_s = 2.0
	panel.tab_button.pressed.emit()
	assert_true(panel.is_expanded())
	var before: int = answers.size()
	var first: Button = panel.quick_buttons[2]
	first.pressed.emit()
	await wait_seconds(0.5)
	assert_true(client.busy, "still waiting for the silent backend")
	assert_true(panel.busy_label.visible, "busy indicator during the request")
	assert_string_contains(panel.busy_label.text, AssistantPanel.BUSY_TEXT)
	assert_true(panel.send_button.disabled)
	for button: Button in panel.quick_buttons:
		assert_true(button.disabled, "no quick question while busy")
	# Send and the quick questions are disabled: a second question can still be typed and
	# submitted with Enter, and the client refuses it.
	panel.line_edit.grab_focus()
	await wait_process_frames(2)
	for character: String in "next":
		await _key(OS.find_keycode_from_string(character.to_upper()), character, 1)
	await _key(KEY_ENTER, "")
	var refused: Array[Dictionary] = _entries("refused")
	assert_eq(refused.size(), 1, "the refusal is shown")
	if refused.size() == 1:
		assert_string_contains(str(refused[0]["text"]), "still answering")
	# F6: the typed question is kept for later, and never logged as asked (the pending answer
	# must not read as its answer).
	assert_eq(panel.line_edit.text, "next", "the typed question stays in the field")
	for question: Dictionary in _entries("question"):
		assert_ne(str(question["text"]), "next", "the refused question is not logged as asked")
	assert_eq(client.last_question, first.text, "the first question stays the open one")
	assert_true(await _wait_answer(before), "the timeout falls back to Godot's offline assistant")
	assert_eq(answers.size(), before + 1, "one answer for the one accepted question")
	assert_eq(client.last_answer.get("provider", ""), OfflineAssistant.PROVIDER)
	assert_true(panel.offline_badge.visible)
	assert_string_contains(panel.failure_label.text, "did not answer")
	assert_false(panel.busy_label.visible)


func test_answer_while_collapsed_marks_the_tab() -> void:
	client.backend_url_override = DEAD_URL
	assert_false(panel.is_expanded())
	panel.tab_button.pressed.emit()
	var before: int = answers.size()
	panel.quick_buttons[0].pressed.emit()
	panel.tab_button.pressed.emit()
	assert_false(panel.is_expanded(), "collapsed before the answer arrives")
	assert_true(await _wait_answer(before))
	assert_true(panel.unread)
	assert_eq(panel.tab_button.text, AssistantPanel.TAB_TEXT_UNREAD)
	panel.tab_button.pressed.emit()
	assert_false(panel.unread)
	assert_eq(panel.tab_button.text, AssistantPanel.TAB_TEXT)
	var shown: Array[Dictionary] = _entries("answer")
	assert_eq(shown.size(), 1, "one answer listed")
	if shown.size() != 1:
		return
	assert_eq(str(shown[0]["text"]), str(client.last_answer["message"]))


func test_typing_never_reaches_gameplay() -> void:
	client.backend_url_override = DEAD_URL
	var player: PlayerController = PlayerController.find(get_tree())
	var interaction: InteractionSystem = get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem
	var bowler: Bowler = center.lane.bowler
	for pair: Array in [[KEY_M, &"toggle_role"], [KEY_T, &"tool_next"], [KEY_F, &"action_menu"], [KEY_SPACE, &"throw"]]:
		assert_true(_key_event(pair[0] as Key, "x", true).is_action(pair[1] as StringName), "key %s is %s" % pair)

	# Control: the same keys drive gameplay while the field does not have the keyboard.
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	await _key(KEY_M, "m")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "M toggles the role when not typing")
	assert_gt(interaction.tools().size(), 1, "the scene has tools to cycle through")
	var tool_before: StringName = interaction.current_tool
	await _key(KEY_T, "t")
	assert_ne(interaction.current_tool, tool_before, "T changes the tool when not typing")
	var tool: StringName = interaction.current_tool

	assert_true(probe.keys.has(KEY_M) and probe.keys.has(KEY_T), "unfocused, the keys reach gameplay")

	# Mechanic role, typing: T, F, M only type.
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded())
	assert_false(ui.has_modal(), "expanding is not modal")
	probe.keys.clear()
	panel.line_edit.grab_focus()
	await wait_process_frames(2)
	assert_true(panel.is_typing())
	assert_true(panel.line_edit.is_editing(), "the field edits")
	assert_true(ui.has_modal(), "typing holds gameplay back")
	assert_true(ui.is_capturing())
	assert_false(interaction.input_enabled)
	for character: String in ["t", "f", "m"]:
		await _key(OS.find_keycode_from_string(character.to_upper()), character)
	assert_eq(panel.line_edit.text, "tfm", "the keys arrived in the field")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "M typed, no role change")
	assert_eq(interaction.current_tool, tool, "T typed, no tool change")
	assert_true(panel.is_typing(), "F typed, the field keeps the keyboard")
	assert_eq(probe.keys, [] as Array[Key], "no typed key reached unhandled input (the field took them)")

	# Esc gives the keys back without sending; M toggles again.
	var asked: String = client.last_question
	await _key(KEY_ESCAPE, "")
	assert_false(panel.is_typing(), "Esc releases the field")
	assert_false(ui.has_modal())
	assert_true(panel.is_expanded(), "the panel stays open")
	assert_eq(panel.line_edit.text, "tfm", "nothing was sent")
	assert_eq(client.last_question, asked)
	await _key(KEY_M, "m")
	assert_eq(player.role, PlayerController.ROLE_BOWLER, "back to the bowler with M")
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S, "ready"), "ready")
	assert_true(bowler.can_throw())

	# Bowler role, typing: Space and M only type, nothing is thrown.
	probe.keys.clear()
	panel.line_edit.grab_focus()
	panel.line_edit.caret_column = panel.line_edit.text.length()
	await wait_process_frames(2)
	assert_true(panel.is_typing())
	Input.parse_input_event(_key_event(KEY_SPACE, " ", true))
	await wait_process_frames(30)
	assert_true(Input.is_action_pressed(&"throw"), "the throw key is down")
	assert_false(bowler.charging, "the power meter does not run while typing")
	Input.parse_input_event(_key_event(KEY_SPACE, " ", false))
	await wait_process_frames(10)
	await _key(KEY_M, "m")
	assert_eq(panel.line_edit.text, "tfm m", "space and M arrived in the field")
	assert_eq(releases, 0, "no ball was thrown")
	assert_false(bowler.delivering)
	assert_eq(player.role, PlayerController.ROLE_BOWLER, "no role change")
	assert_eq(probe.keys, [] as Array[Key], "Space and M never reached unhandled input")

	# Enter sends the question and gives the keys back.
	var before: int = answers.size()
	await _key(KEY_ENTER, "")
	assert_eq(client.last_question, "tfm m", "Enter sent the field's text")
	assert_false(panel.is_typing())
	assert_false(ui.has_modal())
	assert_true(await _wait_answer(before))


func test_close_all_collapses_and_releases_the_field() -> void:
	await _press_action(&"toggle_assistant")
	panel.line_edit.grab_focus()
	await wait_process_frames(2)
	assert_true(panel.is_expanded())
	assert_true(panel.is_typing())
	assert_true(ui.has_modal())
	ui.close_all()
	await wait_process_frames(2)
	assert_false(panel.is_typing())
	assert_false(panel.is_expanded())
	assert_false(ui.has_modal())
	assert_false(center.lane.bowler.ui_captured)


func test_esc_collapses_unless_the_camera_is_framing_a_part() -> void:
	var rig: CameraRig = CameraRig.find(get_tree())
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded())
	await _press_action(&"cancel")
	assert_false(panel.is_expanded(), "Esc collapses the open panel")
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded())
	assert_true(rig.focus_on(&"table.swing_shaft"), "the camera frames a part")
	assert_true(rig.is_focusing())
	await _press_action(&"cancel")
	assert_false(rig.is_focusing(), "Esc returned the camera to the player")
	assert_true(panel.is_expanded(), "the panel did not take that Esc")


func test_bowling_keys_never_move_focus_into_the_field() -> void:
	await _press_action(&"toggle_assistant")
	assert_true(panel.is_expanded())
	assert_eq(panel.line_edit.focus_mode, Control.FOCUS_CLICK)
	for code: Key in [KEY_TAB, KEY_LEFT, KEY_RIGHT, KEY_TAB]:
		await _key(code, "")
		assert_false(panel.is_typing(), "key %d does not focus the field" % code)
	assert_false(ui.has_modal())
	assert_true(probe.keys.has(KEY_TAB) and probe.keys.has(KEY_LEFT), "the keys went to gameplay")


## Levels change only what the panel names: a suspected highlight names its components only when
## the AssistanceFilter snapshot permits highlight_suspects; the machine never changes.
func test_suspect_names_follow_the_level_permissions() -> void:
	await _force_j1_and_stop()
	var lane: LaneController = center.lane.controller
	var id: String = "table.swing_shaft"
	var part: String = ComponentRegistry.display_name(StringName(id))
	assert_false(part.is_empty())
	var command: Dictionary = {"type": "highlight", "role": "suspected", "component_ids": [id]}
	var runner: AssistantCommandRunner = get_tree().get_first_node_in_group(AssistantCommandRunner.GROUP) as AssistantCommandRunner
	assert_not_null(runner, "the scene has the command runner")
	if runner == null:
		return
	var expected: Dictionary = {&"beginner": true, &"intermediate": true, &"expert": false}
	for level: StringName in [&"beginner", &"intermediate", &"expert", &"beginner"]:
		assert_true(Config.set_assistance_level(level))
		var permitted: bool = bool((lane.context_snapshot()["permissions"] as Dictionary)["highlight_suspects"])
		assert_eq(permitted, bool(expected[level]), "highlight_suspects at %s" % level)
		var before: int = _entries("command").size()
		# What the runner reports reaches the panel through command_ran (the panel never runs it).
		runner.command_ran.emit(command, true, "")
		var listed: Array[Dictionary] = _entries("command")
		assert_eq(listed.size(), before + 1, "the command is listed at %s" % level)
		if listed.size() != before + 1:
			continue
		var text: String = str(listed[before]["text"])
		if permitted:
			assert_string_contains(text, part, "%s names the suspect" % level)
		else:
			assert_false(text.contains(part), "%s does not name the suspect: %s" % [level, text])
			assert_false(text.contains(id), "%s does not show the id: %s" % [level, text])
			assert_false(_shows_label(panel.conversation, "Highlighted (suspected): %s" % part))
		# The level changed nothing in the machine.
		assert_eq(lane.machine_state(), &"stopped_fault")
		assert_eq(lane.displayed_code(), "J1")
		assert_eq(lane.confirmed_root_cause(), {})



## True when a visible Label under `node` contains `text`.
func _shows_text(node: Node, text: String) -> bool:
	for child: Node in node.get_children():
		var label: Label = child as Label
		if label != null and label.text.contains(text) and label.is_visible_in_tree():
			return true
		if _shows_text(child, text):
			return true
	return false


func _cards(card: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in _entries("card"):
		if entry["card"] == card:
			result.append(entry)
	return result


## T3-HR-1 / F1: show_info, show_repair_step and show_doc_reference really show something in the
## panel: the component's data names and cited references, the documented step (only where the
## level's step guidance allows it), the document reference with its printed page and section.
## What the panel cannot show is reported by the runner as skipped, never as shown.
func test_info_step_and_reference_cards_are_shown() -> void:
	await _force_j1_and_stop()
	var lane: LaneController = center.lane.controller
	var runner: AssistantCommandRunner = center.runner
	panel.tab_button.pressed.emit()
	assert_true(panel.is_expanded())
	var results: Array[Dictionary] = runner.run([
		{"type": "show_info", "component_id": "table.switch_ts1"},
		{"type": "show_repair_step", "step_id": "remove_stuck_object"},
		{"type": "show_doc_reference", "doc_id": "GS-TS-47-902739-000", "page": "6-12"},
	])
	for result: Dictionary in results:
		assert_true(result["ok"], "%s shown: %s" % [result["type"], result["reason"]])
	await wait_process_frames(2)

	var info: Array[Dictionary] = _cards("info")
	assert_eq(info.size(), 1, "one info card")
	if info.size() == 1:
		var text: String = info[0]["text"]
		assert_string_contains(text, "Jam switch TS1", "the registry's display name")
		assert_string_contains(text, "table.switch_ts1")
		assert_string_contains(text, "made when the rear pin holder swing shaft cannot return to horizontal", "the cited switch entry")
		assert_string_contains(text, "GS-TS-47-902739-000, p. 6-12", "the switch entry's citation")
		assert_string_contains(text, "Reading: closed", "the snapshot's sensor reading")
		assert_true(_shows_text(panel.conversation, "Jam switch TS1"), "the card is on screen")

	var step: Array[Dictionary] = _cards("repair_step")
	assert_eq(step.size(), 1, "one repair step card")
	if step.size() == 1:
		var text: String = step[0]["text"]
		assert_string_contains(text, "Remove the pin, broken part or tool that is stuck in the table", "the documented step")
		assert_string_contains(text, "Remove the pin, broken part or tool stuck in the table", "the procedure's title")
		assert_string_contains(text, "Pin holder swing shafts", "the step's target by name")
		assert_string_contains(text, "GS-TS-47-902739-000, p. 6-12", "the step's citation")
		assert_string_contains(text, "Not done yet")
		assert_true(_shows_text(panel.conversation, "Remove the pin, broken part or tool that is stuck in the table"))

	var reference: Array[Dictionary] = _cards("doc_reference")
	assert_eq(reference.size(), 1, "one reference card")
	if reference.size() == 1:
		var text: String = reference[0]["text"]
		assert_string_contains(text, "GS-TS-47-902739-000")
		assert_string_contains(text, "Brunswick GS-Series Service Manual", "the document's title from the data")
		assert_string_contains(text, "p. 6-12")
		assert_string_contains(text, "Section 6: Error Code Description and Causes", "the cited section")
		assert_true(_shows_text(panel.conversation, "p. 6-12"))
	var listed: Array[Dictionary] = _entries("command")
	assert_eq(listed.size(), 3)
	for entry: Dictionary in listed:
		assert_true(entry["ok"])

	# Expert: no step guidance, so the step card is not shown and the runner says so.
	assert_true(Config.set_assistance_level(&"expert"))
	var expert: Array[Dictionary] = runner.run([
		{"type": "show_repair_step", "step_id": "remove_stuck_object"},
		{"type": "show_info", "component_id": "table.swing_shaft"},
	])
	assert_false(expert[0]["ok"], "no step card at expert")
	assert_string_contains(str(expert[0]["reason"]), "step_guidance")
	assert_eq(_cards("repair_step").size(), 1, "no second step card")
	var skipped: Array[Dictionary] = _entries("command")
	assert_false(skipped[skipped.size() - 2]["ok"])
	assert_string_contains(str(skipped[skipped.size() - 2]["text"]), "Skipped")
	assert_true(expert[1]["ok"], "an info card needs no permission")
	var shaft: Array[Dictionary] = _cards("info")
	assert_eq(shaft.size(), 2)
	if shaft.size() == 2:
		assert_string_contains(str(shaft[1]["text"]), "Pin holder swing shafts")
		assert_false(str(shaft[1]["text"]).contains("uspect"), "no suspect line at expert")

	# What the panel cannot back with data is skipped, not shown.
	var unknown: Array[Dictionary] = runner.run([
		{"type": "show_repair_step", "step_id": "no_such_step"},
		{"type": "show_doc_reference", "doc_id": "GS-TS-47-902739-000", "page": "6-99"},
	])
	Config.set_assistance_level(&"beginner")
	var again: Array[Dictionary] = runner.run([{"type": "show_repair_step", "step_id": "no_such_step"}])
	assert_false(unknown[1]["ok"], "an unknown page is not shown")
	assert_false(again[0]["ok"], "an unknown step is not shown")
	assert_eq(_cards("repair_step").size(), 1)
	assert_eq(_cards("doc_reference").size(), 1)
	assert_eq(lane.machine_state(), &"stopped_fault", "showing cards changed nothing")
	assert_eq(lane.displayed_code(), "J1")


## T3-HR-1 / F1 in the real game: an offline answer's commands are shown as cards.
func test_offline_answer_shows_its_reference_card() -> void:
	client.backend_url_override = DEAD_URL
	await _force_j1_and_stop()
	panel.tab_button.pressed.emit()
	var before: int = answers.size()
	panel.quick_buttons[0].pressed.emit()
	assert_true(await _wait_answer(before), "answered")
	var commands: Array = client.last_answer["commands"]
	assert_true(commands.has({"type": "show_doc_reference", "doc_id": "GS-TS-47-902739-000", "page": "6-12"}), "the meaning answer asks for the reference")
	assert_eq(_cards("doc_reference").size(), 1, "the reference card is shown")
	for entry: Dictionary in _entries("command"):
		assert_true(entry["ok"], "every command was shown: %s" % entry["text"])


## T3-HR-2 / F4: a level change while the assistant answers drops the answer; the panel says so
## and is ready for the next question.
func test_level_change_drops_the_pending_answer() -> void:
	_silent_server = TCPServer.new()
	assert_eq(_silent_server.listen(0, "127.0.0.1"), OK)
	client.backend_url_override = "http://127.0.0.1:%d" % _silent_server.get_local_port()
	client.timeout_s = 2.0
	panel.tab_button.pressed.emit()
	var before: int = answers.size()
	panel.quick_buttons[1].pressed.emit()
	await wait_process_frames(2)
	assert_true(client.busy)
	assert_true(Config.set_assistance_level(&"expert"))
	await wait_process_frames(2)
	assert_false(client.busy, "the request was dropped")
	assert_false(panel.busy_label.visible)
	var dropped: Array[Dictionary] = _entries("dropped")
	assert_eq(dropped.size(), 1, "the panel says the answer was dropped")
	if dropped.size() == 1:
		assert_string_contains(str(dropped[0]["text"]), "level")
	assert_false(panel.quick_buttons[0].disabled, "ready for the next question")
	await wait_seconds(2.5)
	assert_eq(answers.size(), before, "no answer for the old level")
