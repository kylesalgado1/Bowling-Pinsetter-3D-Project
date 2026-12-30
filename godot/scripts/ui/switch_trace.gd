extends Control
## A transition recorder. The inspector supplies the machine clock, so a
## stopped lane keeps its last four seconds even while other lanes run.

const WINDOW_MS := 4000
const LABELS := ["A", "B", "C", "D", "SM", "G", "ST", "OOR", "TS1", "TS2"]
const LEFT := 42.0
const TOP := 24.0
const ROW := 20.0
const INK := UiTheme.TEXT_COLOR
const GRID := UiTheme.PANEL_BORDER

## Milliseconds from the left edge and the ten simultaneous contact states.
var _changes: Array[Vector2i] = []


func _init() -> void:
	custom_minimum_size = Vector2(306, 248)
	mouse_filter = MOUSE_FILTER_IGNORE


func update_trace(samples: Array[Dictionary], end_ms: int) -> void:
	_changes.clear()
	for sample: Dictionary in samples:
		var offset := int(sample.ms) - end_ms + WINDOW_MS
		if offset > WINDOW_MS:
			break
		# Carry the last known reading into the window. Unknown time
		# before the very first sample stays blank.
		var change := Vector2i(maxi(0, offset), int(sample.bits))
		if not _changes.is_empty() and _changes[-1].x == change.x:
			_changes[-1] = change
		else:
			_changes.append(change)
	queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	var right := size.x - 15.0
	var bottom := TOP + ROW * LABELS.size()
	draw_rect(Rect2(Vector2.ZERO, size), UiTheme.PLATE_DOWN)
	draw_string(font, Vector2(8, 16), "SWITCH TRACE", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)
	_indicator(Vector2(right - 110, 12), true, INK)
	draw_string(font, Vector2(right - 102, 16), "Closed", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)
	_indicator(Vector2(right - 44, 12), false, INK)
	draw_string(font, Vector2(right - 36, 16), "Open", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)

	# Quarter-second divisions, with a stronger line at each whole second.
	for tick: int in range(17):
		var x := lerpf(LEFT, right, tick / 16.0)
		var major := tick % 4 == 0
		draw_line(Vector2(x, TOP), Vector2(x, bottom), GRID if major else UiTheme.HAIRLINE)
		if major:
			var label := "%d s" % (tick / 4 - 4)
			draw_string(font, Vector2(x - 15, bottom + 17), label, HORIZONTAL_ALIGNMENT_CENTER, 30, 11, INK)
	for row: int in range(LABELS.size() + 1):
		var y := TOP + ROW * row
		draw_line(Vector2(0, y), Vector2(size.x, y), UiTheme.HAIRLINE)
	for row: int in LABELS.size():
		var y := TOP + ROW * (row + 0.5)
		draw_string(font, Vector2(0, y + 4), LABELS[row], HORIZONTAL_ALIGNMENT_RIGHT, 35, 12, INK)
		if not _changes.is_empty():
			_draw_channel(1 << row, y, right, INK)


func _draw_channel(mask: int, y: float, right: float, color: Color) -> void:
	var points := PackedVector2Array()
	var closed := false
	var start := LEFT
	for change: Vector2i in _changes:
		var high := (change.y & mask) != 0
		if not points.is_empty() and high == closed:
			continue
		var x := lerpf(LEFT, right, float(change.x) / WINDOW_MS)
		if not points.is_empty():
			points.append(Vector2(x, points[-1].y))
			if closed:
				draw_rect(Rect2(start, y - 5, x - start, 10), Color(color, 0.14))
		closed = high
		start = x
		points.append(Vector2(x, y - 5 if high else y + 5))
	var endpoint := Vector2(right, points[-1].y)
	if start < right:
		points.append(endpoint)
		if closed:
			draw_rect(Rect2(start, y - 5, right - start, 10), Color(color, 0.14))
	if points.size() >= 2:
		Ink.trace(self, points, color, 1.8)
	_indicator(endpoint, closed, color)


func _indicator(at: Vector2, closed: bool, color: Color) -> void:
	Ink.disc(self, at, 3.2, color)
	if not closed:
		Ink.disc(self, at, 1.9, UiTheme.PLATE_DOWN)
