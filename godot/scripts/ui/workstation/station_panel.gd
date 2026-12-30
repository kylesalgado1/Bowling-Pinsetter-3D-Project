class_name StationPanel
extends Control
## One of the workstation's ten instruments. It has four sizes: hidden, a one-line plate, a panel that
## stays up while the player walks or bowls, and a full sheet with a free cursor.
##
## A panel draws itself. Its ground ignores the mouse, so it never blocks a throw; only the three
## buttons on its title bar take a click. `printed` keeps the words of the last drawing for tests.
##
## All words are drawn after all shapes, whatever the order they are written in. Every change between
## letters and shapes costs the graphics chip an order of its own, and a list with a lamp in each row
## would need forty of them.

signal size_asked(panel: StationPanel, wanted: int)

enum { HIDDEN, PLATE, PANEL, SHEET }

const WIDTH: float = 344.0
const HEAD: float = 30.0
const PAD: float = 12.0
const BUTTON: float = 22.0
const SMALL: int = UiTheme.SMALL_FONT_SIZE

## The number key (0 to 9) and the words on the title bar.
var key: int = 0
var title: String = ""
var open_height: float = 240.0
## Redraws per second while visible.
var rate: float = 4.0
var shown: int = HIDDEN
var station: Workstation = null
## What it shows first (see Workstation.put_first).
var about: String = ""
var printed: PackedStringArray = PackedStringArray()
## The words of the picture that is being made, by font and then by size.
var _words: Dictionary[Font, Dictionary] = {}
var _buttons: Array[Button] = []
var _age: float = 0.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	clip_contents = true
	for i: int in 3:
		var button: Button = Button.new()
		button.name = ["Smaller", "Larger", "Hide"][i]
		button.tooltip_text = ["Smaller  [-]", "Larger  [=]", "Hide  [%d]" % key][i]
		button.focus_mode = Control.FOCUS_NONE
		button.set_anchors_preset(PRESET_TOP_RIGHT)
		button.position = Vector2(-PAD * 0.5 - BUTTON * (3 - i), 4.0)
		button.size = Vector2(BUTTON, BUTTON)
		button.flat = true
		button.draw.connect(_draw_button.bind(button, i))
		button.pressed.connect(_on_button.bind(i))
		add_child(button)
		_buttons.append(button)
	apply_size(HIDDEN)


## Called by the workstation, which places the panel.
func apply_size(wanted: int) -> void:
	shown = wanted
	visible = shown != HIDDEN
	mouse_filter = MOUSE_FILTER_STOP if shown == SHEET else MOUSE_FILTER_IGNORE
	_buttons[0].disabled = shown <= PLATE
	_buttons[1].disabled = shown >= SHEET
	_resized_to(shown)
	queue_redraw()


func put_first(what: String) -> void:
	about = what
	_about_changed()
	queue_redraw()


## The height the panel takes in the dock at its present size.
func dock_height() -> float:
	return HEAD if shown == PLATE else open_height


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_age += delta
	if _age >= 1.0 / rate:
		_age = 0.0
		queue_redraw()


func _on_button(index: int) -> void:
	size_asked.emit(self, [shown - 1, shown + 1, HIDDEN][index])


func _draw_button(button: Button, index: int) -> void:
	var ink: Color = UiTheme.FAINT_COLOR if button.disabled else (UiTheme.TEXT_COLOR if button.is_hovered() else UiTheme.DIM_TEXT_COLOR)
	var at: Vector2 = button.size * 0.5
	match index:
		0:
			button.draw_line(at + Vector2(-5.0, 4.0), at + Vector2(5.0, 4.0), ink, 1.5)
		1:
			Ink.outline(button, Rect2(at - Vector2(5.0, 5.0), Vector2(10.0, 10.0)), ink, 1.5)
		2:
			button.draw_line(at + Vector2(-4.5, -4.5), at + Vector2(4.5, 4.5), ink, 1.5, true)
			button.draw_line(at + Vector2(-4.5, 4.5), at + Vector2(4.5, -4.5), ink, 1.5, true)


