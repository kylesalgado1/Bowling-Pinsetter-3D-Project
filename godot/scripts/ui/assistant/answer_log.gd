class_name AnswerLog
extends VBoxContainer
## One question and its answer, kept like an entry in a mechanic's service log.
##
## The question stands on a label strip. Below it every statement has a stamp in the margin that says
## what it rests on: a page of a manual, a record or a live reading of the simulation, the assistant's
## own conclusion, or that nothing was found. A stamp with a page number opens that page.
## The entry grows while the answer arrives. It never runs an action itself; it only passes on what the
## player clicks.

## `sections` are the places this entry names on the page, `about` is the sentence that names them.
signal page_asked(document_id: String, page: String, sections: PackedStringArray, about: String)
signal action_asked(action: Dictionary)
signal retry_asked(question: String)

const STAMP_WIDTH: float = 68.0
const TEXT_SIZE: int = 15
const LETTERS_PER_S: float = 420.0
## Every step draws the statement again, so there are fewer steps than frames.
const LETTER_STEP_S: float = 1.0 / 30.0
## Pages named under a statement. The others stand in the list of sources.
const MAX_LINKS: int = 5
## Kind of statement: [stamp, what it means].
const STAMPS: Dictionary[String, Array] = {
	"documented": ["MANUAL", "Stands in a Brunswick manual"],
	"simulated": ["RECORD", "Measured, recorded or shown in this simulation"],
	"inferred": ["INFERRED", "The assistant's own conclusion, not a documented fact"],
	"unavailable": ["NOT FOUND", "Neither the manuals nor the records tell this"],
	"question": ["ASKS", "The assistant asks back"],
}
## A simulated statement is stamped with the source it names first.
const SOURCES: Dictionary[String, Array] = {
	"history": ["RECORD", "From the recorded history of the simulation"], "live": ["LIVE", "Read from the running machines"],
	"context": ["MACHINE", "What the machine in front of you shows"], "simulator": ["SIMULATOR", "From the simulator's own data, not from a manual"],
	"limits": ["LIMITS", "What this assistant can and cannot do"],
}
const SOURCE_WORDS: Dictionary[String, String] = {"document": "Manual", "history": "Record", "live": "Live", "context": "Machine", "simulator": "Simulator", "limits": "Assistant"}

var question: String = ""
## {id: item} of the evidence event.
var evidence: Dictionary[String, Dictionary] = {}
var statements: Array[Dictionary] = []
var actions: Array[Dictionary] = []
var notices: PackedStringArray = PackedStringArray()
## "" while the answer grows, then "done" or why it broke off.
var outcome: String = ""
var text_scale: float = 1.0
## Where this entry was asked: "15:31  LANE 1".
var place: String = ""
var lane: int = 1

var _rows: VBoxContainer = null
var _action_row: HFlowContainer = null
var _action_buttons: Array[Button] = []
## The actions behind each button. Marks on several parts of a kind share one.
var _behind: Array[Array] = []
var _is_shown: Callable = Callable()
var _foot: HBoxContainer = null
var _source_list: VBoxContainer = null
var _texts: Array[RichTextLabel] = []
var _statement_rows: Array[HBoxContainer] = []
var _growing: Array[RichTextLabel] = []
var _since_letters: float = 0.0


static func begin(asked: String, where: String, scale_now: float) -> AnswerLog:
	var entry: AnswerLog = AnswerLog.new()
	entry.question = asked
	entry.place = where
	entry.text_scale = scale_now
	return entry


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 4)


func _ready() -> void:
	set_process(false)
	add_child(tear())
	add_child(strip(_text("[b]%s[/b]" % Markdown.escape(question), UiTheme.INK_COLOR), place))
	_rows = VBoxContainer.new()
	_rows.name = "Statements"
	_rows.add_theme_constant_override(&"separation", 5)
	add_child(_rows)
	_action_row = HFlowContainer.new()
	_action_row.name = "Actions"
	_action_row.hide()
	add_child(_action_row)
	_foot = HBoxContainer.new()
	_foot.name = "Foot"
	_foot.hide()
	add_child(_foot)
	_source_list = VBoxContainer.new()
	_source_list.name = "Sources"
	_source_list.add_theme_constant_override(&"separation", 1)
	_source_list.hide()
	add_child(_source_list)


