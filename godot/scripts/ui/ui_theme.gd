class_name UiTheme
extends RefCounted
## The interface's one theme, built in code so it is reviewable in one place.
##
## The look is the shop's own hardware: charcoal phenolic plates, bone engraving, hairline rules and
## the corner boxes of a score-sheet frame. Colour is kept for one job. A coloured mark always means a
## machine status (STATUS below), and it always comes with its shape and its word.

const Plate: FontFile = preload("res://fonts/BackEnd-Regular.ttf")
const PlateBold: FontFile = preload("res://fonts/BackEnd-Bold.ttf")
const Stencil: FontFile = preload("res://fonts/BackEnd-Stencil.ttf")

const FONT_SIZE: int = 16
const SMALL_FONT_SIZE: int = 13
const TITLE_FONT_SIZE: int = 20
const MARGIN: int = 12

## Grounds, from the back to the front, and the two rules.
const PANEL_COLOR: Color = Color("17181af2")
const CELL_COLOR: Color = Color("202224")
const PLATE_COLOR: Color = Color("2b2d30")
const PLATE_HOVER: Color = Color("393b3e")
const PLATE_DOWN: Color = Color("111213")
const PANEL_BORDER: Color = Color("4a4b4b")
const HAIRLINE: Color = Color("36383a")
## Lettering: bone, worn bone and the faint print of a form.
const TEXT_COLOR: Color = Color("ece3d0")
const DIM_TEXT_COLOR: Color = Color("aca695")
const FAINT_COLOR: Color = Color("7d796f")
const INK_COLOR: Color = Color("17181a")
## The one emphasis that is not a status: a bone plate with dark lettering.
const ACCENT: Color = Color("ece3d0")

## Status colours, reserved for the state of a machine, a repair or a service.
const OK_COLOR: Color = Color("5cba6c")
const WARN_COLOR: Color = Color("ecc944")
const AMBER: Color = Color("f08c2e")
const FAULT_COLOR: Color = Color("ea534b")
const INFO_COLOR: Color = Color("62a4ec")
const OFF_COLOR: Color = Color("949595")

const OPERATIONAL: StringName = &"operational"
const WARNING: StringName = &"warning"
const MAINTENANCE: StringName = &"maintenance"
const FAULT: StringName = &"fault"
const DIAGNOSTIC: StringName = &"diagnostic"
const OFFLINE: StringName = &"offline"
## Status: [colour, word, character for a line of text]. draw_status draws the same six shapes.
const STATUS: Dictionary[StringName, Array] = {
	OPERATIONAL: [OK_COLOR, "Operational", "●"],
	WARNING: [WARN_COLOR, "Warning", "▲"],
	MAINTENANCE: [AMBER, "Maintenance required", "◆"],
	FAULT: [FAULT_COLOR, "Fault detected", "■"],
	DIAGNOSTIC: [INFO_COLOR, "Diagnostic mode", "○"],
	OFFLINE: [OFF_COLOR, "Offline", "□"],
}


static func status_color(status: StringName) -> Color:
	return (STATUS[status] as Array)[0]


static func status_word(status: StringName) -> String:
	return (STATUS[status] as Array)[1]


static func status_mark(status: StringName) -> String:
	return (STATUS[status] as Array)[2]


