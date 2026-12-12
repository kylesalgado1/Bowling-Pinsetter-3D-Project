class_name AssistantPanel
extends Control
## The AI mechanic assistant panel (Track 3 deliverable 7, SPEC sections 13 and 21).
##
## Docked at the right edge and collapsed to a slim tab by default. toggle_assistant (F1) or the
## tab expands and collapses it. Expanded it shows the conversation, a question field with a Send
## button, generic quick questions, a busy indicator while AssistantClient.busy, and a status line
## naming who answered: answer["provider"] and an "OFFLINE" badge when answer["offline"] is true
## (Godot's own OfflineAssistant answered because the backend could not).
##
## What it shows comes only from the AssistantClient's answers (message, citations, the validator's
## rejections), from AssistantCommandRunner.command_ran (what the runner showed or skipped), and
## from ComponentRegistry.display_name for component names. The panel never runs a command, never
## changes machine state and has no control that repairs, clears a code or verifies anything.
##
## Cards. The panel is the scene service of three visualisation requests (EventBus, sent by the
## runner for the assistant's validated commands) and shows each as a card in the conversation:
## - info_requested (show_info): the component's registry name and id, its cited switch entry
##   and doc_refs (data/), and from the AssistanceFilter snapshot only: the switch's reading, what
##   the player observed when inspecting it, and (where the level permits highlight_suspects)
##   whether it is part of a cause in play;
## - repair_step_requested (show_repair_step): the documented step (description, tool, target,
##   citation, done or not) of a procedure the level's step guidance allows (AssistantPolicy on
##   the current snapshot);
## - doc_reference_requested (show_doc_reference): the document id and title, the printed page
##   (and PDF page) and the sections the data cites for that page.
## A request it cannot back with data, or that the current level does not allow, is declined
## (AssistantCommandRunner.decline): the runner then reports the command skipped, never shown.
## gameplay_assumption (UI design): the cards live in the conversation under the answer that
## asked for them; a card added while the panel is collapsed counts as shown and marks the tab
## "(new)", like the answer itself.
##
## Focus. Expanding the panel is not modal: the player keeps bowling with it open. While the
## question field has the keyboard the panel is a modal of UiRoot (open_modal / close_modal), so
## gameplay keys are held back; Enter sends and gives the keys back, Esc gives the keys back
## without sending. With a captured mouse (the mechanic looking around) the field cannot be
## clicked, so expanding the panel then also gives the field the keyboard.

const TAB_WIDTH: float = 44.0
const TAB_HEIGHT: float = 110.0
const BODY_WIDTH: float = 400.0
## Vertical span of the dock (fractions of the screen height; gameplay_assumption: UI layout).
const DOCK_TOP: float = 0.08
const DOCK_BOTTOM: float = 0.78
const EDGE_MARGIN: float = 8.0
const TAB_TEXT: String = "AI\nF1"
const TAB_TEXT_UNREAD: String = "AI\n(new)"
const BUSY_TEXT: String = "Waiting for the assistant"
## Generic prompts only: none names a fault, a cause or a part.
const QUICK_QUESTIONS: Array[String] = [
	"What does the display show?",
	"What should I check next?",
	"Is the machine safe to work on?",
]
## Words for the assistant's highlight roles (the runner refuses every other role).
const ROLE_WORDS: Dictionary = {"suspected": "suspected", "repair_step": "repair step", "selected": "selected"}

var expanded: bool = false
## True while an answer arrived with the panel collapsed.
var unread: bool = false
## Plain log of what the conversation shows: [{"kind", "text"}], kind is "question", "answer",
## "citation", "rejected", "command", "card" (with "card": "info", "repair_step" or
## "doc_reference"), "refused" or "dropped".
var entries: Array[Dictionary] = []

