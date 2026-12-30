extends Control
## Edits the next shot only. Reconditioning is explicit so changing spin
## never silently puts fresh oil back under a worn ball track.

var rotation_box := SpinBox.new()
var tilt_box := SpinBox.new()
var revs_box := SpinBox.new()
var pattern := OptionButton.new()
var cover := OptionButton.new()
var apply_button := Button.new()
var _dress := CheckBox.new()
var _bowler: Bowler
var _notice := UiTheme.label("", UiTheme.TEXT_COLOR, 14)


func _ready() -> void:
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(UiTheme.INK_COLOR, 0.4)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(shade)
	var container := CenterContainer.new()
	container.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(container)
	var box := PanelContainer.new()
	container.add_child(box)
	var stack := VBoxContainer.new()
	stack.custom_minimum_size.x = 424
	stack.add_theme_constant_override(&"separation", 10)
	box.add_child(stack)
	var header := HBoxContainer.new()
	stack.add_child(header)
	var title := UiTheme.label("LANE 01     /     SHOT SETUP", UiTheme.ACCENT, 14)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)
	header.add_child(UiTheme.label("F4", UiTheme.ACCENT, 14))
	stack.add_child(UiTheme.label("Ball release", UiTheme.TEXT_COLOR, 23))
	_field(stack, "Revolution rate", revs_box, 0, Bowler.REV_RATE_MAX_RPM, "rpm")
	_field(stack, "Axis rotation", rotation_box, -Bowler.AXIS_ROTATION_LIMIT_DEG, Bowler.AXIS_ROTATION_LIMIT_DEG, "°")
	_field(stack, "Axis tilt", tilt_box, -Bowler.AXIS_TILT_LIMIT_DEG, Bowler.AXIS_TILT_LIMIT_DEG, "°")
	stack.add_child(UiTheme.label("Zero rotation rolls forward. Change the sign to reverse hook.", UiTheme.DIM_TEXT_COLOR, 14))
	stack.add_child(HSeparator.new())
	_row(stack, "Ball cover", cover)
	for finish: String in BowlingBall.COVERS:
		cover.add_item(finish)
	_row(stack, "Oil pattern", pattern)
	for i: int in BowlingBall.OIL_PATTERNS.size():
		pattern.add_item("%s  ·  %.0f ft" % [BowlingBall.OIL_PATTERNS[i], BowlingBall.OIL_LENGTHS[i] / 0.3048])
	_dress.text = "Reapply fresh oil"
	stack.add_child(_dress)
	pattern.item_selected.connect(_oil_choice)
	stack.add_child(_notice)
	var row := HBoxContainer.new()
	stack.add_child(row)
	var cancel := Button.new()
	cancel.text = "Cancel    Esc"
	cancel.pressed.connect(close)
	row.add_child(cancel)
	apply_button.text = "Apply to next shot"
	apply_button.size_flags_horizontal = SIZE_EXPAND_FILL
	apply_button.add_theme_color_override(&"font_color", UiTheme.ACCENT)
	apply_button.pressed.connect(_apply)
	row.add_child(apply_button)


func _field(stack: VBoxContainer, title: String, box: SpinBox, low: float, high: float, unit: String) -> void:
	_row(stack, title, box)
	box.min_value = low
	box.max_value = high
	box.suffix = unit
	box.step = 1


func _row(stack: VBoxContainer, title: String, field: Control) -> void:
	var row := HBoxContainer.new()
	stack.add_child(row)
	var label := UiTheme.label(title)
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(label)
	field.custom_minimum_size.x = 180
	row.add_child(field)


func _oil_choice(which: int) -> void:
	_dress.disabled = which != _bowler.ball.oil_pattern
	_dress.button_pressed = _dress.disabled
	_notice.text = "Changing the pattern lays down fresh oil." if _dress.disabled else "Leave unchecked to preserve the existing ball tracks."


func open() -> void:
	var floor_view := get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	if floor_view == null or floor_view.bowler == null:
		return
	_bowler = floor_view.bowler
	rotation_box.value = _bowler.axis_rotation_deg()
	tilt_box.value = _bowler.axis_tilt_deg
	revs_box.value = _bowler.rev_rate_rpm
	cover.select(_bowler.ball.cover)
	pattern.select(_bowler.ball.oil_pattern)
	_oil_choice(pattern.selected)
	show()
	UiRoot.find(get_tree()).open_modal(self)
	apply_button.grab_focus()


func _apply() -> void:
	if _bowler.delivering or not _bowler.ball_return.on_rack:
		_notice.text = "Wait for the ball to reach the rack."
		return
	if _dress.button_pressed or pattern.selected != _bowler.ball.oil_pattern:
		_bowler.ball.set_oil_pattern(pattern.selected)
	_bowler.ball.set_cover(cover.selected)
	_bowler.set_rev_rate(revs_box.value)
	_bowler.set_axis_rotation(rotation_box.value)
	_bowler.set_axis_tilt(tilt_box.value)
	close()


func close() -> void:
	UiRoot.find(get_tree()).close_modal(self)
	hide()


func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed(&"shot_setup") or event.is_action_pressed(&"cancel") or event.is_action_pressed(&"pause_menu")):
		close()
	elif not visible and event.is_action_pressed(&"shot_setup") and not UiRoot.find(get_tree()).has_modal():
		open()
	else:
		return
	get_viewport().set_input_as_handled()
