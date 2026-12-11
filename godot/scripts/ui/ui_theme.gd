class_name UiTheme
extends RefCounted
## The interface's one theme: dark translucent panels, readable text, the highlight colours of
## HighlightService for status words. Built in code so it is reviewable in one place.

const FONT_SIZE: int = 16
const SMALL_FONT_SIZE: int = 13
const TITLE_FONT_SIZE: int = 20
const PANEL_COLOR: Color = Color(0.06, 0.07, 0.09, 0.86)
const PANEL_BORDER: Color = Color(0.32, 0.36, 0.42, 0.9)
const TEXT_COLOR: Color = Color(0.92, 0.93, 0.95)
const DIM_TEXT_COLOR: Color = Color(0.62, 0.65, 0.7)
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
	return theme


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
