class_name InkBox
extends StyleBox
## The interface's plate: a flat ground with a square border, made of filled rectangles only. Godot's
## flat style box makes a vertex buffer every time it is drawn, which costs a wait for the graphics
## chip (see Ink), so a bar that fills or a text that grows would slow the whole game.

var bg_color: Color = Color.TRANSPARENT:
	set(value):
		if value != bg_color:
			bg_color = value
			emit_changed()
var border_color: Color = Color.TRANSPARENT:
	set(value):
		if value != border_color:
			border_color = value
			emit_changed()
## Border width at the left, top, right and bottom. The words keep clear of it unless a margin is set.
var border: Array[int] = [0, 0, 0, 0]:
	set(value):
		border = value
		for side: int in 4:
			if get_content_margin(side) < 0.0:
				set_content_margin(side, border[side])
		emit_changed()


func set_border_width_all(width: int) -> void:
	border = [width, width, width, width]


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	if bg_color.a > 0.0:
		RenderingServer.canvas_item_add_rect(to_canvas_item, rect, bg_color)
	if border_color.a <= 0.0:
		return
	var inner: Rect2 = Rect2(rect.position.x, rect.position.y + border[1], rect.size.x, rect.size.y - border[1] - border[3])
	for edge: Rect2 in [Rect2(inner.position, Vector2(border[0], inner.size.y)), Rect2(rect.position, Vector2(rect.size.x, border[1])),
			Rect2(inner.end.x - border[2], inner.position.y, border[2], inner.size.y), Rect2(rect.position.x, inner.end.y, rect.size.x, border[3])]:
		if edge.has_area():
			RenderingServer.canvas_item_add_rect(to_canvas_item, edge, border_color)
