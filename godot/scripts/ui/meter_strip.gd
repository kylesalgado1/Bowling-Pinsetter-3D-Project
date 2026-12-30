extends Control
## Abstract test jacks. The moving pointers are tied to the two probe
## selectors. This is a diagram of the virtual branch, never a pinout.
const RED := Color("ff837b")
const COM := UiTheme.TEXT_COLOR
var points: Array
var red := 0
var black := 5


func _init() -> void:
	custom_minimum_size = Vector2(414,78)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	if points.is_empty():
		return
	var step := size.x / points.size()
	var font := get_theme_default_font()
	draw_line(Vector2(step * 0.5,43),Vector2(size.x - step * 0.5,43), UiTheme.PANEL_BORDER,2)
	for i: int in points.size():
		var x := step * (i + 0.5)
		var center := Vector2(x,43)
		var tint := RED if i == red else (COM if i == black else UiTheme.FAINT_COLOR)
		Ink.disc(self, center, 8.0, UiTheme.PLATE_DOWN)
		Ink.ring(self, center, 7.0, tint, 2.0)
		Ink.disc(self, center, 2.5, tint)
		draw_string(font, Vector2(x-step/2,70),points[i],HORIZONTAL_ALIGNMENT_CENTER,step,12,UiTheme.TEXT_COLOR)
		if i == red or i == black:
			var lead := "+  COM" if red == black else ("+" if i == red else "COM")
			draw_string(font, Vector2(x-step/2,16),lead,HORIZONTAL_ALIGNMENT_CENTER,step,13,tint)
			draw_line(Vector2(x,20), Vector2(x,32), tint, 2.5,true)
