class_name ManualPage
extends VBoxContainer
## One printed page of a Brunswick manual, as the library has read it, with the pages before and after.
##
## The page is asked from the backend (GET /api/v1/documents/<id>/pages/<page>). Only documents the
## repository's data knows are opened, and only page labels with the shape of a page number are asked
## for. A page from which nothing is stored is said to be missing and never made up.
##
## A page can hold several entries, such as six error codes. It opens at the cited one, which is marked.
## The game's own data cites pages in other words than the library's headings. Then the page opens,
## without a mark, at the entry that has most of the sentence's rarer words.

signal closed

const LABEL: String = "^[0-9A-Za-z-]{1,12}$"
## What the service adds to its 404 when nobody has put this manual into the library.
const NOT_LOADED: String = "x-missing: manual"

var document_id: String = ""
var page: String = ""
## The cited places on the page, and the sentence or question that led here.
var sections: PackedStringArray = PackedStringArray()
var about: String = ""
## Which entry the page stands at (-1: its top), and whether that is the cited one.
var at_entry: int = -1
var is_cited: bool = false
## What the last request came to: "" while it runs, "shown" or the reason.
var outcome: String = ""
var text_scale: float = 1.0
var _http: HTTPRequest = HTTPRequest.new()
var _title: Label = UiTheme.label("", UiTheme.TEXT_COLOR)
var _edition: Label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 12)
var _back: Button = Button.new()
var _forward: Button = Button.new()
var _scroll: ScrollContainer = ScrollContainer.new()
var _text: VBoxContainer = VBoxContainer.new()
var _before: String = ""
var _after: String = ""
var _first_row: Control = null
var _settle: int = 0


func _init() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	visible = false


func _ready() -> void:
	set_process(false)
	_http.name = "PageRequest"
	_http.timeout = 8.0
	_http.process_mode = Node.PROCESS_MODE_ALWAYS
	_http.request_completed.connect(_on_page)
	add_child(_http)
	var head: HBoxContainer = HBoxContainer.new()
	add_child(head)
	_title.add_theme_font_override(&"font", UiTheme.bold_font())
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_title)
	for pair: Array in [[_back, "Earlier page"], [_forward, "Next page"]]:
		var button: Button = pair[0]
		button.text = "<" if button == _back else ">"
		button.tooltip_text = pair[1]
		button.focus_mode = FOCUS_NONE
		head.add_child(button)
	_back.pressed.connect(func() -> void: open(document_id, _before))
	_forward.pressed.connect(func() -> void: open(document_id, _after))
	var close: Button = Button.new()
	close.text = "Back"
	close.tooltip_text = "Back to the answer"
	close.focus_mode = FOCUS_NONE
	close.pressed.connect(func() -> void: closed.emit())
	head.add_child(close)
	_edition.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_edition.mouse_filter = MOUSE_FILTER_PASS
	add_child(_edition)
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_text.size_flags_horizontal = SIZE_EXPAND_FILL
	_text.add_theme_constant_override(&"separation", 10)
	_scroll.add_child(_text)


## Why a page cannot be asked for, "" when it can.
static func refusal(document: String, label: String) -> String:
	if not AssistantDataIndex.for_data(Config.core_data()).is_known_doc(document):
		return "there is no manual %s" % document
	if RegEx.create_from_string(LABEL).search(label) == null:
		return "%s is not a page number" % label
	return ""


func open(document: String, label: String, cited: PackedStringArray = PackedStringArray(), words: String = "") -> String:
	var problem: String = refusal(document, label)
	if not problem.is_empty():
		return problem
	document_id = document
	page = label
	sections = cited
	about = words
	at_entry = -1
	is_cited = false
	outcome = ""
	show()
	_title.text = _heading(str(AssistantDataIndex.for_data(Config.core_data()).doc_titles.get(document, document)))
	_edition.text = "Looking it up"
	_turnable("", "")
	_empty()
	_http.cancel_request()
	var chat: ChatClient = ChatClient.find(get_tree())
	var url: String = (chat.base_url() if chat != null else Config.backend_url) + ChatClient.PAGE % [document.uri_encode(), label.uri_encode()]
	if _http.request(url, ChatClient.headers()) != OK:
		_missing("the library cannot be reached")
	return ""


func set_text_scale(to: float) -> void:
	text_scale = to
	for label: Node in _text.find_children("*", "RichTextLabel", true, false):
		_size_text(label as RichTextLabel)


