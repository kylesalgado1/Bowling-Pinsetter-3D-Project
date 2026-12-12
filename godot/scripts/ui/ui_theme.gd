class_name UiTheme
extends RefCounted
## The interface's one theme: dark translucent panels, readable text, the highlight colours of
## HighlightService for status words. Built in code so it is reviewable in one place.

const FONT_SIZE: int = 16
const SMALL_FONT_SIZE: int = 13
const TITLE_FONT_SIZE: int = 20
const PANEL_COLOR: Color = Color("091826e8")
const PANEL_BORDER: Color = Color("3a5063dc")
const TEXT_COLOR: Color = Color("f1f6fb")
const DIM_TEXT_COLOR: Color = Color("adbfce")
const ACCENT: Color = Color("68e3ce")
const AMBER: Color = Color("ffc477")
## Status colours (same meaning as the highlight roles; red is never used for a guess).
const OK_COLOR: Color = Color(0.35, 0.85, 0.45)
const WARN_COLOR: Color = Color(0.95, 0.8, 0.25)
const FAULT_COLOR: Color = Color(0.95, 0.3, 0.28)
const INFO_COLOR: Color = Color(0.4, 0.65, 1.0)
const MARGIN: int = 12


static func build() -> Theme:
	var theme: Theme = Theme.new()
	theme.default_font_size = FONT_SIZE
	theme.set_stylebox(&"panel", &"PanelContainer", panel_box())
	theme.set_stylebox(&"panel", &"Panel", panel_box())
	theme.set_color(&"font_color", &"Label", TEXT_COLOR)
	theme.set_color(&"font_color", &"Button", TEXT_COLOR)
	theme.set_color(&"default_color", &"RichTextLabel", TEXT_COLOR)
	theme.set_constant(&"separation", &"VBoxContainer", 6)
	theme.set_constant(&"separation", &"HBoxContainer", 8)
	var normal: StyleBoxFlat = action_style(Color("172c3e"), Color("334b5e"))
	var hover: StyleBoxFlat = action_style(Color("214151"), ACCENT)
	var focus: StyleBoxFlat = action_style(Color.TRANSPARENT, ACCENT)
	focus.set_border_width_all(2)
	for kind: StringName in [&"Button", &"OptionButton"]:
		theme.set_stylebox(&"normal", kind, normal)
		theme.set_stylebox(&"hover", kind, hover)
		theme.set_stylebox(&"pressed", kind, action_style(Color("0d222f"), ACCENT))
		theme.set_stylebox(&"focus", kind, focus)
		theme.set_stylebox(&"disabled", kind, action_style(Color("11212c"), Color("263748")))
	theme.set_stylebox(&"normal", &"LineEdit", normal)
	theme.set_stylebox(&"focus", &"LineEdit", focus)
	return theme


static func action_style(fill: Color, edge: Color) -> StyleBoxFlat:
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = edge
	box.set_border_width_all(1)
	box.set_corner_radius_all(5)
	box.set_content_margin_all(4)
	box.content_margin_left = 9.0
	box.content_margin_right = 9.0
	return box


static func panel_box() -> StyleBoxFlat:
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = PANEL_COLOR
	box.border_color = PANEL_BORDER
	box.set_border_width_all(1)
	box.set_corner_radius_all(6)
	box.set_content_margin_all(MARGIN)
	return box


## A label in one of the status colours.
static func label(text: String, color: Color = TEXT_COLOR, size: int = FONT_SIZE) -> Label:
	var result: Label = Label.new()
	result.text = text
	result.add_theme_color_override(&"font_color", color)
	result.add_theme_font_size_override(&"font_size", size)
	return result