## The perforation above an entry.
static func tear() -> Control:
	var line: Control = Control.new()
	line.custom_minimum_size.y = 9.0
	line.mouse_filter = MOUSE_FILTER_IGNORE
	line.draw.connect(func() -> void: Ink.dashes(line, Vector2(0.0, 4.0), Vector2(line.size.x, 4.0), UiTheme.HAIRLINE, 1.0, 4.0))
	return line


## The label strip with the question and where it was asked.
static func strip(asked: Control, where: String) -> PanelContainer:
	var plate: PanelContainer = PanelContainer.new()
	plate.name = "Question"
	plate.add_theme_stylebox_override(&"panel", UiTheme.action_style(UiTheme.ACCENT, UiTheme.ACCENT))
	plate.mouse_filter = MOUSE_FILTER_IGNORE
	var words: HBoxContainer = HBoxContainer.new()
	plate.add_child(words)
	words.add_child(asked)
	var at: Label = UiTheme.label(where, Color(UiTheme.INK_COLOR, 0.72), 12)
	at.size_flags_vertical = SIZE_SHRINK_BEGIN
	words.add_child(at)
	return plate


## One event of the answer. follow_up belongs to the panel.
func tell(event: StringName, data: Dictionary) -> void:
	match event:
		&"notice":
			note(str(data.get("text", "")))
		&"evidence":
			for item: Variant in data.get("items", []):
				if item is Dictionary:
					evidence[str((item as Dictionary).get("id", ""))] = item
		&"statement":
			_add_statement(data)
		&"action":
			_add_action(data)
		&"done":
			_finish(data)


## A line that is no part of the answer: the history is away, the answer broke off, …
func note(text: String) -> void:
	if text.is_empty() or notices.has(text):
		return
	notices.append(text)
	var row: HBoxContainer = _row()
	var mark: Control = Control.new()
	mark.custom_minimum_size = Vector2(STAMP_WIDTH, 16.0)
	mark.mouse_filter = MOUSE_FILTER_IGNORE
	mark.draw.connect(func() -> void: UiTheme.draw_status(mark, Vector2(STAMP_WIDTH * 0.5, 10.0), 6.0, UiTheme.WARNING))
	row.add_child(mark)
	row.add_child(_text(Markdown.escape(text), UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))


## The answer broke off. What has been told so far stays, and the question can be asked again.
func break_off(why: String) -> void:
	outcome = why
	note("Stopped." if why == "stopped" else "The answer broke off: %s." % why)
	_foot.show()
	_foot.add_child(_small_button("Ask again", func() -> void: retry_asked.emit(question)))
	if not statements.is_empty():
		_foot.add_child(_small_button("Copy", copy))


func set_text_scale(to: float) -> void:
	text_scale = to
	for text: RichTextLabel in _texts:
		_size_text(text)


## The whole entry as plain text, each statement with its sources.
func as_text() -> String:
	var lines: PackedStringArray = PackedStringArray([question, ""])
	for statement: Dictionary in statements:
		var sources: PackedStringArray = PackedStringArray()
		for citation: Variant in statement.get("citations", []):
			sources.append(place_text(citation))
		if sources.is_empty():
			sources.append(str(_stamp_of(statement)[0]).to_lower())
		lines.append("%s [%s]" % [Markdown.plain(str(statement.get("text", ""))), "; ".join(sources)])
	for text: String in notices:
		lines.append("(%s)" % text)
	return "\n".join(lines)


func copy() -> void:
	DisplayServer.clipboard_set(as_text())