## The status shape: disc, triangle, diamond, square with a cross, ring, hollow square.
static func draw_status(on: CanvasItem, at: Vector2, radius: float, status: StringName) -> void:
	var color: Color = status_color(status)
	var thin: float = maxf(1.0, radius * 0.28)
	match status:
		OPERATIONAL:
			Ink.disc(on, at, radius * 0.86, color)
		WARNING:
			Ink.shape(on, PackedVector2Array([at + Vector2(0.0, -radius), at + Vector2(radius, radius * 0.8), at + Vector2(-radius, radius * 0.8)]), color)
			on.draw_line(at + Vector2(0.0, -radius * 0.42), at + Vector2(0.0, radius * 0.22), INK_COLOR, thin)
			Ink.disc(on, at + Vector2(0.0, radius * 0.52), thin * 0.55, INK_COLOR)
		MAINTENANCE:
			Ink.shape(on, PackedVector2Array([at + Vector2(0.0, -radius), at + Vector2(radius, 0.0), at + Vector2(0.0, radius), at + Vector2(-radius, 0.0)]), color)
		FAULT:
			var half: Vector2 = Vector2.ONE * radius * 0.88
			on.draw_rect(Rect2(at - half, half * 2.0), color)
			var arm: float = radius * 0.42
			on.draw_line(at + Vector2(-arm, -arm), at + Vector2(arm, arm), INK_COLOR, thin, true)
			on.draw_line(at + Vector2(-arm, arm), at + Vector2(arm, -arm), INK_COLOR, thin, true)
		DIAGNOSTIC:
			Ink.ring(on, at, radius * 0.74, color, thin * 1.2)
			Ink.disc(on, at, radius * 0.24, color)
		_:
			var box: Vector2 = Vector2.ONE * radius * 0.76
			Ink.outline(on, Rect2(at - box, box * 2.0), color, thin)


static func plate_font() -> Font:
	return _with_fallback(Plate)


static func bold_font() -> Font:
	return _with_fallback(PlateBold)


static func stencil_font() -> Font:
	return _with_fallback(Stencil)


## Characters the engraved face lacks come from the engine's font instead of an empty box.
static func _with_fallback(face: FontFile) -> Font:
	if face.fallbacks.is_empty():
		face.fallbacks = [ThemeDB.fallback_font]
	return face


static func build() -> Theme:
	var theme: Theme = Theme.new()
	theme.default_font = plate_font()
	theme.default_font_size = FONT_SIZE
	for kind: StringName in [&"PanelContainer", &"Panel"]:
		theme.set_stylebox(&"panel", kind, panel_box())
	# What opens over a panel hides it completely.
	for kind: StringName in [&"PopupPanel", &"PopupMenu", &"TooltipPanel"]:
		var over: InkBox = panel_box()
		over.bg_color = CELL_COLOR
		theme.set_stylebox(&"panel", kind, over)
	theme.set_color(&"font_color", &"Label", TEXT_COLOR)
	theme.set_constant(&"line_spacing", &"Label", 1)
	theme.set_color(&"font_color", &"TooltipLabel", TEXT_COLOR)
	theme.set_color(&"default_color", &"RichTextLabel", TEXT_COLOR)
	theme.set_font(&"bold_font", &"RichTextLabel", bold_font())
	theme.set_constant(&"separation", &"VBoxContainer", 6)
	theme.set_constant(&"separation", &"HBoxContainer", 8)
	var normal: InkBox = action_style(PLATE_COLOR, PANEL_BORDER)
	var hover: InkBox = action_style(PLATE_HOVER, DIM_TEXT_COLOR)
	var down: InkBox = action_style(PLATE_DOWN, ACCENT)
	var focus: InkBox = action_style(Color.TRANSPARENT, ACCENT)
	focus.set_border_width_all(2)
	for kind: StringName in [&"Button", &"OptionButton", &"MenuButton"]:
		theme.set_stylebox(&"normal", kind, normal)
		theme.set_stylebox(&"hover", kind, hover)
		theme.set_stylebox(&"pressed", kind, down)
		theme.set_stylebox(&"hover_pressed", kind, down)
		theme.set_stylebox(&"focus", kind, focus)
		theme.set_stylebox(&"disabled", kind, action_style(Color("1c1d1f"), HAIRLINE))
		for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			theme.set_color(state, kind, TEXT_COLOR)
		theme.set_color(&"font_disabled_color", kind, FAINT_COLOR)
	for kind: StringName in [&"CheckBox", &"CheckButton"]:
		for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			theme.set_color(state, kind, TEXT_COLOR)
	for kind: StringName in [&"LineEdit", &"TextEdit"]:
		theme.set_stylebox(&"normal", kind, action_style(PLATE_DOWN, PANEL_BORDER))
		theme.set_stylebox(&"read_only", kind, action_style(PLATE_DOWN, HAIRLINE))
		theme.set_stylebox(&"focus", kind, focus)
		theme.set_color(&"font_color", kind, TEXT_COLOR)
		theme.set_color(&"font_placeholder_color", kind, DIM_TEXT_COLOR)
		theme.set_color(&"caret_color", kind, TEXT_COLOR)
		theme.set_color(&"selection_color", kind, Color(TEXT_COLOR, 0.28))
	theme.set_stylebox(&"focus", &"ScrollContainer", focus)
	theme.set_stylebox(&"hover", &"PopupMenu", action_style(PLATE_HOVER, PLATE_HOVER))
	theme.set_color(&"font_color", &"PopupMenu", TEXT_COLOR)
	theme.set_color(&"font_hover_color", &"PopupMenu", TEXT_COLOR)
	_rules_and_bars(theme)
	return theme


