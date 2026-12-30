class_name AssistantPanel
extends Control
## The AI mechanic assistant panel (Track 3 deliverable 7, SPEC sections 13 and 21).
##
## Docked at the right edge and collapsed to its tab, cell 9 of the workstation's rail, by default. toggle_assistant (F1) or the
## tab expands and collapses it. Expanded it shows the conversation, a question field with a Send
## button, proposed questions, a busy indicator, the lane and the part a question is about, and a
## status line naming who answers.
##
## Two ways to an answer. While the link to the backend stands, a question goes to the full assistant:
## AssistantStream writes an AnswerLog, statement by statement, each stamped with its source. Without a
## backend, or when it fails before its first statement, AssistantClient answers as it did before
## (the backend's basic route, then Godot's own OfflineAssistant); the status line then names
## answer["provider"], with an "OFFLINE" badge when answer["offline"] is true.
##
## A basic answer shows the AssistantClient's result (message, citations, the validator's
## rejections), from AssistantCommandRunner.command_ran (what the runner showed or skipped), and
## from ComponentRegistry.display_name for component names. A separate note explains how the
## simulator handles references to lockout. The panel never runs a command, never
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

const TAB_WIDTH: float = Workstation.CELL
## Width of the body until the player drags its edge.
const BODY_WIDTH: float = 400.0
const MIN_WIDTH: float = 340.0
const MAX_WIDTH: float = 720.0
const TEXT_SCALES: Array[float] = [0.85, 1.0, 1.15, 1.3, 1.5]
const MAX_EARLIER: int = 10
const MAX_ENTRIES: int = 60
const MAX_PROPOSALS: int = 4
## Tool buttons of the header: [name, text, what it does].
const TOOLS: Array[Array] = [
	["New", "New", "Begin a new conversation. This one stays under Earlier."], ["Clear", "Clear", "Delete this conversation, here and in the database"],
	["Earlier", "Earlier", "Open an earlier conversation"], ["Smaller", "A-", "Smaller letters"], ["Larger", "A+", "Larger letters"],
]
const SETTINGS: String = "user://assistant.cfg"
## Vertical span of the dock (fractions of the screen height; gameplay_assumption: UI layout).
const DOCK_TOP: float = 0.08
const DOCK_BOTTOM: float = 0.92
const EDGE_MARGIN: float = 8.0
const TAB_TEXT: String = "F1"
const TAB_TEXT_UNREAD: String = "new"
const BUSY_TEXT: String = "Waiting for the assistant"
const PLACEHOLDER: String = "Ask about the machine..."
## Generic prompts only: none names a fault, a cause or a part.
const QUICK_QUESTIONS: Array[String] = [
	"What does the display show?",
	"What should I check next?",
	"Is the machine safe to work on?",
]
## Words for the assistant's highlight roles (the runner refuses every other role).
const ROLE_WORDS: Dictionary = {"suspected": "suspected", "repair_step": "repair step", "selected": "selected"}


## How the view moves while the conversation grows.
enum Follow {
	QUESTION,  ## Down, until the newest question has reached the top. Its answer is then read from the beginning.
	END,       ## Always to the last line: the player has gone there.
	FREE,      ## Not at all: the player is reading elsewhere.
}


## A conversation of this run of the game. It can be opened again on the level it was held on.
class Talk:
	extends RefCounted
	var box: VBoxContainer = null
	## Where the assistant goes on, "" when it begins anew.
	var chat_id: String = ""
	## Everything the database may hold of it.
	var chat_ids: PackedStringArray = PackedStringArray()
	var title: String = ""
	var session: String = ""
	var level: StringName = &""
	var reveal: bool = false


## Tests give the settings a file of their own.
static var settings_path: String = SETTINGS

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
var line_edit: QuestionField = null
var send_button: Button = null
var stream: AssistantStream = null
var actions: AssistantActions = null
## What an answer has put on the screen, to be taken back.
var on_screen: ShownStrip = null
var lanes: LaneChips = null
var part_button: Button = null
var part_clear: Button = null
var picker: PartPicker = null
var page: ManualPage = null
var proposals: HFlowContainer = null
var earlier_menu: PopupMenu = null
var body_width: float = BODY_WIDTH
var text_scale: float = 1.0
## Whether the mouse turns the view now, so nothing can be clicked. A test without a window sets its own.
var looks_around: Callable = func() -> bool: return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED

var _client: AssistantClient = null
var _runner: AssistantCommandRunner = null
var _busy_time: float = 0.0
## The entry box of the latest answer: command_ran lines are added under it.
var _answer_box: VBoxContainer = null
var _expert := false
## The card the current request built: placed under its command line when command_ran arrives.
var _pending_card: Control = null
var _talk: Talk = Talk.new()
var _earlier: Array[Talk] = []
var _wanted_width: float = BODY_WIDTH
var _picked: StringName = &""
var _tools: Dictionary[String, Button] = {}
var _grip: PanelGrip = null
var _pile: VBoxContainer = null
var _busy_row: HBoxContainer = null
var _quick: HFlowContainer = null
var _latest: Button = null
var _intro: AssistantIntro = null
var _mark: Control = null
var _mark_status: StringName = UiTheme.OFFLINE
var _link_words: String = ""
var _refresh_in: float = 0.0
var _follow: Follow = Follow.QUESTION
var _placed: int = 0
## The entry of the newest question.
var _newest: Control = null
## An entry or a card to bring into view, once it is laid out.
var _look_at: Control = null
var _look_wait: int = 0
var _card: Control = null
var _clear_until: int = 0


func _enter_tree() -> void:
	for connection: Array in _request_connections():
		var sig: Signal = connection[0]
		if not sig.is_connected(connection[1] as Callable):
			sig.connect(connection[1] as Callable)


