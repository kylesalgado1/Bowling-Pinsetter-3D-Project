class_name ShownStrip
extends HFlowContainer
## What the assistant has put on the screen: one button for each thing, and a press takes it back.

signal take_back_asked(keys: PackedStringArray)
signal all_asked

## More than these stand behind "Take all back" only.
const MAX_SHOWN: int = 5

## The words of the buttons, for tests.
var words: PackedStringArray = PackedStringArray()
var _title: Label = null


func _init() -> void:
	name = "OnScreen"
	add_theme_constant_override(&"h_separation", 5)
	add_theme_constant_override(&"v_separation", 4)
	hide()


func _ready() -> void:
	_title = UiTheme.label("On screen", UiTheme.DIM_TEXT_COLOR, 12)
	_title.size_flags_vertical = SIZE_SHRINK_CENTER
	add_child(_title)


## `things` come from AssistantActions.shown_now.
func show_these(things: Array[Dictionary]) -> void:
	visible = not things.is_empty()
	var now: PackedStringArray = PackedStringArray()
	for thing: Dictionary in things:
		now.append(str(thing["words"]))
	if now == words:
		return
	words = now
	for button: Node in get_children():
		if button != _title:
			remove_child(button)
			button.queue_free()
	for thing: Dictionary in things.slice(0, MAX_SHOWN):
		var keys: PackedStringArray = thing["keys"]
		_add("%s  ×" % thing["words"], "Take it back", func() -> void: take_back_asked.emit(keys))
	if things.size() > 1:
		_add("Take all back" if things.size() <= MAX_SHOWN else "Take all %d back" % things.size(), "Takes back everything the assistant has shown", func() -> void: all_asked.emit())


func _add(text: String, tip: String, on_press: Callable) -> void:
	var button: Button = Button.new()
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = FOCUS_NONE
	button.add_theme_font_size_override(&"font_size", 12)
	AssistantPanel._make_narrow(button)
	button.pressed.connect(on_press)
	add_child(button)