func _draw() -> void:
	printed.clear()
	_draw_all()
	for face: Font in _words:
		for points: int in _words[face]:
			for line: Array in _words[face][points]:
				draw_string(face, line[0], line[1], line[2], line[3], points, line[4])
	_words.clear()


func _draw_all() -> void:
	Ink.plate(self, Rect2(Vector2.ZERO, size), UiTheme.PANEL_COLOR, UiTheme.PANEL_BORDER)
	# The corner box holds the panel's number, like the first-ball box of a frame.
	draw_rect(Rect2(1.0, 1.0, HEAD - 2.0, HEAD - 2.0), UiTheme.PLATE_COLOR)
	write(Vector2(0.0, 21.0), str(key), UiTheme.TEXT_COLOR, 17, HORIZONTAL_ALIGNMENT_CENTER, HEAD, UiTheme.stencil_font())
	draw_line(Vector2(HEAD - 0.5, 0.0), Vector2(HEAD - 0.5, HEAD), UiTheme.PANEL_BORDER)
	var room: float = size.x - HEAD - 3.0 * BUTTON - 18.0
	var used: float = write(Vector2(HEAD + 10.0, 20.0), title, UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, room, UiTheme.bold_font())
	if shown == PLATE:
		_draw_plate(Rect2(HEAD + 20.0 + used, 0.0, room - used - 12.0, HEAD))
		return
	write(Vector2(HEAD + 20.0 + used, 20.0), subtitle(), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, room - used - 12.0)
	draw_line(Vector2(0.0, HEAD - 0.5), Vector2(size.x, HEAD - 0.5), UiTheme.PANEL_BORDER)
	if station == null or station.lane == null:
		return
	if shown == PANEL:
		_draw_panel(Rect2(PAD, HEAD + PAD * 0.75, size.x - 2.0 * PAD, size.y - HEAD - PAD * 1.5))
	else:
		_draw_sheet(Rect2(PAD * 2.0, HEAD + PAD, size.x - 4.0 * PAD, size.y - HEAD - PAD * 2.0))


## The words after the title. Lane panels name their lane.
func subtitle() -> String:
	return ""


## One line for the plate.
func reading() -> String:
	return subtitle()


## The status shown on the rail and the plate, or &"" when the instrument has none.
func rail_status() -> StringName:
	return &""


## A short word or number for the rail cell when there is no status.
func rail_text() -> String:
	return ""


func _resized_to(_size: int) -> void:
	pass


func _about_changed() -> void:
	pass


func _draw_plate(at: Rect2) -> void:
	var status: StringName = rail_status()
	var x: float = at.position.x
	if status != &"":
		UiTheme.draw_status(self, Vector2(x + 6.0, HEAD * 0.5), 6.0, status)
		x += 18.0
	write(Vector2(x, 20.0), reading(), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.end.x - x)


func _draw_panel(_at: Rect2) -> void:
	pass


func _draw_sheet(at: Rect2) -> void:
	_draw_panel(at)


# --- Drawing words and marks --------------------------------------------------------------------

## Draws one line and returns its width. A line that does not fit is cut with an ellipsis.
func write(at: Vector2, words: String, color: Color = UiTheme.TEXT_COLOR, points: int = SMALL, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0, font: Font = null) -> float:
	if words.is_empty():
		return 0.0
	var face: Font = font if font != null else UiTheme.plate_font()
	var fitted: String = words
	var length: float = face.get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
	if width > 0.0 and length > width:
		while fitted.length() > 1 and face.get_string_size(fitted + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, points).x > width:
			fitted = fitted.left(-1).strip_edges(false, true)
		fitted += "…"
		length = width
	var same: Array = _words.get_or_add(face, {}).get_or_add(points, [])
	same.append([at, fitted, align, width, color])
	printed.append(fitted)
	return length


