extends Control
## Read-only field guide. Browsing pages never inspects or selects a part.
## Only the public stop code is used to choose the starting page.

const Pages := preload("res://scripts/ui/repair_pages.gd")
const GROUPS := {
	"Jams & power": "EJ EL J1 J2 BA P0 75 PF",
	"Pin loading": "01 02 03 04 05 06 07 08 09 10",
	"Detection": "50 51 52 53 54 55 56 57 58 59",
	"Switches": "60 61 62 63 64 65 66 67 70 71 72 73 74 76",
	"Sweep position": "90 91 92 93 94 95",
}
var code := "EJ"
var steps_box := VBoxContainer.new()
var _root: UiRoot
var _buttons := {}
var _status := UiTheme.label("", UiTheme.ACCENT, 15)
var _scroll := ScrollContainer.new()


func _ready() -> void:
	hide()
	_root = UiRoot.find(get_tree())
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(UiTheme.INK_COLOR, 0.62)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var frame := PanelContainer.new()
	add_child(frame)
	frame.custom_minimum_size = Vector2(970, 642)
	frame.set_anchors_and_offsets_preset(PRESET_CENTER)
	frame.grow_horizontal = GROW_DIRECTION_BOTH
	frame.grow_vertical = GROW_DIRECTION_BOTH
	var panel := UiTheme.panel_box()
	panel.bg_color = UiTheme.CELL_COLOR
	panel.set_content_margin_all(18)
	frame.add_theme_stylebox_override("panel", panel)
	var content := VBoxContainer.new()
	frame.add_child(content)
	var head := HBoxContainer.new()
	content.add_child(head)
	head.add_child(UiTheme.label("Repair guide", UiTheme.TEXT_COLOR, 23))
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	head.add_child(_status)
	var back := Button.new()
	back.text = "Close    [I / Esc]"
	back.pressed.connect(close)
	head.add_child(back)
	content.add_child(HSeparator.new())
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 18)
	content.add_child(columns)
	var index := VBoxContainer.new()
	index.add_theme_constant_override("separation", 4)
	columns.add_child(index)
	for group: String in GROUPS:
		index.add_child(UiTheme.label(group.to_upper(), UiTheme.DIM_TEXT_COLOR, 13))
		var grid := GridContainer.new()
		grid.columns = 5
		index.add_child(grid)
		for value: String in GROUPS[group].split(" "):
			var button := Button.new()
			button.custom_minimum_size.x = 49
			button.text = value
			button.tooltip_text = Pages.page(value).title
			button.pressed.connect(show_code.bind(value))
			grid.add_child(button)
			_buttons[value] = button
	columns.add_child(VSeparator.new())
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	columns.add_child(_scroll)
	steps_box.size_flags_horizontal = SIZE_EXPAND_FILL
	steps_box.add_theme_constant_override("separation", 8)
	_scroll.add_child(steps_box)
	content.add_child(HSeparator.new())
	content.add_child(UiTheme.label("[M] Mechanic      [E] Grab / select / fit      [F] Actions      [R] Operate      [T/G] Tool      [C] Crouch / crawl      [Q] Feed pin", UiTheme.DIM_TEXT_COLOR, 14))


func _line(message: String, color: Color, size_px: int = 16) -> Label:
	var label := UiTheme.label(message, color, size_px)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	return label


func show_code(value: String) -> void:
	if not _buttons.has(value):
		return
	var lane := LaneController.find(get_tree())
	var page := Pages.page(value, lane.machine(1).monitors if lane != null else null)
	var previous: Button = _buttons[code]
	previous.remove_theme_stylebox_override("normal")
	previous.remove_theme_color_override("font_color")
	code = value
	var selected: Button = _buttons[code]
	selected.add_theme_stylebox_override("normal", UiTheme.action_style(UiTheme.PLATE_DOWN, UiTheme.ACCENT))
	selected.add_theme_color_override("font_color", UiTheme.ACCENT)
	for child: Node in steps_box.get_children():
		steps_box.remove_child(child)
		child.queue_free()
	steps_box.add_child(_line("%s    %s" % [code, page.title], UiTheme.TEXT_COLOR, 24))
	steps_box.add_child(_line(page.meaning, UiTheme.DIM_TEXT_COLOR))
	if code != "PF" and Config.assistance_level == &"expert":
		var target := "both lanes" if code == "BA" else "the affected lane"
		steps_box.add_child(_line("Expert   ·   Use [R] to set %s to STOP. Switching off main power and applying lockout are optional in the simulator." % target, UiTheme.AMBER, 15))
	var index := 0
	for instruction: String in page.steps:
		index += 1
		var row := HBoxContainer.new()
		var step := UiTheme.label("%02d" % index, UiTheme.ACCENT)
		step.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		row.add_child(step)
		row.add_child(_line(instruction, UiTheme.TEXT_COLOR))
		steps_box.add_child(row)
	steps_box.add_child(HSeparator.new())
	if code != "PF":
		steps_box.add_child(_line("Restart   ·   Refit covers. If you switched off MAIN POWER, remove any lockout with [K] and restore power with [R]. Follow any restart prompts, set both stops to RUN and press SET or RESET.", UiTheme.DIM_TEXT_COLOR, 15))
	steps_box.add_child(_line("Check   ·   " + page.check, UiTheme.ACCENT))
	_scroll.scroll_vertical = 0


func open() -> void:
	if _root.has_modal():
		return
	var lane := LaneController.find(get_tree())
	var hud := _root.panel("mechanic_hud") as MechanicHud
	var number := hud.machine_number if hud != null and hud.visible else 1
	var initial := code
	_status.text = "  /  Simulator reference"
	if lane != null:
		for n: int in [number, 1, 2, 3, 4]:
			var shown := lane.displayed_code(n)
			if shown != "PF" and lane.is_case_open(n):
				shown = lane.case_code(n)
			if shown in _buttons:
				number = n
				_status.text = "  /  Lane %02d    ·    %s" % [number, shown]
				initial = shown
				break
	show_code(initial)
	show()
	_root.open_modal(self)


func close() -> void:
	hide()
	_root.close_modal(self)


func _unhandled_input(event: InputEvent) -> void:
	var toggle := event.is_action_pressed(&"repair_guide")
	if visible and (toggle or event.is_action_pressed(&"cancel")):
		close()
	elif toggle and not _root.has_modal():
		open()
	else:
		return
	get_viewport().set_input_as_handled()
