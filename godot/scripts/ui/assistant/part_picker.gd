class_name PartPicker
extends VBoxContainer
## Chooses the part that "this" means in a question, by typing a few letters of its name, its letter on
## the switch diagram or its place in the machine. Everything comes from data/components/.

signal picked(component_id: StringName)
signal closed

const ROWS: int = 40
## Shown before anything is typed: the contacts the controller reads, then the assemblies.
const FIRST_KINDS: Array[String] = ["switch", "sensor", "assembly"]

var field: LineEdit = LineEdit.new()
var rows: VBoxContainer = VBoxContainer.new()
var _count: Label = UiTheme.label("", UiTheme.FAINT_COLOR, 12)


func _init() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	visible = false


func _ready() -> void:
	var head: HBoxContainer = HBoxContainer.new()
	add_child(head)
	field.name = "PartFilter"
	field.placeholder_text = "Part, such as EC or sweep motor"
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	field.focus_mode = FOCUS_CLICK
	field.text_changed.connect(func(_text: String) -> void: list())
	field.text_submitted.connect(func(_text: String) -> void: _take_first())
	field.gui_input.connect(_on_field_input)
	head.add_child(field)
	var back: Button = Button.new()
	back.text = "Back"
	back.focus_mode = FOCUS_NONE
	back.pressed.connect(func() -> void: closed.emit())
	head.add_child(back)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	rows.size_flags_horizontal = SIZE_EXPAND_FILL
	rows.add_theme_constant_override(&"separation", 2)
	scroll.add_child(rows)
	add_child(_count)


func open() -> void:
	show()
	field.clear()
	list()
	field.grab_focus()


## The parts that fit what is typed, best first.
func matches(typed: String) -> PackedStringArray:
	var wanted: PackedStringArray = typed.strip_edges().to_lower().split(" ", false)
	var found: Array[Array] = []
	var index: AssistantDataIndex = AssistantDataIndex.for_data(Config.core_data())
	for id: String in Config.core_data().components:
		var entry: Dictionary = index.component(id)
		var title: String = str(entry.get("display_name", id)).to_lower()
		if wanted.is_empty():
			var place: int = FIRST_KINDS.find(str(entry.get("kind", "")))
			if place >= 0:
				found.append([place, title, id])
			continue
		var names: PackedStringArray = PackedStringArray([title, id.replace(".", " ").replace("_", " "), str((index.switch_by_component.get(id, {}) as Dictionary).get("switch_id", "")).to_lower()])
		for alias: Variant in entry.get("aliases", []):
			names.append(str((alias as Dictionary).get("alias", "")).to_lower())
		var all: String = " ".join(names)
		var rank: int = 0
		for word: String in wanted:
			if not all.contains(word):
				rank = -1
				break
			# A word of its own ("ec") comes before a part of a longer word ("ejector").
			rank += 0 if names[2] == word else (1 if _is_word(all, word) else 2)
		if rank >= 0:
			found.append([rank, title, id])
	# "Pin holder switch 2" comes before "Pin holder switch 10".
	found.sort_custom(func(a: Array, b: Array) -> bool:
		if a[0] != b[0]:
			return a[0] < b[0]
		return ("%s %s" % [a[1], a[2]]).naturalnocasecmp_to("%s %s" % [b[1], b[2]]) < 0)
	var result: PackedStringArray = PackedStringArray()
	for item: Array in found:
		result.append(item[2])
	return result


static func _is_word(text: String, word: String) -> bool:
	return RegEx.create_from_string("(^|[^a-z0-9])%s([^a-z0-9]|$)" % _escaped(word)).search(text) != null


static func _escaped(word: String) -> String:
	var result: String = ""
	for letter: String in word:
		result += "\\" + letter if letter in "\\^$.|?*+()[]{}" else letter
	return result


func list() -> void:
	for row: Node in rows.get_children():
		rows.remove_child(row)
		row.queue_free()
	var found: PackedStringArray = matches(field.text)
	for id: String in found.slice(0, ROWS):
		var button: Button = Button.new()
		button.text = ComponentRegistry.display_name(StringName(id))
		button.tooltip_text = id
		button.focus_mode = FOCUS_NONE
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.add_theme_font_size_override(&"font_size", UiTheme.SMALL_FONT_SIZE)
		button.pressed.connect(func() -> void: picked.emit(StringName(id)))
		rows.add_child(button)
	if found.is_empty():
		_count.text = "No part of this machine has that name."
	elif found.size() > ROWS:
		_count.text = "%d of %d parts. Type more letters to find the others." % [ROWS, found.size()]
	else:
		_count.text = "%d parts" % found.size() if found.size() > 1 else "1 part"


func _take_first() -> void:
	var found: PackedStringArray = matches(field.text)
	if not field.text.strip_edges().is_empty() and not found.is_empty():
		picked.emit(StringName(found[0]))


func _on_field_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"cancel"):
		field.accept_event()
		closed.emit()