## Wraps words over at most `lines` lines and returns the height used.
func write_wrapped(at: Vector2, words: String, width: float, color: Color = UiTheme.DIM_TEXT_COLOR, points: int = SMALL, lines: int = 3) -> float:
	if words.is_empty():
		return 0.0
	var face: Font = UiTheme.plate_font()
	var line: float = points * 1.32
	var rows: Array[String] = []
	var row: String = ""
	for word: String in words.split(" ", false):
		var longer: String = word if row.is_empty() else row + " " + word
		if not row.is_empty() and face.get_string_size(longer, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x > width:
			rows.append(row)
			row = word
		else:
			row = longer
	rows.append(row)
	for i: int in mini(rows.size(), lines):
		var last: bool = i == lines - 1 and rows.size() > lines
		write(at + Vector2(0.0, points + i * line), rows[i] + (" " + rows[i + 1] if last else ""), color, points, HORIZONTAL_ALIGNMENT_LEFT, width)
	return mini(rows.size(), lines) * line


func rule(y: float, from: float, to: float, color: Color = UiTheme.HAIRLINE) -> void:
	draw_line(Vector2(from, y), Vector2(to, y), color)


## A section heading with its hairline.
func heading(at: Rect2, words: String) -> void:
	var used: float = write(at.position + Vector2(0.0, 11.0), words, UiTheme.DIM_TEXT_COLOR, SMALL)
	rule(at.position.y + 7.0, at.position.x + used + 8.0, at.end.x)


## A status mark with its word. Returns the width used.
func write_status(at: Vector2, status: StringName, points: int = 15) -> float:
	UiTheme.draw_status(self, at + Vector2(7.0, 0.0), 7.0, status)
	return 20.0 + write(at + Vector2(20.0, points * 0.36), UiTheme.status_word(status), UiTheme.TEXT_COLOR, points, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())


## A dark window with a code or a reading in it, as on the machine's own display.
func window(at: Rect2, words: String, points: int = 22) -> void:
	Ink.plate(self, at, UiTheme.PLATE_DOWN, UiTheme.PANEL_BORDER)
	write(Vector2(at.position.x, at.get_center().y + points * 0.36), words, UiTheme.TEXT_COLOR, points, HORIZONTAL_ALIGNMENT_CENTER, at.size.x, UiTheme.bold_font())


## A contact lamp: filled while the contact is closed, hollow while it is open.
func lamp(at: Vector2, on: bool, side: float = 9.0) -> void:
	var box: Rect2 = Rect2(at - Vector2.ONE * side * 0.5, Vector2.ONE * side)
	if on:
		draw_rect(box, UiTheme.TEXT_COLOR)
	else:
		Ink.outline(self, box.grow(-0.75), UiTheme.FAINT_COLOR, 1.5)


## Ten places drawn as a rack seen from the bowler, the head pin nearest. Bit 0 is place 1.
func rack(at: Vector2, step: float, mask: int, numbered: bool = false) -> void:
	const ROWS: Array[Array] = [[7, 8, 9, 10], [4, 5, 6], [2, 3], [1]]
	for r: int in ROWS.size():
		for i: int in ROWS[r].size():
			var place: int = ROWS[r][i]
			var spot: Vector2 = at + Vector2((i - (ROWS[r].size() - 1) * 0.5) * step, r * step * 0.87)
			var on: bool = (mask >> (place - 1)) & 1 == 1
			if on:
				Ink.disc(self, spot, step * 0.36, UiTheme.TEXT_COLOR)
			else:
				Ink.ring(self, spot, step * 0.32, UiTheme.FAINT_COLOR, 1.2)
			if numbered:
				write(spot + Vector2(-step * 0.5, 4.0), str(place), UiTheme.INK_COLOR if on else UiTheme.DIM_TEXT_COLOR, 11, HORIZONTAL_ALIGNMENT_CENTER, step)


static func clock_text(ms: int) -> String:
	var seconds: int = floori(ms / 1000.0)
	return "%d:%02d:%02d" % [floori(seconds / 3600.0), floori(seconds / 60.0) % 60, seconds % 60]


static func since_text(ms: int) -> String:
	if ms < 0:
		return "—"
	var seconds: float = ms / 1000.0
	if seconds < 10.0:
		return "%.1f s" % seconds
	if seconds < 60.0:
		return "%d s" % floori(seconds)
	return "%d:%02d" % [floori(seconds / 60.0), floori(seconds) % 60] if seconds < 3600.0 else clock_text(ms)


static func wall_text(at: float) -> String:
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return Time.get_time_string_from_unix_time(int(at) + bias)