func _ready() -> void:
	# The player may pause the machines and go on reading.
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 1.0
	offset_top = 0.0
	offset_bottom = 0.0
	offset_right = -EDGE_MARGIN
	_load_settings()
	_build()
	_fit_width()
	get_parent_control().resized.connect(_fit_width)
	_connect_services()
	Config.settings_changed.connect(_settings_changed)
	_settings_changed()


## A previous Beginner answer can name the exact failed part. Keep that
## transcript for assisted play without carrying its hints into Expert.
func _settings_changed() -> void:
	var expert := Config.assistance_level == AssistanceFilter.LEVEL_EXPERT
	if expert == _expert:
		_apply_expanded()
		return
	_expert = expert
	_answer_box = null
	for entry: Control in conversation.get_children():
		entry.visible = not expert or entry.get_meta(&"expert", false)
	unread = false
	tab_button.text = tab_text()
	_link_words = ""
	provider_label.text = "Expert · Controller readings and reference" if expert else "Assistant ready"
	offline_badge.hide()
	failure_label.hide()
	_to_latest()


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
		[EventBus.selection_changed, _on_pointed_at],
		[EventBus.camera_target_changed, _on_pointed_at],
	]


func _build() -> void:
	tab_button = Button.new()
	tab_button.name = "TabButton"
	tab_button.text = TAB_TEXT
	tab_button.tooltip_text = "Assistant (F1)"
	tab_button.focus_mode = Control.FOCUS_NONE
	tab_button.anchor_left = 1.0
	tab_button.anchor_right = 1.0
	tab_button.anchor_top = 0.5
	tab_button.anchor_bottom = 0.5
	tab_button.offset_left = -TAB_WIDTH
	tab_button.offset_top = Workstation.cell_offset(Workstation.ASK_KEY) - Workstation.rail_height() * 0.5
	tab_button.offset_bottom = tab_button.offset_top + Workstation.CELL
	# The rail's cell drawing replaces the button's own look. Its text stays for the screen reader.
	for style: StringName in [&"normal", &"hover", &"pressed", &"disabled", &"hover_pressed"]:
		tab_button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
		tab_button.add_theme_color_override(state, Color.TRANSPARENT)
	tab_button.draw.connect(_draw_tab)
	tab_button.pressed.connect(toggle)
	add_child(tab_button)

	body = PanelContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_STOP
	body.anchor_top = DOCK_TOP
	body.anchor_bottom = DOCK_BOTTOM
	body.anchor_right = 1.0
	body.offset_right = -TAB_WIDTH - EDGE_MARGIN
	# Nearly opaque: the expanded panel sits over the mechanic HUD and must stay readable.
	var body_box: InkBox = UiTheme.panel_box()
	body_box.bg_color = Color(UiTheme.PANEL_COLOR.r, UiTheme.PANEL_COLOR.g, UiTheme.PANEL_COLOR.b, 1.0)
	body.add_theme_stylebox_override(&"panel", body_box)
	add_child(body)
	_grip = PanelGrip.new()
	_grip.name = "Grip"
	_grip.anchor_top = DOCK_TOP
	_grip.anchor_bottom = DOCK_BOTTOM
	_grip.offset_left = -4.0
	_grip.offset_right = 5.0
	_grip.dragged.connect(func(by: float) -> void: set_body_width(body_width - by))
	_grip.first_width_asked.connect(func() -> void: set_body_width(BODY_WIDTH))
	_grip.let_go.connect(_save_settings)
	add_child(_grip)

	var column: VBoxContainer = VBoxContainer.new()
	column.name = "Column"
	body.add_child(column)

	var header: HBoxContainer = HBoxContainer.new()
	header.name = "Header"
	column.add_child(header)
	var title: Label = UiTheme.label("Assistant", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	title.add_theme_font_override(&"font", UiTheme.bold_font())
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override(&"separation", 4)
	header.add_child(title)
	_add_tools(header)
	var status: HBoxContainer = HBoxContainer.new()
	status.name = "Status"
	column.add_child(status)
	_mark = Control.new()
	_mark.custom_minimum_size = Vector2(14.0, 16.0)
	_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mark.draw.connect(func() -> void: UiTheme.draw_status(_mark, Vector2(7.0, 9.0), 5.5, _mark_status))
	status.add_child(_mark)
	offline_badge = UiTheme.label("OFFLINE", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	offline_badge.name = "OfflineBadge"
	offline_badge.tooltip_text = "Godot's own offline assistant answered: the assistant backend was not reachable."
	offline_badge.mouse_filter = Control.MOUSE_FILTER_PASS
	offline_badge.visible = false

	provider_label = _wrapped_label("No answer yet.", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	provider_label.name = "ProviderLabel"
	provider_label.mouse_filter = Control.MOUSE_FILTER_PASS
	status.add_child(provider_label)
	status.add_child(offline_badge)
	failure_label = _wrapped_label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	failure_label.name = "FailureLabel"
	failure_label.visible = false
	column.add_child(failure_label)
	_add_subject_row(column)
	on_screen = ShownStrip.new()
	column.add_child(on_screen)

	var desk: MarginContainer = MarginContainer.new()
	desk.name = "Desk"
	desk.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(desk)
	scroll = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	desk.add_child(scroll)
	_pile = VBoxContainer.new()
	_pile.name = "Pile"
	_pile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_pile)
	_intro = AssistantIntro.new()
	_intro.name = "Intro"
	_pile.add_child(_intro)
	_begin_talk()
	_latest = _small_button("Latest", "Down to the newest line", _to_latest)
	_latest.size_flags_horizontal = Control.SIZE_SHRINK_END
	_latest.size_flags_vertical = Control.SIZE_SHRINK_END
	_latest.theme = UiTheme.recommended_action()
	_latest.hide()
	desk.add_child(_latest)
	page = ManualPage.new()
	page.name = "ManualPage"
	page.text_scale = text_scale
	page.closed.connect(_show_conversation)
	desk.add_child(page)
	picker = PartPicker.new()
	picker.name = "PartPicker"
	picker.picked.connect(_on_part_picked)
	picker.closed.connect(_show_conversation)
	picker.field.focus_entered.connect(_on_field_focus_entered)
	picker.field.focus_exited.connect(_on_field_focus_exited)
	desk.add_child(picker)

	_busy_row = HBoxContainer.new()
	_busy_row.name = "BusyRow"
	_busy_row.hide()
	column.add_child(_busy_row)
	_busy_row.add_child(PinLamps.new())
	busy_label = UiTheme.label(BUSY_TEXT, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	busy_label.name = "BusyLabel"
	busy_label.visible = false
	busy_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	busy_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_busy_row.add_child(busy_label)

	proposals = HFlowContainer.new()
	proposals.name = "Proposals"
	proposals.hide()
	column.add_child(proposals)
	var quick: HFlowContainer = HFlowContainer.new()
	quick.name = "QuickQuestions"
	_quick = quick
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
	line_edit = QuestionField.new()
	line_edit.name = "QuestionField"
	line_edit.placeholder_text = PLACEHOLDER
	line_edit.max_length = AssistantClient.MAX_QUESTION_CHARS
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
	send_button.size_flags_vertical = Control.SIZE_SHRINK_END
	send_button.custom_minimum_size.x = 58.0
	send_button.pressed.connect(_on_send_pressed)
	row.add_child(send_button)
	_set_scale(text_scale)


func _add_tools(header: HBoxContainer) -> void:
	var presses: Dictionary[String, Callable] = {
		"New": new_talk, "Clear": _on_clear, "Earlier": _open_earlier, "Smaller": _step_scale.bind(-1), "Larger": _step_scale.bind(1),
	}
	for tool: Array in TOOLS:
		var button: Button = _small_button(tool[1], tool[2], presses[tool[0]])
		button.name = tool[0]
		_make_narrow(button)
		header.add_child(button)
		_tools[tool[0]] = button
	earlier_menu = PopupMenu.new()
	earlier_menu.name = "EarlierMenu"
	earlier_menu.id_pressed.connect(_reopen)
	_tools["Earlier"].add_child(earlier_menu)


## A button with little room beside its words.
static func _make_narrow(button: Button) -> void:
	var fills: Dictionary[StringName, Color] = {&"normal": UiTheme.PLATE_COLOR, &"hover": UiTheme.PLATE_HOVER, &"pressed": UiTheme.PLATE_DOWN, &"disabled": UiTheme.PANEL_COLOR}
	for state: StringName in fills:
		var narrow: InkBox = UiTheme.action_style(fills[state], UiTheme.PANEL_BORDER if state != &"disabled" else UiTheme.HAIRLINE)
		narrow.content_margin_left = 5.0
		narrow.content_margin_right = 5.0
		button.add_theme_stylebox_override(state, narrow)


## What a question is about: the lane, and the part that "this" means.
func _add_subject_row(column: VBoxContainer) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Subject"
	row.add_theme_constant_override(&"separation", 4)
	column.add_child(row)
	lanes = LaneChips.new()
	lanes.name = "Lanes"
	lanes.chosen.connect(_on_lane_chosen)
	row.add_child(lanes)
	part_button = _small_button("", "The part that \"this\" means. Click a part in the hall or choose one here.", _toggle_picker)
	part_button.name = "Part"
	part_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	part_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	part_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_make_narrow(part_button)
	row.add_child(part_button)
	part_clear = _small_button("X", "Forget the chosen part", _pick_none)
	part_clear.name = "PartClear"
	_make_narrow(part_clear)
	row.add_child(part_clear)


func set_body_width(wanted: float) -> void:
	_wanted_width = clampf(wanted, MIN_WIDTH, MAX_WIDTH)
	_fit_width()


## The panel never gets so wide that an instrument beside it would leave the screen.
func _fit_width() -> void:
	var room: float = get_parent_area_size().x - TAB_WIDTH - 5.0 * EDGE_MARGIN - StationPanel.WIDTH
	body_width = clampf(_wanted_width, MIN_WIDTH, maxf(MIN_WIDTH, room))
	_fit_proposals()
	_apply_expanded()


func _small_button(words: String, tip: String, on_press: Callable) -> Button:
	var button: Button = Button.new()
	button.text = words
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override(&"font_size", UiTheme.SMALL_FONT_SIZE)
	button.pressed.connect(on_press)
	return button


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
	if stream != null:
		return
	stream = AssistantStream.new()
	stream.name = "AssistantStream"
	add_child(stream)
	stream.fell_back.connect(_on_fell_back)
	stream.ended.connect(_on_stream_ended)
	if stream.chat != null:
		stream.chat.told.connect(_on_told)
		stream.chat.dropped.connect(_on_dropped)
		stream.chat.forgotten.connect(_on_forgotten)
	actions = stream.actions
	if actions != null:
		actions.page_wanted.connect(_open_spoken_of)
		actions.page_closed.connect(_show_conversation)
		actions.information_closed.connect(_remove_card)
		actions.changed.connect(_mark_actions)
		on_screen.take_back_asked.connect(actions.take_back_keys)
		on_screen.all_asked.connect(actions.take_back_all)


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


## True while the question field or the search for a part has the keyboard.
func is_typing() -> bool:
	return line_edit != null and (line_edit.has_focus() or picker.field.has_focus())


func is_busy() -> bool:
	var client: AssistantClient = client_node()
	return client != null and client.busy or stream != null and stream.is_busy()


func toggle() -> void:
	set_expanded(not expanded)


func set_expanded(open: bool) -> void:
	if open == expanded:
		return
	expanded = open
	if expanded:
		unread = false
		_refresh_in = 0.0
	else:
		_release_typing()
	_apply_expanded()
	if expanded and looks_around.call():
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
	if is_busy():
		# Enter still works while Send is disabled: keep the typed question in the field for later
		# and never log it as asked, so the pending answer cannot read as its answer.
		_on_refused(text, "the assistant is still answering the previous question; your question stays in the field")
		return
	_show_conversation()
	_intro.hide()
	_follow = Follow.QUESTION
	if line_edit != null:
		line_edit.clear()
	if not _ask_full(text, client):
		_ask_basic(text, client)
	_refresh_busy()


## The full assistant, while the link to the backend stands.
func _ask_full(text: String, client: AssistantClient) -> bool:
	var controller: LaneController = LaneController.find(get_tree())
	if controller == null or not stream.is_ready():
		return false
	var number: int = lane_number()
	# After a change of the level or the session the assistant remembers nothing of what stands above.
	var anew: bool = stream.chat.chat_id.is_empty() and not _talk.chat_ids.is_empty()
	if not stream.ask(text, controller.context_snapshot(client.scene_of_question(), number), number, conversation, text_scale):
		return false
	var entry: AnswerLog = stream.entry
	if anew:
		var line: Label = _add_line(conversation, "The level or the session has changed. The assistant begins anew here.", UiTheme.FAINT_COLOR, UiTheme.SMALL_FONT_SIZE)
		conversation.move_child(line, entry.get_index())
	_newest = entry
	entry.page_asked.connect(open_page)
	entry.action_asked.connect(_on_action_asked.bind(entry))
	entry.retry_asked.connect(ask)
	# An information card the answer opens stands under it.
	_answer_box = entry
	entries.append({"kind": "question", "text": text})
	_name_talk(text)
	_trim()
	return true


func _ask_basic(text: String, client: AssistantClient) -> void:
	_add_question(text)
	client.lane_number = lane_number()
	client.ask(text)


## The conversation the backend stores under this id belongs to what is on the screen.
func _on_told(event: StringName, data: Dictionary) -> void:
	var id: String = str(data.get("chat_id", ""))
	if event == &"plan" and not _talk.chat_ids.has(id):
		_talk.chat_ids.append(id)


func _on_fell_back(question: String, why: String) -> void:
	for i: int in range(entries.size() - 1, -1, -1):
		if entries[i]["kind"] == "question":
			entries.remove_at(i)
			break
	_ask_basic(question, client_node())
	_add_line(_new_entry(), "The full assistant did not answer: %s. The basic one takes the question." % why, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	_refresh_busy()


func _on_stream_ended(entry: AnswerLog) -> void:
	entries.append({"kind": "answer", "text": entry.as_text(), "provider": stream.chat.model_name(), "offline": false})
	_mark_actions()
	_propose()
	# The status line may still name who gave the last basic answer.
	_link_words = ""
	_refresh_link()
	if not expanded:
		unread = true
		_apply_expanded()
	_refresh_busy()


func _apply_expanded() -> void:
	if body == null:
		return
	body.visible = expanded
	_grip.visible = expanded
	var width: float = TAB_WIDTH + (body_width + EDGE_MARGIN if expanded else 0.0)
	offset_left = -EDGE_MARGIN - width
	tab_button.text = TAB_TEXT_UNREAD if unread and not expanded else tab_text()
	tab_button.tooltip_text = "%s the assistant (%s)" % ["Collapse" if expanded else "Open", tab_text()]
	tab_button.queue_redraw()
	_refresh_busy()


func _draw_tab() -> void:
	Workstation.draw_cell(tab_button, Vector2.ZERO, Workstation.ASK_KEY, "ASK", &"", tab_button.text, expanded or unread, tab_button.is_hovered())


## The name of the key that opens the panel, for its cell on the rail.
static func tab_text() -> String:
	var words: String = MechanicUiText.key_name(Config.TOGGLE_ASSISTANT)
	return words if words != "-" else TAB_TEXT


func _process(delta: float) -> void:
	_refresh_busy()
	if stream != null and stream.is_busy():
		busy_label.text = stream.stage()
	elif busy_label != null and busy_label.visible:
		_busy_time += delta
		busy_label.text = BUSY_TEXT + ".".repeat(1 + int(_busy_time * 3.0) % 3)
	if not expanded:
		return
	_follow_growth()
	_refresh_in -= delta / maxf(0.001, Engine.time_scale)
	if _refresh_in <= 0.0:
		_refresh_in = 0.25
		_refresh_surroundings()


func _refresh_busy() -> void:
	if busy_label == null:
		return
	var busy: bool = is_busy()
	if busy and not busy_label.visible:
		_busy_time = 0.0
		busy_label.text = BUSY_TEXT + "."
	busy_label.visible = busy
	_busy_row.visible = busy
	var empty: bool = line_edit == null or line_edit.text.strip_edges().is_empty()
	var streaming: bool = stream != null and stream.is_busy()
	send_button.text = "Stop" if streaming else "Send"
	send_button.disabled = not streaming and (busy or empty or client_node() == null)
	for button: Node in proposals.get_children():
		(button as Button).disabled = busy
	for words: String in ["New", "Clear", "Earlier"]:
		_tools[words].disabled = busy
	for button: Button in quick_buttons:
		button.disabled = busy or client_node() == null


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.is_action_pressed(&"toggle_assistant"):
		if _other_modal_open():
			return
		# While the mouse looks around, the key first gives the cursor, so a page can be clicked.
		if expanded and not is_typing() and looks_around.call():
			focus_field()
		else:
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
		if page.visible or picker.visible:
			_show_conversation()
		else:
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
	if stream != null and stream.is_busy():
		stream.stop()
		return
	var text: String = line_edit.text
	_release_typing()
	ask(text)


func _on_text_changed() -> void:
	_refresh_busy()


func _on_field_focus_entered() -> void:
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
	if picker != null and picker.field.has_focus():
		picker.field.release_focus()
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
	box.add_child(AnswerLog.tear())
	var asked: Label = _sized_label(text, UiTheme.INK_COLOR, AnswerLog.TEXT_SIZE)
	asked.add_theme_font_override(&"font", UiTheme.bold_font())
	box.add_child(AnswerLog.strip(asked, AssistantStream.place(lane_number())))
	entries.append({"kind": "question", "text": text})
	_newest = box
	_name_talk(text)
	_trim()


func _on_answered(answer: Dictionary) -> void:
	var provider: String = str(answer.get("provider", ""))
	var offline: bool = bool(answer.get("offline", false))
	_answer_box = _new_entry()
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	_answer_box.add_child(row)
	var stamp: AnswerStamp = AnswerStamp.new()
	stamp.word = "BASIC"
	stamp.tooltip_text = "The basic assistant (%s) answers from the game's own data" % provider
	row.add_child(stamp)
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 2)
	row.add_child(box)
	var message: String = str(answer.get("message", ""))
	_add_line(box, message, UiTheme.TEXT_COLOR, AnswerLog.TEXT_SIZE)
	var lower := message.to_lower()
	if lower.contains("lockout") or lower.contains("lock out") or lower.contains("locked out") or lower.contains("lock it off"):
		_add_line(box, MechanicUiText.GAME_STOP_NOTE, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "answer", "text": message, "provider": provider, "offline": offline})
	var citations: Variant = answer.get("citations", [])
	if citations is Array:
		for raw: Variant in citations:
			var line: String = citation_text(raw)
			if line.is_empty():
				continue
			_add_line(box, line, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
			entries.append({"kind": "citation", "text": line})
	var rejected: Variant = answer.get("rejected", [])
	if rejected is Array:
		for raw: Variant in rejected:
			var item: Dictionary = raw if raw is Dictionary else {}
			var line: String = "Not used (%s): %s" % [str(item.get("kind", "item")), str(item.get("reason", ""))]
			_add_line(box, line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
			entries.append({"kind": "rejected", "text": line})
	var copy: Button = _small_button("Copy", "Copy this answer", func() -> void: DisplayServer.clipboard_set(message))
	copy.size_flags_horizontal = Control.SIZE_SHRINK_END
	box.add_child(copy)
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


func _on_refused(question: String, reason: String) -> void:
	var line: String = "Not sent: %s" % reason
	if not question.is_empty():
		line = "Not sent (\"%s\"): %s" % [question.left(60), reason]
	_add_line(_new_entry(), line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "refused", "text": line})
	_refresh_busy()
	_to_latest()


func _on_dropped(question: String, reason: String) -> void:
	var line: String = "Answer dropped (\"%s\"): %s" % [question.left(60), reason]
	_answer_box = null
	_add_line(_new_entry(), line, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	entries.append({"kind": "dropped", "text": line})
	_refresh_busy()
	_to_latest()


func _on_command_ran(command: Dictionary, ok: bool, reason: String) -> void:
	var line: String = command_text(command)
	if not ok:
		line = "Skipped: %s (%s)" % [line, reason]
	entries.append({"kind": "command", "text": line, "ok": ok})
	if actions != null and actions.running:
		# The button of the action shows that it is on, and a refusal is noted under the answer.
		_pending_card = null
		return
	var box: VBoxContainer = _command_box()
	_add_line(box, line, UiTheme.DIM_TEXT_COLOR if ok else UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	if _pending_card != null and is_instance_valid(_pending_card) and _pending_card.get_parent() == box:
		# The card goes under the line that names it.
		box.move_child(_pending_card, -1)
	_pending_card = null


## Where command lines and cards go: under the latest answer, else a new entry.
func _command_box() -> VBoxContainer:
	if _answer_box == null or not is_instance_valid(_answer_box):
		_answer_box = _new_entry()
	return _answer_box


# --- cards (show_info, show_repair_step, show_doc_reference) ------------------------------------

func _on_info_requested(component_id: StringName) -> void:
	# On lanes 2 to 4 the part carries its lane in its name.
	var number: int = maxi(1, ComponentRegistry.instance_lane(component_id))
	var id: String = String(ComponentRegistry.base_id(component_id))
	var index: AssistantDataIndex = _data_index()
	var entry: Dictionary = index.component(id) if index != null else {}
	if entry.is_empty():
		_decline("no registry entry for '%s'" % id)
		return
	var snapshot: Dictionary = _snapshot(number)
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
	_show_card("info", "%s (%s)%s" % [index.display_name(id), id, ", lane %d" % number if number > 1 else ""], lines)
	if _pending_card != null:
		_pending_card.set_meta(&"part", component_id)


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
			if id == "remove_rear_elevator_guard":
				lines.append(MechanicUiText.GAME_STOP_NOTE)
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
	var style: InkBox = UiTheme.panel_box()
	style.bg_color = Color(UiTheme.PANEL_BORDER.r, UiTheme.PANEL_BORDER.g, UiTheme.PANEL_BORDER.b, 0.25)
	frame.add_theme_stylebox_override(&"panel", style)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 2)
	frame.add_child(column)
	_add_line(column, title, UiTheme.TEXT_COLOR, AnswerLog.TEXT_SIZE).add_theme_font_override(&"font", UiTheme.bold_font())
	for line: String in lines:
		_add_line(column, line, UiTheme.TEXT_COLOR if line.begins_with("Source: ") else UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	box.add_child(frame)
	_pending_card = frame
	_card = frame
	var all: PackedStringArray = PackedStringArray([title])
	all.append_array(lines)
	entries.append({"kind": "card", "card": card, "text": "\n".join(all)})
	if not expanded:
		unread = true
		_apply_expanded()


## Tells the runner the request was not shown (the command is reported skipped).
func _decline(reason: String) -> void:
	var runner: AssistantCommandRunner = _runner_node()
	if runner != null:
		runner.decline(reason)


func _data_index() -> AssistantDataIndex:
	var data: CoreData = Config.core_data()
	return AssistantDataIndex.for_data(data) if data != null else null


## The AssistanceFilter snapshot at the current level ({} without a lane): what the cards may show.
## Without a number it is the lane of the last question.
func _snapshot(number: int = 0) -> Dictionary:
	var lane: LaneController = LaneController.find(get_tree()) if is_inside_tree() else null
	if lane == null:
		return {}
	var client: AssistantClient = client_node()
	if number <= 0:
		number = client.lane_number if client != null else 1
	return lane.context_snapshot(client.scene_of_question() if client != null else {}, number)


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


# --- lanes, parts and proposed questions --------------------------------------------------------

func _workstation() -> Workstation:
	var ui: UiRoot = _ui_root()
	return ui.panel("workstation") as Workstation if ui != null else null


## The lane a question is about: the one chosen, or the one the mechanic stands at.
func lane_number() -> int:
	var station: Workstation = _workstation()
	return station.number() if station != null else 1


func _on_lane_chosen(which: int) -> void:
	_workstation().choose_lane(which)
	_refresh_surroundings()


## The part "this" means, without its lane, or "".
func part_in_question() -> String:
	var client: AssistantClient = client_node()
	var target: Variant = client.scene_of_question().get("camera_target") if client != null else null
	return str(target) if target is String else ""


func _toggle_picker() -> void:
	var wanted: bool = not picker.visible
	_show_conversation()
	if wanted:
		scroll.hide()
		picker.open()
		_refresh_link()


func _on_part_picked(component_id: StringName) -> void:
	_picked = component_id
	if client_node() != null:
		client_node().scene_info_override["camera_target"] = String(component_id)
	_show_conversation()
	_refresh_surroundings()


func _pick_none() -> void:
	if not _picked.is_empty() and client_node() != null:
		client_node().scene_info_override.erase("camera_target")
	_picked = &""
	_refresh_surroundings()


## The newest pointing counts: a part clicked in the hall replaces the one chosen from the list.
func _on_pointed_at(component_id: StringName) -> void:
	if not component_id.is_empty() and not _picked.is_empty():
		_pick_none()


func _refresh_surroundings() -> void:
	lanes.station = _workstation()
	var part: String = part_in_question()
	part_button.text = ComponentRegistry.display_name(StringName(part)) if not part.is_empty() else "No part chosen"
	part_clear.visible = not _picked.is_empty()
	line_edit.placeholder_text = PLACEHOLDER if not looks_around.call() else "%s gives you the field and the cursor" % tab_text()
	_tools["Earlier"].visible = not _reopenable().is_empty()
	if _clear_until > 0 and Time.get_ticks_msec() > _clear_until:
		_clear_until = 0
		_tools["Clear"].text = "Clear"
	_refresh_link()
	_propose()
	_mark_actions()


## Who answers now. The words change only with the link, so the name of who gave a basic answer stays.
func _refresh_link() -> void:
	var link: TelemetryClient = TelemetryClient.find(get_tree())
	var full: bool = stream != null and stream.is_ready()
	var words: String = ""
	var tip: String = ""
	var status: StringName = UiTheme.OFFLINE
	if full:
		status = UiTheme.OPERATIONAL
		var service: Dictionary = stream.chat.service
		tip = "The language model that writes the answers. Each statement is checked against its source before it is shown."
		match str(service.get("provider", "")):
			"":
				words = "Connected"
			"records":
				status = UiTheme.WARNING
				words = "Connected, without a language model"
				tip = "Pages and records are shown as they stand, without sentences around them."
			"local":
				words = "Connected  ·  %s on this computer" % stream.chat.model_name()
			_:
				words = "Connected  ·  %s" % stream.chat.model_name()
	elif link != null and int(link.report()["state"]) != TelemetryClient.OFF:
		words = "The backend is away. The game answers from its own data."
	_intro.visible = _nothing_shown()
	if _intro.visible:
		_intro.show_for(full)
	_quick.visible = not full and scroll.visible
	proposals.visible = full and scroll.visible and proposals.get_child_count() > 0
	if status != _mark_status:
		_mark_status = status
		_mark.queue_redraw()
	if words.is_empty() or words == _link_words:
		return
	_link_words = words
	provider_label.text = words
	provider_label.tooltip_text = tip
	offline_badge.visible = not full
	failure_label.hide()


## What the assistant proposed after its answer, then what the machine and the chosen part suggest.
func _propose() -> void:
	if stream == null or not stream.is_ready():
		return
	var questions: PackedStringArray = stream.follow_ups.slice(0, 2)
	# A question the assistant proposes is long and takes a line of its own.
	var room: int = MAX_PROPOSALS - (1 if not questions.is_empty() else 0)
	for question: String in _fitting_questions():
		if questions.size() < room and not questions.has(question):
			questions.append(question)
	var shown: PackedStringArray = PackedStringArray()
	for button: Node in proposals.get_children():
		shown.append((button as Button).text)
	if questions == shown:
		return
	for button: Node in proposals.get_children():
		proposals.remove_child(button)
		button.queue_free()
	for question: String in questions:
		var button: Button = _small_button(question, "", ask.bind(question))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		proposals.add_child(button)
	_fit_proposals()


## A question that is longer than the panel is wide stands on two lines, so it can be read before it is asked.
func _fit_proposals() -> void:
	var room: float = body_width - body.get_theme_stylebox(&"panel").get_minimum_size().x
	for button: Button in proposals.get_children():
		var words: float = button.get_theme_font(&"font").get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, button.get_theme_font_size(&"font_size")).x
		var long: bool = words + button.get_theme_stylebox(&"normal").get_minimum_size().x > room
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if long else TextServer.AUTOWRAP_OFF
		button.custom_minimum_size.x = room if long else 0.0


## An expert does not see what stands there from another level.
func _nothing_shown() -> bool:
	return not conversation.get_children().any(func(entry: Node) -> bool: return (entry as Control).visible)


func _fitting_questions() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var controller: LaneController = LaneController.find(get_tree())
	if controller == null:
		return result
	var stopped: bool = not controller.displayed_code(lane_number()).is_empty()
	var part: String = part_in_question()
	if not part.is_empty():
		if controller.sensor_readings(lane_number()).has(part):
			result.append("Is this sensor working?")
		else:
			result.append("Why isn't it moving?" if stopped else "What does this component do?")
		result.append("Show me the relevant manual section.")
	if stopped:
		result.append_array(["What caused this error?", "Has this happened before?", "What should I check first?"])
	if result.is_empty() and _nothing_shown():
		# One for the manuals, one for the records, one for the live readings.
		result.append_array(["How does a normal machine cycle run?", "How do the four lanes compare today?", "What are the four machines doing now?"])
	return result


# --- pages and actions --------------------------------------------------------------------------

func open_page(document_id: String, label: String, sections: PackedStringArray = PackedStringArray(), about: String = "") -> void:
	_show_conversation()
	var problem: String = page.open(document_id, label, sections, about)
	if problem.is_empty():
		scroll.hide()
		_refresh_link()
	else:
		_add_line(_command_box(), "Not opened: %s." % problem, UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)


## An action names only the page, so the last entry that speaks of it tells what is meant there.
func _open_spoken_of(document_id: String, label: String) -> void:
	for i: int in range(conversation.get_child_count() - 1, -1, -1):
		var entry: AnswerLog = conversation.get_child(i) as AnswerLog
		if entry != null and entry.ask_for(document_id, label):
			return
	open_page(document_id, label)


## Puts the page of a manual and the list of parts away.
func _show_conversation() -> void:
	if picker.field.has_focus():
		picker.field.release_focus()
	picker.hide()
	if not scroll.visible:
		scroll.show()
		_refresh_link()
	if page.visible:
		page.hide()
		if actions != null:
			actions.closed("open_manual_reference")


func _on_action_asked(action: Dictionary, entry: AnswerLog) -> void:
	_answer_box = entry
	_card = null
	stream.run_action(entry, action)
	if _card != null and is_instance_valid(_card):
		_follow = Follow.FREE
		_look_at = _card
		_look_wait = 2


func _mark_actions() -> void:
	if actions == null:
		return
	on_screen.show_these(actions.shown_now())
	for entry: Node in conversation.get_children():
		if entry is AnswerLog:
			(entry as AnswerLog).mark_shown(func(action: Dictionary) -> bool: return actions.is_shown(action, (entry as AnswerLog).lane))


func _remove_card(component_id: StringName) -> void:
	for card: Node in conversation.find_children("Card*", "PanelContainer", true, false):
		if card.get_meta(&"part", &"") == component_id:
			var box: Node = card.get_parent()
			box.remove_child(card)
			card.queue_free()
			if box.get_child_count() == 0:
				# It held nothing but the card.
				box.queue_free()
				if box == _answer_box:
					_answer_box = null


# --- conversations, letters and settings --------------------------------------------------------

func _begin_talk() -> void:
	conversation = VBoxContainer.new()
	conversation.name = "Conversation"
	conversation.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pile.add_child(conversation)
	_talk = Talk.new()
	_talk.box = conversation
	_answer_box = null
	_newest = null
	_follow = Follow.QUESTION


func _name_talk(question: String) -> void:
	if _talk.title.is_empty():
		_talk.title = "%s  %s" % [Time.get_time_string_from_system().left(5), question.left(60)]


## Puts the present conversation under Earlier. What it has shown in the hall is taken back.
func _put_away() -> void:
	_talk.level = Config.assistance_level
	_talk.reveal = Config.reveal_root_cause
	_talk.session = _session()
	_talk.box.hide()
	if actions != null:
		actions.take_back_all()
	if stream != null and stream.chat != null:
		_talk.chat_id = stream.chat.chat_id
		stream.chat.begin_new()
		stream.follow_ups.clear()
	if _talk.title.is_empty():
		_talk.box.queue_free()
		return
	_earlier.push_front(_talk)
	while _earlier.size() > MAX_EARLIER:
		(_earlier.pop_back() as Talk).box.queue_free()


func _session() -> String:
	var recorder: TelemetryRecorder = TelemetryRecorder.find(get_tree())
	return str(recorder.session.get("id", "")) if recorder != null else ""


## Begins a new conversation. The assistant remembers nothing of the old one.
func new_talk() -> void:
	if is_busy() or _talk.title.is_empty():
		return
	_put_away()
	_begin_talk()
	_show_conversation()
	_refresh_surroundings()


## What was said on another level stays out of sight: it may tell what this level hides.
func _reopenable() -> Array[Talk]:
	return _earlier.filter(func(talk: Talk) -> bool: return talk.level == Config.assistance_level and talk.reveal == Config.reveal_root_cause)


func _open_earlier() -> void:
	earlier_menu.clear()
	for talk: Talk in _reopenable():
		earlier_menu.add_item(talk.title, _earlier.find(talk))
	earlier_menu.position = Vector2i(_tools["Earlier"].get_screen_transform() * Vector2(0.0, _tools["Earlier"].size.y))
	earlier_menu.popup()


func _reopen(index: int) -> void:
	if is_busy() or index < 0 or index >= _earlier.size() or not _reopenable().has(_earlier[index]):
		return
	var talk: Talk = _earlier[index]
	_earlier.remove_at(index)
	_put_away()
	_talk = talk
	conversation = talk.box
	conversation.show()
	_set_scale(text_scale)
	_answer_box = null
	_newest = null
	# Only within one session does the assistant go on where it left off: the machines have changed.
	if stream != null and stream.chat != null and talk.session == _session():
		stream.chat.chat_id = talk.chat_id
	_show_conversation()
	_to_latest()
	_refresh_surroundings()


## The first press asks, the second within four seconds deletes.
func _on_clear() -> void:
	if is_busy():
		return
	if _clear_until == 0:
		_clear_until = Time.get_ticks_msec() + 4000
		_tools["Clear"].text = "Sure?"
		return
	_clear_until = 0
	_tools["Clear"].text = "Clear"
	clear_talk()


## Deletes the conversation, here and in the database.
func clear_talk() -> void:
	_talk.box.queue_free()
	if actions != null:
		actions.take_back_all()
	if stream != null and stream.chat != null:
		stream.chat.forget(_talk.chat_ids)
		stream.follow_ups.clear()
	entries.clear()
	_begin_talk()
	_show_conversation()
	_refresh_surroundings()


func _on_forgotten(done: bool) -> void:
	if not done:
		_add_line(_new_entry(), "The copy in the database could not be deleted. The backend or the database did not answer.", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)


func _trim() -> void:
	while conversation.get_child_count() > MAX_ENTRIES:
		var oldest: Node = conversation.get_child(0)
		conversation.remove_child(oldest)
		oldest.queue_free()


func _step_scale(by: int) -> void:
	_set_scale(TEXT_SCALES[clampi(TEXT_SCALES.find(text_scale) + by, 0, TEXT_SCALES.size() - 1)])
	_save_settings()


func _set_scale(to: float) -> void:
	text_scale = to
	_tools["Smaller"].disabled = to == TEXT_SCALES[0]
	_tools["Larger"].disabled = to == TEXT_SCALES[-1]
	line_edit.add_theme_font_size_override(&"font_size", roundi(AnswerLog.TEXT_SIZE * to))
	page.set_text_scale(to)
	for entry: Node in conversation.get_children():
		if entry is AnswerLog:
			(entry as AnswerLog).set_text_scale(to)
	for label: Node in conversation.find_children("*", "Label", true, false):
		if label.has_meta(&"points"):
			(label as Label).add_theme_font_size_override(&"font_size", roundi(int(label.get_meta(&"points")) * to))


## A player's settings must not change what a test of the panel measures.
func _keeps_settings() -> bool:
	return DisplayServer.get_name() != "headless" or settings_path != SETTINGS


func _load_settings() -> void:
	var file: ConfigFile = ConfigFile.new()
	if not _keeps_settings() or file.load(settings_path) != OK:
		return
	_wanted_width = clampf(float(file.get_value("panel", "width", BODY_WIDTH)), MIN_WIDTH, MAX_WIDTH)
	var saved: float = float(file.get_value("panel", "letters", 1.0))
	if TEXT_SCALES.has(saved):
		text_scale = saved


func _save_settings() -> void:
	if not _keeps_settings():
		return
	var file: ConfigFile = ConfigFile.new()
	file.set_value("panel", "width", _wanted_width)
	file.set_value("panel", "letters", text_scale)
	file.save(settings_path)


func _new_entry() -> VBoxContainer:
	var box: VBoxContainer = VBoxContainer.new()
	box.set_meta(&"expert", Config.assistance_level == AssistanceFilter.LEVEL_EXPERT)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 2)
	conversation.add_child(box)
	return box


func _add_line(box: VBoxContainer, text: String, color: Color, font_size: int) -> Label:
	var label: Label = _sized_label(text, color, font_size)
	box.add_child(label)
	return label


## A label that follows the size of the letters.
func _sized_label(text: String, color: Color, font_size: int) -> Label:
	var label: Label = _wrapped_label(text, color, roundi(font_size * text_scale))
	label.add_theme_constant_override(&"line_spacing", 0)
	label.set_meta(&"points", font_size)
	return label


func _to_latest() -> void:
	_follow = Follow.END


## Moves the view with the conversation (see Follow). Runs once per frame, after the last layout.
func _follow_growth() -> void:
	if not scroll.visible:
		_latest.hide()
		return
	var bar: VScrollBar = scroll.get_v_scroll_bar()
	var end: int = ceili(maxf(0.0, bar.max_value - bar.page))
	if scroll.scroll_vertical != mini(_placed, end):
		# The player has scrolled. (A conversation that gets shorter moves the view by itself.)
		_follow = Follow.END if scroll.scroll_vertical >= end - 12 else Follow.FREE
	if _look_at != null:
		_look_wait -= 1
		if _look_wait <= 0:
			if is_instance_valid(_look_at):
				scroll.ensure_control_visible(_look_at)
			_look_at = null
	elif _follow == Follow.END:
		scroll.scroll_vertical = end
	elif _follow == Follow.QUESTION:
		scroll.scroll_vertical = mini(end, int(conversation.position.y + _newest.position.y)) if is_instance_valid(_newest) else end
	_placed = scroll.scroll_vertical
	_latest.visible = _placed < end - 12