func _on_page(result: int, code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	var json: JSON = JSON.new()
	if result != HTTPRequest.RESULT_SUCCESS:
		_missing("the library cannot be reached")
	elif code == 404 and Array(headers).any(func(line: String) -> bool: return line.to_lower().begins_with(NOT_LOADED)):
		_missing("this manual is not loaded, so its pages cannot be shown")
	elif code == 404:
		_missing("nothing could be read from this page. It may hold only a drawing")
	elif code != 200 or json.parse(body.get_string_from_utf8()) != OK or not json.data is Dictionary:
		_missing("the library answered HTTP %d" % code)
	else:
		_show(json.data)


func _show(found: Dictionary) -> void:
	outcome = "shown"
	_title.text = _heading(str(found.get("title", document_id)))
	_edition.text = "%s  ·  page %d of the PDF  ·  words only, without drawings" % [str(found.get("revision", "")), int(found.get("pdf_page", 0))]
	_edition.tooltip_text = str(found.get("title", ""))
	_turnable(_label(found.get("before")), _label(found.get("after")))
	var heading: String = ""
	var passages: Array = found.get("passages", [])
	_find_entry(passages)
	_first_row = null
	for i: int in passages.size():
		var passage: Dictionary = passages[i]
		var over: String = str(passage.get("heading", ""))
		if over.is_empty():
			over = str(passage.get("section", ""))
		var above: int = _text.get_child_count()
		if over != heading:
			heading = over
			_add("[b]%s[/b]" % Markdown.escape(over), false)
		_add(Markdown.escape(str(passage.get("body", ""))), is_cited and sections.has(path_of(passage)))
		if i == at_entry:
			_first_row = _text.get_child(above) as Control
	_scroll.scroll_vertical = 0
	_settle = 3
	set_process(true)


## A passage as a citation names it: its section and its headings in one line.
static func path_of(passage: Dictionary) -> String:
	var steps: PackedStringArray = PackedStringArray()
	for key: String in ["section", "heading"]:
		if not str(passage.get(key, "")).is_empty():
			steps.append(str(passage[key]))
	return " › ".join(steps)


func _find_entry(passages: Array) -> void:
	for i: int in passages.size():
		var path: String = path_of(passages[i])
		if not path.is_empty() and sections.has(path):
			at_entry = i
			is_cited = true
			return
	at_entry = closest(passages, about)


## The passage with most of the words of a sentence. A word counts for less the more passages have it,
## so "machine" decides nothing and "EJ" does. -1 when no word stands out.
static func closest(passages: Array, sentence: String) -> int:
	var word: RegEx = RegEx.create_from_string("[0-9A-Za-z]{2,}")
	var texts: Array[Dictionary] = []
	for passage: Dictionary in passages:
		var words: Dictionary[String, bool] = {}
		for found: RegExMatch in word.search_all(path_of(passage) + " " + str(passage.get("body", ""))):
			words[found.get_string().to_lower()] = true
		texts.append(words)
	var scores: PackedFloat32Array = PackedFloat32Array()
	scores.resize(texts.size())
	var counted: Dictionary[String, bool] = {}
	for found: RegExMatch in word.search_all(sentence):
		var wanted: String = found.get_string().to_lower()
		var holders: int = texts.filter(func(words: Dictionary) -> bool: return words.has(wanted)).size()
		if counted.has(wanted) or holders == 0 or holders == texts.size():
			continue
		counted[wanted] = true
		for i: int in texts.size():
			if texts[i].has(wanted):
				scores[i] += 1.0 / holders
	var best: int = -1
	for i: int in scores.size():
		if scores[i] >= 1.0 and (best < 0 or scores[i] > scores[best]):
			best = i
	return best


## The entry comes to the top once the page is laid out.
func _process(_delta: float) -> void:
	_settle -= 1
	if _settle > 0:
		return
	set_process(false)
	if _first_row != null and is_instance_valid(_first_row):
		_scroll.scroll_vertical = int(_first_row.position.y)


## The page comes first, because a narrow panel cuts the end off.
func _heading(title: String) -> String:
	return "p. %s   %s" % [page, AnswerLog.short_title(title)]


static func _label(value: Variant) -> String:
	return str(value) if value is String else ""


func _missing(why: String) -> void:
	outcome = why
	_edition.text = ""
	_empty()
	_add(Markdown.escape(why.left(1).to_upper() + why.substr(1) + "."), false)


func _turnable(before: String, after: String) -> void:
	_before = before
	_after = after
	_back.disabled = before.is_empty()
	_forward.disabled = after.is_empty()


func _empty() -> void:
	for child: Node in _text.get_children():
		_text.remove_child(child)
		child.queue_free()


## A cited passage has a bone rule at its left.
func _add(bbcode: String, cited: bool) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	var rule: ColorRect = ColorRect.new()
	rule.color = UiTheme.ACCENT if cited else Color.TRANSPARENT
	rule.custom_minimum_size.x = 2.0
	rule.mouse_filter = MOUSE_FILTER_IGNORE
	row.add_child(rule)
	var label: RichTextLabel = RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.focus_mode = FOCUS_NONE
	label.mouse_filter = MOUSE_FILTER_PASS
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.text = bbcode
	_size_text(label)
	row.add_child(label)
	_text.add_child(row)


func _size_text(label: RichTextLabel) -> void:
	var points: int = roundi(15 * text_scale)
	label.add_theme_font_size_override(&"normal_font_size", points)
	label.add_theme_font_size_override(&"bold_font_size", points)
