class_name AnswerStamp
extends BaseButton
## The stamp in the margin of a statement: a word for the kind of source and, for a manual, the page.
##
## The four kinds differ in shape and not in colour, because colour is kept for the state of machines:
## a manual is a solid bone plate, the simulation a dark plate, a conclusion a dashed outline, and what
## was not found an empty line.

var word: String = "":
	set(value):
		word = value
		queue_redraw()
var page: String = "":
	set(value):
		page = value
		disabled = value.is_empty()
		mouse_default_cursor_shape = CURSOR_ARROW if disabled else CURSOR_POINTING_HAND
		custom_minimum_size.y = 20.0 if disabled else 34.0
		queue_redraw()
var kind: String = ""


func _init() -> void:
	disabled = true
	focus_mode = FOCUS_NONE
	custom_minimum_size = Vector2(AnswerLog.STAMP_WIDTH, 20.0)
	size_flags_vertical = SIZE_SHRINK_BEGIN
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)


func _draw() -> void:
	var plate: Rect2 = Rect2(0.0, 1.0, size.x, 18.0)
	var ink: Color = UiTheme.TEXT_COLOR
	match kind:
		"documented":
			draw_rect(plate, Color("fffaf0") if is_hovered() and not disabled else UiTheme.ACCENT)
			ink = UiTheme.INK_COLOR
		"inferred", "question":
			for y: float in [plate.position.y + 0.5, plate.end.y - 0.5]:
				Ink.dashes(self, Vector2(0.0, y), Vector2(size.x, y), UiTheme.DIM_TEXT_COLOR, 1.0, 4.0)
			ink = UiTheme.DIM_TEXT_COLOR
		"unavailable":
			draw_line(Vector2(0.0, plate.end.y - 0.5), Vector2(size.x, plate.end.y - 0.5), UiTheme.PANEL_BORDER)
			ink = UiTheme.FAINT_COLOR
		_:
			Ink.plate(self, plate, UiTheme.PLATE_COLOR, UiTheme.PANEL_BORDER)
	draw_string(UiTheme.bold_font(), Vector2(0.0, 14.5), word, HORIZONTAL_ALIGNMENT_CENTER, size.x, 11, ink)
	if not page.is_empty():
		draw_string(UiTheme.plate_font(), Vector2(0.0, 31.0), "p. " + page, HORIZONTAL_ALIGNMENT_CENTER, size.x, 12, UiTheme.TEXT_COLOR if is_hovered() else UiTheme.DIM_TEXT_COLOR)