## "Operation Manual, p. 52"
static func place_text(citation: Variant) -> String:
	var at: Dictionary = citation if citation is Dictionary else {}
	return "%s, p. %s" % [short_title(str(at.get("title", at.get("document_id", "")))), str(at.get("page", "?"))]


## The name of a manual without the machine's name around it.
static func short_title(title: String) -> String:
	for short: String in ["Parts Catalog", "Operations & Service Manual", "Operation Manual", "Troubleshooting"]:
		if title.contains(short):
			return short
	return title


## "Troubleshooting 6-5, 6-12  ·  Operation Manual 52  ·  3 more": every page is a link, "more" opens the sources.
static func pages_line(citations: Array) -> String:
	var manuals: Dictionary[String, Array] = {}
	# Two sections of one page are one link.
	var seen: PackedStringArray = PackedStringArray()
	for n: int in citations.size():
		var at: Dictionary = citations[n]
		var title: String = short_title(str(at.get("title", at.get("document_id", ""))))
		var place_: String = "%s %s" % [title, str(at.get("page", "?"))]
		if seen.has(place_):
			continue
		seen.append(place_)
		if seen.size() <= MAX_LINKS:
			manuals.get_or_add(title, []).append("[url=%d]%s[/url]" % [n, Markdown.escape(str(at.get("page", "?")))])
	var parts: PackedStringArray = PackedStringArray()
	for title: String in manuals:
		parts.append("%s %s" % [Markdown.escape(title), ", ".join(manuals[title])])
	if seen.size() > MAX_LINKS:
		parts.append("[url=more]%d more[/url]" % (seen.size() - MAX_LINKS))
	return "  ·  ".join(parts)


# --- the rows -----------------------------------------------------------------------------------

func _row() -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	_rows.add_child(row)
	return row


func _add_statement(data: Dictionary) -> void:
	# A sentence that was put right comes later and goes where it belongs in the answer.
	var at: int = clampi(int(data.get("n", statements.size() + 1)) - 1, 0, statements.size())
	statements.insert(at, data)
	var citations: Array = data.get("citations", [])
	var row: HBoxContainer = _row()
	if at < _statement_rows.size():
		_rows.move_child(row, _statement_rows[at].get_index())
	_statement_rows.insert(at, row)
	var stamp: AnswerStamp = AnswerStamp.new()
	var words: Array = _stamp_of(data)
	stamp.word = str(words[0])
	stamp.tooltip_text = str(words[1])
	stamp.kind = str(data.get("kind", ""))
	row.add_child(stamp)
	var text: String = Markdown.to_bbcode(str(data.get("text", "")))
	if not citations.is_empty():
		var first: Dictionary = citations[0]
		stamp.page = str(first.get("page", ""))
		stamp.tooltip_text += ". Click to open %s." % place_text(first)
		stamp.pressed.connect(_ask_for_page.bind(first, data))
	var column: VBoxContainer = VBoxContainer.new()
	column.size_flags_horizontal = SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 1)
	row.add_child(column)
	var label: RichTextLabel = _text(text, UiTheme.DIM_TEXT_COLOR if data.get("kind") == "unavailable" else UiTheme.TEXT_COLOR)
	column.add_child(label)
	if not citations.is_empty():
		var links: RichTextLabel = _text(pages_line(citations), UiTheme.DIM_TEXT_COLOR, 12)
		links.meta_clicked.connect(func(meta: Variant) -> void:
			if str(meta) == "more":
				_toggle_sources()
			else:
				_ask_for_page(citations[clampi(int(str(meta)), 0, citations.size() - 1)], data))
		column.add_child(links)
	# The words run in, so the eye follows the answer as it grows.
	label.visible_characters = 0
	_growing.append(label)
	set_process(true)