var tab_button: Button = null
var body: PanelContainer = null
var provider_label: Label = null
var offline_badge: Label = null
var failure_label: Label = null
var scroll: ScrollContainer = null
var conversation: VBoxContainer = null
var busy_label: Label = null
var quick_buttons: Array[Button] = []
var line_edit: LineEdit = null
var send_button: Button = null

var _client: AssistantClient = null
var _runner: AssistantCommandRunner = null
var _busy_time: float = 0.0
## The entry box of the latest answer: command_ran lines are added under it.
var _answer_box: VBoxContainer = null
## The card the current request built: placed under its command line when command_ran arrives.
var _pending_card: Control = null


func _enter_tree() -> void:
	for connection: Array in _request_connections():
		var sig: Signal = connection[0]
		if not sig.is_connected(connection[1] as Callable):
			sig.connect(connection[1] as Callable)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = DOCK_TOP
	anchor_bottom = DOCK_BOTTOM
	offset_top = 0.0
	offset_bottom = 0.0
	offset_right = -EDGE_MARGIN
	_build()
	_apply_expanded()
	_connect_services()


func _exit_tree() -> void:
	_release_typing()
	for connection: Array in _request_connections():
		var sig: Signal = connection[0]
		if sig.is_connected(connection[1] as Callable):
			sig.disconnect(connection[1] as Callable)


func _request_connections() -> Array[Array]:
	return [
		[EventBus.info_requested, _on_info_requested],
		[EventBus.repair_step_requested, _on_repair_step_requested],
		[EventBus.doc_reference_requested, _on_doc_reference_requested],
	]