static func _rules_and_bars(theme: Theme) -> void:
	for kind: StringName in [&"HSeparator", &"VSeparator"]:
		var rule: StyleBoxLine = StyleBoxLine.new()
		rule.color = PANEL_BORDER
		rule.vertical = kind == &"VSeparator"
		theme.set_stylebox(&"separator", kind, rule)
	for kind: StringName in [&"VScrollBar", &"HScrollBar"]:
		theme.set_stylebox(&"scroll", kind, bar(Color(PLATE_DOWN, 0.6), 3))
		theme.set_stylebox(&"grabber", kind, bar(PANEL_BORDER, 3))
		theme.set_stylebox(&"grabber_highlight", kind, bar(DIM_TEXT_COLOR, 3))
		theme.set_stylebox(&"grabber_pressed", kind, bar(TEXT_COLOR, 3))
	theme.set_stylebox(&"background", &"ProgressBar", bar(PLATE_DOWN, 0))
	theme.set_stylebox(&"fill", &"ProgressBar", bar(DIM_TEXT_COLOR, 0))
	theme.set_stylebox(&"slider", &"HSlider", bar(PLATE_DOWN, 3))
	theme.set_stylebox(&"grabber_area", &"HSlider", bar(DIM_TEXT_COLOR, 3))
	theme.set_stylebox(&"grabber_area_highlight", &"HSlider", bar(TEXT_COLOR, 3))


static func bar(fill: Color, thickness: int) -> InkBox:
	var box: InkBox = InkBox.new()
	box.bg_color = fill
	box.set_content_margin_all(thickness)
	return box


static func action_style(fill: Color, edge: Color) -> InkBox:
	var box: InkBox = InkBox.new()
	box.bg_color = fill
	box.border_color = edge
	box.set_border_width_all(1)
	box.set_content_margin_all(4)
	box.content_margin_left = 9.0
	box.content_margin_right = 9.0
	return box


static func panel_box() -> InkBox:
	var box: InkBox = InkBox.new()
	box.bg_color = PANEL_COLOR
	box.border_color = PANEL_BORDER
	box.set_border_width_all(1)
	box.set_content_margin_all(MARGIN)
	return box


## A label in one of the theme's colours.
static func label(text: String, color: Color = TEXT_COLOR, size: int = FONT_SIZE) -> Label:
	var result: Label = Label.new()
	result.text = text
	result.add_theme_color_override(&"font_color", color)
	result.add_theme_font_size_override(&"font_size", size)
	return result


## The cue for the suggested action in menus and panels: the bone plate among the charcoal ones.
static func recommended_action() -> Theme:
	var cue := Theme.new()
	for kind: StringName in [&"Button", &"OptionButton"]:
		cue.set_stylebox(&"normal", kind, action_style(ACCENT, ACCENT))
		cue.set_stylebox(&"hover", kind, action_style(Color("fffaf0"), ACCENT))
		cue.set_stylebox(&"pressed", kind, action_style(DIM_TEXT_COLOR, ACCENT))
		for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			cue.set_color(state, kind, INK_COLOR)
	return cue
