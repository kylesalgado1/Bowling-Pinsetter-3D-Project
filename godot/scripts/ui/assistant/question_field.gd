class_name QuestionField
extends TextEdit
## The field for a question. Enter sends it, Shift and Enter begin a new line, and the field grows with
## the question. Only a click or the assistant's key gives it the keyboard: Tab and the arrows are
## bowling keys and must never move the focus into it.

signal text_submitted(text: String)

const MAX_LINES: int = 5

var max_length: int = 2000
var caret_column: int:
	get:
		return get_caret_column()
	set(value):
		set_caret_column(value)


func _init() -> void:
	focus_mode = FOCUS_CLICK
	wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	caret_blink = true
	drag_and_drop_selection_enabled = false
	size_flags_horizontal = SIZE_EXPAND_FILL
	text_changed.connect(_on_text_changed)
	text_set.connect(_fit)
	resized.connect(_fit)


func _ready() -> void:
	_fit()


## A text field edits as long as it has the keyboard.
func is_editing() -> bool:
	return has_focus() and editable


func _gui_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_text_submit"):
		if (event as InputEventKey) != null and (event as InputEventKey).shift_pressed:
			insert_text_at_caret("\n")
		else:
			text_submitted.emit(text)
		accept_event()
	elif event.is_action(&"ui_text_indent") or event.is_action(&"ui_text_dedent"):
		accept_event()


func _on_text_changed() -> void:
	if text.length() > max_length:
		var column: int = get_caret_column()
		var line: int = get_caret_line()
		text = text.left(max_length)
		set_caret_line(line)
		set_caret_column(column)
	_fit()


func _fit() -> void:
	var lines: int = 0
	for line: int in get_line_count():
		lines += 1 + get_line_wrap_count(line)
	var frame: StyleBox = get_theme_stylebox(&"normal")
	custom_minimum_size.y = ceilf(clampi(lines, 1, MAX_LINES) * get_line_height() + frame.get_minimum_size().y + 2.0)