func _build() -> void:
	var dock: HBoxContainer = HBoxContainer.new()
	dock.name = "Dock"
	dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dock.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dock.alignment = BoxContainer.ALIGNMENT_END
	add_child(dock)

	tab_button = Button.new()
	tab_button.name = "TabButton"
	tab_button.text = TAB_TEXT
	tab_button.tooltip_text = "Assistant (F1)"
	tab_button.focus_mode = Control.FOCUS_NONE
	tab_button.custom_minimum_size = Vector2(TAB_WIDTH, TAB_HEIGHT)
	tab_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tab_button.add_theme_font_size_override(&"font_size", UiTheme.SMALL_FONT_SIZE)
	tab_button.pressed.connect(toggle)
	dock.add_child(tab_button)

	body = PanelContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_STOP
	body.custom_minimum_size = Vector2(BODY_WIDTH, 0.0)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Nearly opaque: the expanded panel sits over the mechanic HUD and must stay readable.
	var body_box: StyleBoxFlat = UiTheme.panel_box()
	body_box.bg_color = Color(UiTheme.PANEL_COLOR.r, UiTheme.PANEL_COLOR.g, UiTheme.PANEL_COLOR.b, 1.0)
	body.add_theme_stylebox_override(&"panel", body_box)
	dock.add_child(body)

	var column: VBoxContainer = VBoxContainer.new()
	column.name = "Column"
	body.add_child(column)

	var header: HBoxContainer = HBoxContainer.new()
	header.name = "Header"
	column.add_child(header)
	var title: Label = UiTheme.label("Assistant", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	offline_badge = UiTheme.label("OFFLINE", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	offline_badge.name = "OfflineBadge"
	offline_badge.tooltip_text = "Godot's own offline assistant answered: the assistant backend was not reachable."
	offline_badge.mouse_filter = Control.MOUSE_FILTER_PASS
	offline_badge.visible = false
	header.add_child(offline_badge)

	provider_label = UiTheme.label("No answer yet.", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	provider_label.name = "ProviderLabel"
	column.add_child(provider_label)
	failure_label = _wrapped_label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	failure_label.name = "FailureLabel"
	failure_label.visible = false
	column.add_child(failure_label)

	scroll = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	conversation = VBoxContainer.new()
	conversation.name = "Conversation"
	conversation.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(conversation)

	busy_label = UiTheme.label(BUSY_TEXT, UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
	busy_label.name = "BusyLabel"
	busy_label.visible = false
	column.add_child(busy_label)

	var quick: HFlowContainer = HFlowContainer.new()
	quick.name = "QuickQuestions"
	column.add_child(quick)
	for question: String in QUICK_QUESTIONS:
		var button: Button = Button.new()
		button.text = question
		button.focus_mode = Control.FOCUS_NONE
		button.add_theme_font_size_override(&"font_size", UiTheme.SMALL_FONT_SIZE)
		button.pressed.connect(ask.bind(question))
		quick.add_child(button)
		quick_buttons.append(button)

	var row: HBoxContainer = HBoxContainer.new()
	row.name = "InputRow"
	column.add_child(row)
	line_edit = LineEdit.new()
	line_edit.name = "QuestionField"
	line_edit.placeholder_text = "Ask about the machine..."
	line_edit.max_length = AssistantClient.MAX_QUESTION_CHARS
	line_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Only a click (or F1 with a captured mouse) gives the field the keyboard: Tab and the arrows
	# are bowling keys and must never move focus into it.
	line_edit.focus_mode = Control.FOCUS_CLICK
	line_edit.text_submitted.connect(_on_text_submitted)
	line_edit.text_changed.connect(_on_text_changed)
	line_edit.focus_entered.connect(_on_field_focus_entered)
	line_edit.focus_exited.connect(_on_field_focus_exited)
	line_edit.gui_input.connect(_on_field_gui_input)
	row.add_child(line_edit)
	send_button = Button.new()
	send_button.name = "SendButton"
	send_button.text = "Send"
	send_button.focus_mode = Control.FOCUS_NONE
	send_button.pressed.connect(_on_send_pressed)
	row.add_child(send_button)


func _wrapped_label(text: String, color: Color, font_size: int) -> Label:
	var result: Label = UiTheme.label(text, color, font_size)
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return result


func _connect_services() -> void:
	var client: AssistantClient = client_node()
	if client != null:
		if not client.answered.is_connected(_on_answered):
			client.answered.connect(_on_answered)
		if not client.refused.is_connected(_on_refused):
			client.refused.connect(_on_refused)
		if not client.dropped.is_connected(_on_dropped):
			client.dropped.connect(_on_dropped)
	var runner: AssistantCommandRunner = _runner_node()
	if runner != null and not runner.command_ran.is_connected(_on_command_ran):
		runner.command_ran.connect(_on_command_ran)


## The scene's AssistantClient (null when the scene has none).
func client_node() -> AssistantClient:
	if _client != null and is_instance_valid(_client):
		return _client
	if not is_inside_tree():
		return null
	_client = get_tree().get_first_node_in_group(AssistantClient.GROUP) as AssistantClient
	return _client


func _runner_node() -> AssistantCommandRunner:
	if _runner != null and is_instance_valid(_runner):
		return _runner
	if not is_inside_tree():
		return null
	_runner = get_tree().get_first_node_in_group(AssistantCommandRunner.GROUP) as AssistantCommandRunner
	return _runner


func is_expanded() -> bool:
	return expanded


## True while the question field has the keyboard.
func is_typing() -> bool:
	return line_edit != null and line_edit.has_focus()


func is_busy() -> bool:
	var client: AssistantClient = client_node()
	return client != null and client.busy


func toggle() -> void:
	set_expanded(not expanded)


func set_expanded(open: bool) -> void:
	if open == expanded:
		return
	expanded = open
	if expanded:
		unread = false
	else:
		_release_typing()
	_apply_expanded()
	if expanded and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# The field cannot be clicked while the mouse looks around: give it the keyboard.
		focus_field()


## Gives the question field the keyboard (the panel expands first).
func focus_field() -> void:
	if not expanded:
		set_expanded(true)
	if line_edit != null and line_edit.is_visible_in_tree():
		line_edit.grab_focus()


## Hides the panel's open state: releases the field, collapses to the tab and leaves UiRoot's
## modal list (UiRoot.close_all calls this).
func close() -> void:
	_release_typing()
	if expanded:
		expanded = false
		_apply_expanded()
	var ui: UiRoot = _ui_root()
	if ui != null:
		ui.close_modal(self)


## Sends a question to the assistant (the Send button, Enter and the quick questions). The
## answer or the refusal arrives through the client's signals.
func ask(question: String) -> void:
	var text: String = question.strip_edges()
	if text.is_empty():
		return
	var client: AssistantClient = client_node()
	if client == null:
		_add_line(conversation, "No assistant is available in this scene.", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
		entries.append({"kind": "refused", "text": "no assistant"})
		return
	_connect_services()
	if client.busy:
		# Enter still works while Send is disabled: keep the typed question in the field for later
		# and never log it as asked, so the pending answer cannot read as its answer.
		_on_refused(text, "the assistant is still answering the previous question; your question stays in the field")
		return
	_add_question(text)
	if line_edit != null:
		line_edit.clear()
	client.ask(text)
	_refresh_busy()


func _apply_expanded() -> void:
	if body == null:
		return
	body.visible = expanded
	var width: float = TAB_WIDTH + (BODY_WIDTH + 8.0 if expanded else 0.0)
	offset_left = -EDGE_MARGIN - width
	tab_button.text = TAB_TEXT_UNREAD if unread and not expanded else TAB_TEXT
	tab_button.tooltip_text = "Collapse the assistant (F1)" if expanded else "Open the assistant (F1)"
	_refresh_busy()


func _process(delta: float) -> void:
	_refresh_busy()
	if busy_label != null and busy_label.visible:
		_busy_time += delta
		busy_label.text = BUSY_TEXT + ".".repeat(1 + int(_busy_time * 3.0) % 3)


func _refresh_busy() -> void:
	if busy_label == null:
		return
	var busy: bool = is_busy()
	if busy and not busy_label.visible:
		_busy_time = 0.0
		busy_label.text = BUSY_TEXT + "."
	busy_label.visible = busy
	var empty: bool = line_edit == null or line_edit.text.strip_edges().is_empty()
	send_button.disabled = busy or empty or client_node() == null
	for button: Button in quick_buttons:
		button.disabled = busy or client_node() == null


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.is_action_pressed(&"toggle_assistant"):
		if _other_modal_open():
			return
		toggle()
		get_viewport().set_input_as_handled()
		return
	if is_typing():
		# Safety net: a key the field did not take (F-keys, Esc) never reaches gameplay while
		# the player types.
		if event.is_action_pressed(&"cancel"):
			_release_typing()
			get_viewport().set_input_as_handled()
		elif event is InputEventKey:
			get_viewport().set_input_as_handled()
		return
	if expanded and event.is_action_pressed(&"cancel") and not _other_modal_open() and not _camera_focusing():
		set_expanded(false)
		get_viewport().set_input_as_handled()


## UiRoot's Esc order: an expanded panel takes Esc (it collapses) before the main menu opens.
func wants_cancel() -> bool:
	return expanded and not _camera_focusing()


func _on_field_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"cancel") and not event.is_echo():
		_release_typing()
		line_edit.accept_event()


func _on_text_submitted(text: String) -> void:
	_release_typing()
	ask(text)


func _on_send_pressed() -> void:
	var text: String = line_edit.text
	_release_typing()
	ask(text)


func _on_text_changed(_text: String) -> void:
	_refresh_busy()


func _on_field_focus_entered() -> void:
	# A field focused from code (F1 with a captured mouse, tests) is not editing yet; while it is
	# not, it would let typed keys through to gameplay.
	if not line_edit.is_editing():
		line_edit.edit()
	var ui: UiRoot = _ui_root()
	if ui != null:
		ui.open_modal(self)


func _on_field_focus_exited() -> void:
	var ui: UiRoot = _ui_root()
	if ui != null:
		ui.close_modal(self)


func _release_typing() -> void:
	if line_edit != null and line_edit.has_focus():
		line_edit.release_focus()
	var ui: UiRoot = _ui_root()
	if ui != null:
		ui.close_modal(self)


func _ui_root() -> UiRoot:
	if not is_inside_tree():
		return null
	return UiRoot.find(get_tree())


## True while another panel (a menu) holds the interface.
func _other_modal_open() -> bool:
	var ui: UiRoot = _ui_root()
	return ui != null and ui.has_modal() and not is_typing()


func _camera_focusing() -> bool:
	var rig: CameraRig = CameraRig.find(get_tree())
	return rig != null and rig.is_focusing()


# --- conversation -------------------------------------------------------------------------

func _add_question(text: String) -> void:
	var box: VBoxContainer = _new_entry()
	_add_line(box, "You", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	_add_line(box, text, UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	entries.append({"kind": "question", "text": text})
	_scroll_to_end()


func _on_answered(answer: Dictionary) -> void:
	var provider: String = str(answer.get("provider", ""))
	var offline: bool = bool(answer.get("offline", false))
	var box: VBoxContainer = _new_entry()
	_answer_box = box
	var who: String = "Assistant (%s%s)" % [provider, ", offline" if offline else ""]
	_add_line(box, who, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	var message: String = str(answer.get("message", ""))
	_add_line(box, message, UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	entries.append({"kind": "answer", "text": message, "provider": provider, "offline": offline})
	var citations: Variant = answer.get("citations", [])
	if citations is Array:
		for raw: Variant in citations:
			var line: String = citation_text(raw)
			if line.is_empty():
				continue
			_add_line(box, line, UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
			entries.append({"kind": "citation", "text": line})
	var rejected: Variant = answer.get("rejected", [])
	if rejected is Array:
		for raw: Variant in rejected:
			var item: Dictionary = raw if raw is Dictionary else {}
			var line: String = "Not used (%s): %s" % [str(item.get("kind", "item")), str(item.get("reason", ""))]
			_add_line(box, line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
			entries.append({"kind": "rejected", "text": line})
	provider_label.text = "Answered by: %s" % (provider if not provider.is_empty() else "unknown")
	offline_badge.visible = offline
	var client: AssistantClient = client_node()
	var failure: String = client.last_failure if client != null and offline else ""
	failure_label.text = "Backend not used: %s" % failure if not failure.is_empty() else ""
	failure_label.visible = not failure.is_empty()
	if not expanded:
		unread = true
		_apply_expanded()
	_refresh_busy()
	_scroll_to_end()


func _on_refused(question: String, reason: String) -> void:
	var line: String = "Not sent: %s" % reason
	if not question.is_empty():
		line = "Not sent (\"%s\"): %s" % [question.left(60), reason]
	_add_line(_new_entry(), line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "refused", "text": line})
	_refresh_busy()
	_scroll_to_end()


func _on_dropped(question: String, reason: String) -> void:
	var line: String = "Answer dropped (\"%s\"): %s" % [question.left(60), reason]
	_answer_box = null
	_add_line(_new_entry(), line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "dropped", "text": line})
	_refresh_busy()
	_scroll_to_end()


func _on_command_ran(command: Dictionary, ok: bool, reason: String) -> void:
	var line: String = command_text(command)
	if not ok:
		line = "Skipped: %s (%s)" % [line, reason]
	var box: VBoxContainer = _command_box()
	_add_line(box, line, UiTheme.DIM_TEXT_COLOR if ok else UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "command", "text": line, "ok": ok})
	if _pending_card != null and is_instance_valid(_pending_card) and _pending_card.get_parent() == box:
		# The card goes under the line that names it.
		box.move_child(_pending_card, -1)
	_pending_card = null
	_scroll_to_end()


## Where command lines and cards go: under the latest answer, else a new entry.
func _command_box() -> VBoxContainer:
	if _answer_box == null or not is_instance_valid(_answer_box):
		_answer_box = _new_entry()
	return _answer_box


# --- cards (show_info, show_repair_step, show_doc_reference) ------------------------------------

func _on_info_requested(component_id: StringName) -> void:
	var id: String = String(component_id)
	var index: AssistantDataIndex = _data_index()
	var entry: Dictionary = index.component(id) if index != null else {}
	if entry.is_empty():
		_decline("no registry entry for '%s'" % id)
		return
	var snapshot: Dictionary = _snapshot()
	var lines: PackedStringArray = PackedStringArray()
	var sw: Dictionary = index.switch_by_component.get(id, {})
	var source: String = citation_text(sw.get("source"))
	if not sw.is_empty() and not source.is_empty():
		lines.append("Switch %s: %s" % [str(sw.get("switch_id", "")).to_upper(), str(sw.get("detects", ""))])
		lines.append(source)
	var readings: Variant = snapshot.get("sensor_readings")
	if readings is Dictionary and (readings as Dictionary).has(id):
		lines.append("Reading: %s (simulator)" % str((readings as Dictionary)[id]))
	for inspected: Variant in snapshot.get("inspected_components", []):
		if inspected is Dictionary and str((inspected as Dictionary).get("component_id", "")) == id:
			var observed: Dictionary = (inspected as Dictionary).get("observed", {})
			var parts: PackedStringArray = PackedStringArray()
			for field: Variant in observed:
				parts.append("%s = %s" % [str(field).replace("_", " "), str(observed[field])])
			lines.append("You observed: %s" % (", ".join(parts) if not parts.is_empty() else "nothing recorded"))
	var policy: AssistantPolicy = AssistantPolicy.build(snapshot, index)
	if policy.perm("highlight_suspects") and not policy.case_closed and policy.suspect_component_ids.has(id):
		lines.append("Part of a cause in play for the open case")
	for ref: Variant in entry.get("doc_refs", []):
		var text: String = citation_text(AssistantDataIndex.citation(ref))
		if not text.is_empty():
			lines.append("Documented in: %s" % text.trim_prefix("Source: "))
	# Other names the data gives the part, each with its own source tag (an alias Kyle supplied
	# is "field experience" or "inferred", never shown as a manual name).
	for raw_alias: Variant in entry.get("aliases", []):
		if raw_alias is Dictionary and str((raw_alias as Dictionary).get("alias", "")) != "":
			var alias: Dictionary = raw_alias
			var tag: String = str(alias.get("source_tag", AssistantDataIndex.source_tag_of(alias.get("source"))))
			lines.append("Also called \"%s\" [%s]" % [alias["alias"], AssistantDataIndex.source_tag_text(tag)])
	_show_card("info", "%s (%s)" % [index.display_name(id), id], lines)


func _on_repair_step_requested(step_id: StringName) -> void:
	var id: String = String(step_id)
	var index: AssistantDataIndex = _data_index()
	if index == null:
		_decline("no data")
		return
	var snapshot: Dictionary = _snapshot()
	var policy: AssistantPolicy = AssistantPolicy.build(snapshot, index)
	if not policy.perm("step_guidance"):
		_decline("step_guidance is not permitted at this level")
		return
	for proc: Dictionary in policy.allowed_procedures:
		for raw: Variant in proc.get("steps", []):
			if not (raw is Dictionary) or str((raw as Dictionary).get("step_id", "")) != id:
				continue
			var step: Dictionary = raw
			var lines: PackedStringArray = PackedStringArray()
			lines.append("Step %d: %s" % [int(step.get("order", 0)), str(step.get("description", ""))])
			var target: String = str(step.get("target_component_id", ""))
			if not target.is_empty():
				lines.append("Target: %s (%s)" % [index.display_name(target), target])
			var tool: Variant = step.get("tool")
			lines.append("Tool: %s" % str(tool) if tool is String and not str(tool).is_empty() else "Tool: none named in the data")
			# A step without a citation shows its source tag or the data's own marker
			# (gameplay_assumption, TODO(UNVERIFIED)), never as an unmarked fact.
			lines.append(source_text(step.get("source", proc.get("source"))))
			var done: bool = false
			for entry: Variant in snapshot.get("completed_steps", []):
				if entry is Dictionary and str((entry as Dictionary).get("procedure_id", "")) == str(proc.get("procedure_id", "")) and str((entry as Dictionary).get("step_id", "")) == id:
					done = true
			lines.append("Done" if done else "Not done yet")
			_show_card("repair_step", "Repair step: %s" % str(proc.get("title", proc.get("procedure_id", ""))), lines)
			return
	if policy.case_closed:
		_decline("no case is open")
	elif policy.known_step_ids.has(id):
		_decline("step '%s' belongs to a cause this level does not allow" % id)
	else:
		_decline("no documented step '%s' for the code(s) in play" % id)


func _on_doc_reference_requested(doc_id: String, page: String) -> void:
	var index: AssistantDataIndex = _data_index()
	if index == null or not index.is_known_doc(doc_id):
		_decline("unknown document '%s'" % doc_id)
		return
	if not index.is_valid_doc_page(doc_id, page):
		_decline("page '%s' is not a page of %s" % [page, doc_id])
		return
	var lines: PackedStringArray = PackedStringArray()
	var where: String = "%s, p. %s" % [doc_id, page]
	var pdf: int = index.cited_pdf_page(doc_id, page)
	if pdf > 0:
		where += " (PDF p. %d)" % pdf
	lines.append(where)
	var sections: PackedStringArray = index.cited_sections(doc_id, page)
	for section: String in sections:
		lines.append("Section: %s" % section)
	if sections.is_empty():
		lines.append("The data cites no section on this page.")
	_show_card("doc_reference", "Reference: %s" % str(index.doc_titles.get(doc_id, doc_id)), lines)


func _show_card(card: String, title: String, lines: PackedStringArray) -> void:
	if conversation == null:
		_decline("the assistant panel is not built")
		return
	var box: VBoxContainer = _command_box()
	var frame: PanelContainer = PanelContainer.new()
	frame.name = "Card"
	var style: StyleBoxFlat = UiTheme.panel_box()
	style.bg_color = Color(UiTheme.PANEL_BORDER.r, UiTheme.PANEL_BORDER.g, UiTheme.PANEL_BORDER.b, 0.25)
	frame.add_theme_stylebox_override(&"panel", style)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 2)
	frame.add_child(column)
	_add_line(column, title, UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	for line: String in lines:
		_add_line(column, line, UiTheme.INFO_COLOR if line.begins_with("Source: ") else UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	box.add_child(frame)
	_pending_card = frame
	var all: PackedStringArray = PackedStringArray([title])
	all.append_array(lines)
	entries.append({"kind": "card", "card": card, "text": "\n".join(all)})
	if not expanded:
		unread = true
		_apply_expanded()
	_scroll_to_end()


## Tells the runner the request was not shown (the command is reported skipped).
func _decline(reason: String) -> void:
	var runner: AssistantCommandRunner = _runner_node()
	if runner != null:
		runner.decline(reason)


func _data_index() -> AssistantDataIndex:
	var data: CoreData = Config.core_data()
	return AssistantDataIndex.for_data(data) if data != null else null


## The AssistanceFilter snapshot at the current level ({} without a lane): what the cards may show.
func _snapshot() -> Dictionary:
	var lane: LaneController = LaneController.find(get_tree()) if is_inside_tree() else null
	if lane == null:
		return {}
	var client: AssistantClient = client_node()
	return lane.context_snapshot(client.scene_info() if client != null else {})


## A data "source" value as one line, its source tag shown distinctly:
## - a citation: "Source [manual]: doc_id, p. page, section (PDF p. N)";
## - a source-tagged object without doc_id ({"source_tag", "note"}): "Source [field experience
##   (not in the manual)]: note";
## - null: "Source: unspecified in manual";
## - a provenance string: "Provenance: gameplay_assumption" (or "TODO(UNVERIFIED)").
static func source_text(raw: Variant) -> String:
	var cited: String = citation_text(raw)
	if not cited.is_empty():
		return "Source [manual]: " + cited.trim_prefix("Source: ")
	if raw == null:
		return "Source: " + AssistantDataIndex.UNSPECIFIED
	if raw is Dictionary:
		var src: Dictionary = raw
		var tag: String = AssistantDataIndex.source_tag_of(src)
		var note: String = str(src.get("note", ""))
		return "Source [%s]%s" % [AssistantDataIndex.source_tag_text(tag) if not tag.is_empty() else "unknown", ": " + note if not note.is_empty() else ""]
	return "Provenance: %s" % str(raw)


## "Source: doc_id, p. page, section" from an answer's citation ("" for a malformed one).
static func citation_text(raw: Variant) -> String:
	if not (raw is Dictionary):
		return ""
	var citation: Dictionary = raw
	var doc_id: String = str(citation.get("doc_id", ""))
	var page: String = str(citation.get("page", ""))
	var section: String = str(citation.get("section", ""))
	if doc_id.is_empty():
		return ""
	var text: String = "Source: %s, p. %s" % [doc_id, page]
	if not section.is_empty():
		text += ", %s" % section
	var pdf: Variant = citation.get("pdf_page")
	if pdf is int:
		text += " (PDF p. %d)" % int(pdf)
	return text


## What the runner was asked to show, in generic words with the components' data names.
func command_text(command: Dictionary) -> String:
	var kind: String = str(command.get("type", ""))
	match kind:
		"focus_camera":
			return "Camera on: %s" % _name_of(command.get("component_id"))
		"highlight":
			var role: String = str(command.get("role", ""))
			var word: String = str(ROLE_WORDS.get(role, role))
			if role == "suspected" and not _permitted("highlight_suspects"):
				return "Highlight (%s)" % word
			var names: PackedStringArray = PackedStringArray()
			var ids: Variant = command.get("component_ids", [])
			if ids is Array:
				for id: Variant in ids:
					names.append(_name_of(id))
			return "Highlighted (%s): %s" % [word, ", ".join(names)]
		"clear_highlights":
			return "Cleared the assistant's highlights"
		"show_info":
			return "Info card: %s" % _name_of(command.get("component_id"))
		"show_repair_step":
			return "Repair step: %s" % str(command.get("step_id", ""))
		"show_doc_reference":
			return "Reference: %s, p. %s" % [str(command.get("doc_id", "")), str(command.get("page", ""))]
		"demonstrate_normal_operation":
			return "Normal operation shown: %s" % _name_of(command.get("component_id"))
	return "Request: %s" % kind


func _name_of(id: Variant) -> String:
	var text: String = str(id) if id != null else ""
	if text.is_empty():
		return "?"
	return ComponentRegistry.display_name(StringName(text))


## A permission of the AssistanceFilter snapshot at the current level.
func _permitted(permission: String) -> bool:
	var lane: LaneController = LaneController.find(get_tree()) if is_inside_tree() else null
	if lane == null:
		return false
	var permissions: Variant = lane.context_snapshot().get("permissions", {})
	return permissions is Dictionary and bool((permissions as Dictionary).get(permission, false))


func _new_entry() -> VBoxContainer:
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 2)
	conversation.add_child(box)
	return box


func _add_line(box: VBoxContainer, text: String, color: Color, font_size: int) -> Label:
	var label: Label = _wrapped_label(text, color, font_size)
	box.add_child(label)
	return label


func _scroll_to_end() -> void:
	if scroll != null and is_inside_tree():
		_scroll_now.call_deferred()


func _scroll_now() -> void:
	if scroll != null and is_instance_valid(scroll):
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
