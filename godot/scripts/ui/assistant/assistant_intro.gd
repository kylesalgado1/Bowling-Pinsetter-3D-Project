class_name AssistantIntro
extends VBoxContainer
## What an empty conversation shows: what the assistant can do, and what the stamps beside its statements
## will mean.

const FULL: String = "The assistant reads the Brunswick manuals, the records of the lanes and the live readings. It explains, and points things out in the hall. It never touches a machine."
const BASIC: String = "The game answers from its own data: the code on the display, its documented causes and the steps of the repair. With the backend running, the assistant also reads the manuals and the records of the lanes."
## [kind, stamp, meaning]
const FULL_STAMPS: Array[Array] = [
	["documented", "MANUAL", "Stands in a Brunswick manual. Click the stamp to read the page."],
	["simulated", "LIVE", "Read from the machines now."],
	["simulated", "RECORD", "Recorded in this simulation earlier."],
	["inferred", "INFERRED", "The assistant's own conclusion, not a documented fact."],
	["unavailable", "NOT FOUND", "Neither the manuals nor the records tell it."],
]
const BASIC_STAMPS: Array[Array] = [["simulated", "BASIC", "From the game's own data, with the page the data names."]]

var full: bool = false
var _drawn: bool = false


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 8)


func show_for(with_backend: bool) -> void:
	if _drawn and with_backend == full:
		return
	full = with_backend
	_drawn = true
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	add_child(_words(FULL if full else BASIC, UiTheme.TEXT_COLOR))
	for line: Array in FULL_STAMPS if full else BASIC_STAMPS:
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 10)
		var stamp: AnswerStamp = AnswerStamp.new()
		stamp.kind = line[0]
		stamp.word = line[1]
		row.add_child(stamp)
		row.add_child(_words(line[2], UiTheme.DIM_TEXT_COLOR))
		add_child(row)


static func _words(text: String, color: Color) -> Label:
	var label: Label = UiTheme.label(text, color, UiTheme.SMALL_FONT_SIZE)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	return label
