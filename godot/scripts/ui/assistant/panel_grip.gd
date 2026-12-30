class_name PanelGrip
extends Control
## The edge of a panel by which it is made wider or narrower. A double click asks for its first width.

signal dragged(by: float)
signal let_go
signal first_width_asked


func _init() -> void:
	mouse_default_cursor_shape = CURSOR_HSIZE
	tooltip_text = "Drag to make the panel wider. Double-click for its first width."
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)


func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.double_click:
			first_width_asked.emit()
		if not button.pressed:
			let_go.emit()
		accept_event()
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and motion.button_mask & MOUSE_BUTTON_MASK_LEFT != 0:
		dragged.emit(motion.relative.x)
		accept_event()


func _draw() -> void:
	if get_global_rect().has_point(get_global_mouse_position()):
		draw_rect(Rect2(size.x * 0.5 - 1.0, 0.0, 2.0, size.y), UiTheme.ACCENT)