func _process(delta: float) -> void:
	if _growing.is_empty():
		set_process(false)
		return
	_since_letters += delta / maxf(0.001, Engine.time_scale)
	if _since_letters < LETTER_STEP_S:
		return
	var label: RichTextLabel = _growing[0]
	var total: int = label.get_total_character_count()
	label.visible_characters += maxi(1, roundi(LETTERS_PER_S * _since_letters * (1 + _growing.size())))
	_since_letters = 0.0
	if label.visible_characters >= total:
		label.visible_characters = -1
		_growing.pop_front()


func _stamp_of(statement: Dictionary) -> Array:
	var kind: String = str(statement.get("kind", ""))
	if kind == "simulated":
		for id: Variant in statement.get("evidence", []):
			var source: String = str((evidence.get(str(id), {}) as Dictionary).get("source", ""))
			if SOURCES.has(source):
				return SOURCES[source]
	return STAMPS.get(kind, STAMPS["simulated"])


## The sections among `places` that are on this page.
static func _sections(places: Array, document_id: String, page: String) -> PackedStringArray:
	var found: PackedStringArray = PackedStringArray()
	for spot: Variant in places:
		if spot is Dictionary and str(spot.get("document_id")) == document_id and str(spot.get("page")) == page:
			found.append(str(spot.get("section", "")))
	return found


## Asks for a page this entry speaks of, false when it does not. An action names only the page, and one
## that the question itself orders comes before the first statement: then the manual that was found counts.
func ask_for(document_id: String, page: String) -> bool:
	for statement: Dictionary in statements:
		if not _sections(statement.get("citations", []), document_id, page).is_empty():
			_ask_for_page({"document_id": document_id, "page": page}, statement)
			return true
	for manuals: bool in [true, false]:
		for item: Dictionary in evidence.values():
			var sections: PackedStringArray = _sections([item.get("place")], document_id, page)
			if (item.get("source") == "document") == manuals and not sections.is_empty():
				page_asked.emit(document_id, page, sections, question)
				return true
	return false


func _ask_for_page(citation: Dictionary, statement: Dictionary) -> void:
	var document_id: String = str(citation.get("document_id", ""))
	var page: String = str(citation.get("page", ""))
	page_asked.emit(document_id, page, _sections(statement.get("citations", []), document_id, page), str(statement.get("text", "")))


func _add_action(action: Dictionary) -> void:
	actions.append(action)
	if not _behind.is_empty() and not _kind_of(action).is_empty() and _kind_of(_behind[-1][0]) == _kind_of(action):
		_behind[-1].append(action)
		var parts: PackedStringArray = PackedStringArray(_behind[-1].map(_part_of))
		_action_buttons[-1].text = "Highlight %s" % PartNames.of_all(parts)
		return
	var button: Button = _small_button(str(action.get("label", action.get("name", ""))), _on_action_pressed.bind(_behind.size()))
	button.toggle_mode = action.get("name") != "clear_highlights"
	button.tooltip_text = "Shows it on the screen. Press again to take it back." if button.toggle_mode else "Takes the marks away"
	_behind.append([action])
	_action_buttons.append(button)
	_action_row.add_child(button)
	_action_row.show()


static func _part_of(action: Dictionary) -> String:
	var arguments: Variant = action.get("arguments")
	return str((arguments as Dictionary).get("component_id", (arguments as Dictionary).get("sensor_id", ""))) if arguments is Dictionary else ""


## What marks on parts of one kind and one lane have in common, "" for any other action.
static func _kind_of(action: Dictionary) -> String:
	var family: String = PartNames.family(StringName(_part_of(action))) if AssistantActions.MARKS.has(str(action.get("name"))) else ""
	return "%s %s" % [family, (action["arguments"] as Dictionary).get("lane_id", 0)] if not family.is_empty() else ""


## A button for several parts shows those that are missing, and takes them back once all are shown.
func _on_action_pressed(index: int) -> void:
	var on: Array = _behind[index].map(func(action: Dictionary) -> bool: return _is_shown.is_valid() and bool(_is_shown.call(action)))
	var all_on: bool = not on.has(false)
	for i: int in on.size():
		if on[i] == all_on:
			action_asked.emit(_behind[index][i])


