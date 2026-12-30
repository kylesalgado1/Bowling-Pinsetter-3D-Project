class_name LaneChips
extends Control
## Which lane a question is about. Each cell shows the lane's state, so the row is also a short look at
## the house. The first cell follows the mechanic; the lane it stands on has a line under its cell.

signal chosen(lane: int)

const CELL: Vector2 = Vector2(38.0, 24.0)
const HERE: float = 46.0
const GAP: float = 2.0

var station: Workstation = null
var _hover: int = -1
var _age: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(HERE + 4.0 * (CELL.x + GAP), CELL.y)
	mouse_filter = MOUSE_FILTER_STOP
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	mouse_exited.connect(func() -> void: _hover = -1; queue_redraw())


func _process(delta: float) -> void:
	_age += delta
	if _age >= 0.25 and is_visible_in_tree():
		_age = 0.0
		queue_redraw()


## Cell 0 follows the mechanic, cells 1 to 4 are the lanes.
static func cell(index: int) -> Rect2:
	return Rect2(0.0, 0.0, HERE, CELL.y) if index == 0 else Rect2(HERE + GAP + (index - 1) * (CELL.x + GAP), 0.0, CELL.x, CELL.y)


func _cell_at(at: Vector2) -> int:
	for index: int in 5:
		if cell(index).has_point(at):
			return index
	return -1


func _gui_input(event: InputEvent) -> void:
	var moved: InputEventMouseMotion = event as InputEventMouseMotion
	if moved != null:
		var over: int = _cell_at(moved.position)
		if over != _hover:
			_hover = over
			queue_redraw()
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and _cell_at(click.position) >= 0:
		chosen.emit(_cell_at(click.position))
		accept_event()
		queue_redraw()


func _get_tooltip(at: Vector2) -> String:
	var index: int = _cell_at(at)
	if index == 0:
		return "Ask about the lane you stand at"
	return "Ask about lane %d%s" % [index, "" if station == null else ": " + UiTheme.status_word(station.status_of(index)).to_lower()] if index > 0 else ""


func _draw() -> void:
	if station == null or station.lane == null:
		return
	for index: int in 5:
		var box: Rect2 = cell(index)
		var open: bool = station.chosen_lane == index
		var ink: Color = UiTheme.INK_COLOR if open else UiTheme.TEXT_COLOR
		Ink.plate(self, box, UiTheme.ACCENT if open else (UiTheme.PLATE_HOVER if _hover == index else UiTheme.PLATE_COLOR), UiTheme.PANEL_BORDER)
		if index == 0:
			draw_string(UiTheme.bold_font(), Vector2(0.0, 16.5), "HERE", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 12, ink)
			continue
		draw_string(UiTheme.stencil_font(), box.position + Vector2(5.0, 17.5), str(index), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, ink)
		var mark: Vector2 = box.position + Vector2(27.0, 12.0)
		if open:
			Ink.disc(self, mark, 8.5, UiTheme.INK_COLOR)
		UiTheme.draw_status(self, mark, 5.5, station.status_of(index))
		if station.chosen_lane == 0 and station.number() == index:
			draw_rect(Rect2(box.position.x + 1.0, box.end.y - 3.0, box.size.x - 2.0, 2.0), UiTheme.ACCENT)