## Keeps the buttons in step with what is shown. `is_shown` takes an action.
func mark_shown(is_shown: Callable) -> void:
	_is_shown = is_shown
	for i: int in _action_buttons.size():
		_action_buttons[i].set_pressed_no_signal(_action_buttons[i].toggle_mode and _behind[i].all(is_shown))


func _finish(data: Dictionary) -> void:
	outcome = "done"
	var facts: PackedStringArray = PackedStringArray()
	facts.append("%.1f s" % (float(data.get("ms", 0.0)) / 1000.0))
	var left_out: int = int(data.get("refused", 0))
	if left_out > 0:
		facts.append("%d statement%s left out" % [left_out, "" if left_out == 1 else "s"])
	var told: Label = UiTheme.label("  ·  ".join(facts), UiTheme.FAINT_COLOR, 12)
	told.tooltip_text = "A statement that does not hold up against its source is left out, never reworded." if left_out > 0 else ""
	told.mouse_filter = MOUSE_FILTER_PASS
	told.size_flags_horizontal = SIZE_EXPAND_FILL
	_foot.add_child(told)
	if not evidence.is_empty():
		_foot.add_child(_small_button("Sources (%d)" % evidence.size(), _toggle_sources))
	if not statements.is_empty():
		_foot.add_child(_small_button("Copy", copy))
	_foot.show()


## Everything that was looked at, cited or not.
func _toggle_sources() -> void:
	if outcome.is_empty():
		# The list is still growing.
		return
	if _source_list.get_child_count() == 0:
		var cited: Dictionary[String, bool] = {}
		for statement: Dictionary in statements:
			for id: Variant in statement.get("evidence", []):
				cited[str(id)] = true
		for id: String in evidence:
			var item: Dictionary = evidence[id]
			var words: String = "%s   %s%s" % [SOURCE_WORDS.get(str(item.get("source", "")), "Source"), str(item.get("title", "")), "" if cited.has(id) else "   (not used)"]
			if item.get("place") is Dictionary:
				var button: LinkButton = LinkButton.new()
				button.text = words
				button.focus_mode = FOCUS_NONE
				button.add_theme_font_size_override(&"font_size", 12)
				button.add_theme_color_override(&"font_color", UiTheme.DIM_TEXT_COLOR)
				button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				button.clip_contents = true
				button.pressed.connect(_ask_for_page.bind(item["place"], {"citations": [item["place"]], "text": question}))
				_source_list.add_child(button)
			else:
				var line: Label = UiTheme.label(words, UiTheme.FAINT_COLOR, 12)
				line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				line.clip_text = true
				_source_list.add_child(line)
	_source_list.visible = not _source_list.visible


func _small_button(words: String, on_press: Callable) -> Button:
	var button: Button = Button.new()
	button.text = words
	button.focus_mode = FOCUS_NONE
	button.add_theme_font_size_override(&"font_size", UiTheme.SMALL_FONT_SIZE)
	button.pressed.connect(on_press)
	return button


func _text(bbcode: String, color: Color, base_size: int = TEXT_SIZE) -> RichTextLabel:
	var label: RichTextLabel = RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# The lines are laid out once. Letters that appear later move nothing.
	label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	label.focus_mode = FOCUS_NONE
	label.mouse_filter = MOUSE_FILTER_PASS
	label.add_theme_color_override(&"default_color", color)
	label.set_meta(&"base_size", base_size)
	label.text = bbcode
	_size_text(label)
	_texts.append(label)
	return label


func _size_text(label: RichTextLabel) -> void:
	var points: int = roundi(int(label.get_meta(&"base_size")) * text_scale)
	label.add_theme_font_size_override(&"normal_font_size", points)
	label.add_theme_font_size_override(&"bold_font_size", points)
