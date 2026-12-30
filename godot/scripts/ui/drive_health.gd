extends PanelContainer
## F9 work on one motor. The simulated machine keeps running while this
## panel is open. Live readings must leave unapplied environment edits alone.

const MUTED := UiTheme.DIM_TEXT_COLOR
const TEAL := UiTheme.ACCENT
const HEAT_HINT := "Estimated winding heat as a percentage of the simulated trip threshold."
const WEAR_HINT := "Mechanical wear accumulates under load. Higher wear rates speed up drive and contact wear."
const CONTACT_HINT := "Starts and current wear the electrical contacts. At 100% the feed opens."

var airflow := SpinBox.new()
var aging := OptionButton.new()
var apply := Button.new()
var mechanical := Button.new()
var electrical := Button.new()
var circuits := UiTheme.label("", MUTED, 14)
var feedback := UiTheme.label("", TEAL, 14)
var _state := UiTheme.label("", TEAL, 15)
var _readings := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var _hint := UiTheme.label("", MUTED, 14)
var _heat := ProgressBar.new()
var _wear := ProgressBar.new()
var _contacts := ProgressBar.new()
var _heat_label := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var _wear_label := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var _contacts_label := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var _stress := UiTheme.label("", MUTED, 14)
var _meters := HBoxContainer.new()
var _conditions := HBoxContainer.new()
var _number: OptionButton
var _motor: OptionButton
var _controller: LaneController
var _refresh_in := 0.0


func setup(number: OptionButton, motor: OptionButton) -> void:
	_number = number
	_motor = motor
	_controller = LaneController.find(get_tree())
	var style := UiTheme.panel_box()
	style.bg_color = UiTheme.CELL_COLOR
	style.border_color = UiTheme.PANEL_BORDER
	add_theme_stylebox_override(&"panel", style)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override(&"separation", 8)
	add_child(stack)
	var header := HBoxContainer.new()
	stack.add_child(header)
	header.add_child(UiTheme.label("Drive health", TEAL, 16))
	_number.size_flags_vertical = SIZE_SHRINK_CENTER
	_motor.size_flags_vertical = SIZE_SHRINK_CENTER
	header.add_child(_number)
	header.add_child(_motor)
	_state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_state.size_flags_horizontal = SIZE_EXPAND_FILL
	_state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.add_child(_state)
	var supply := HBoxContainer.new()
	stack.add_child(supply)
	circuits.size_flags_horizontal = SIZE_EXPAND_FILL
	supply.add_child(circuits)
	supply.add_child(_readings)
	_stress.tooltip_text = "Estimated stress on each table fuse. At 100% that direction loses power."
	stack.add_child(_stress)
	_meters.add_theme_constant_override(&"separation", 14)
	stack.add_child(_meters)
	_add_meter(_meters, _heat, _heat_label, HEAT_HINT)
	_add_meter(_meters, _wear, _wear_label, WEAR_HINT)
	_add_meter(_meters, _contacts, _contacts_label, CONTACT_HINT)
	stack.add_child(_conditions)
	_conditions.add_child(UiTheme.label("Airflow", MUTED, 14))
	airflow.min_value = 0
	airflow.max_value = 100
	# SpinBox defers the edit by a frame. Update can be clicked sooner.
	airflow.get_line_edit().focus_exited.connect(airflow.apply)
	airflow.suffix = "%"
	airflow.tooltip_text = "100% is normal airflow. Reducing ventilation slows cooling."
	airflow.custom_minimum_size.x = 96
	_conditions.add_child(airflow)
	_conditions.add_child(UiTheme.label("Wear rate", MUTED, 14))
	for factor: int in [1, 100, 1000]:
		aging.add_item("%d×" % factor, factor)
	aging.tooltip_text = WEAR_HINT
	_conditions.add_child(aging)
	apply.text = "Update"
	apply.size_flags_horizontal = SIZE_EXPAND_FILL
	apply.tooltip_text = "Change airflow and wear rate for this motor without restarting the lane."
	apply.pressed.connect(_act.bind(&"environment"))
	_conditions.add_child(apply)
	var service := HBoxContainer.new()
	stack.add_child(service)
	mechanical.pressed.connect(_act.bind(&"mechanical"))
	electrical.pressed.connect(_act.bind(&"electrical"))
	for button: Button in [mechanical, electrical]:
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		service.add_child(button)
	for label: Label in [_hint, feedback]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		stack.add_child(label)
	feedback.hide()
	hide()


func _add_meter(row: HBoxContainer, bar: ProgressBar, caption: Label, hint: String) -> void:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 3)
	column.size_flags_horizontal = SIZE_EXPAND_FILL
	column.tooltip_text = hint
	row.add_child(column)
	column.add_child(caption)
	bar.show_percentage = false
	bar.step = 0.01
	bar.custom_minimum_size.y = 6
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	for key: StringName in [&"background", &"fill"]:
		var style := InkBox.new()
		style.bg_color = UiTheme.PLATE_COLOR if key == &"background" else TEAL
		bar.add_theme_stylebox_override(key, style)
	column.add_child(bar)


func _update_meter(bar: ProgressBar, caption: Label, title: String, fraction: float) -> void:
	bar.value = fraction * 100.0
	caption.text = "%s  %.1f%%" % [title, bar.value]
	var fill := bar.get_theme_stylebox(&"fill") as InkBox
	fill.bg_color = UiTheme.AMBER if fraction >= 0.8 else TEAL


func sync(sandbox: bool, center: bool) -> void:
	visible = (sandbox or center) and _controller != null
	_conditions.visible = sandbox
	feedback.hide()
	if visible:
		var local := Config.assistance_level == AssistanceFilter.LEVEL_EXPERT
		mechanical.text = "Mechanical service help" if local else "Service drive"
		electrical.text = "Electrical testing help" if local else "Repair circuit"
		mechanical.tooltip_text = "Where to inspect the drive." if local else "Service mechanical wear on the selected drive."
		electrical.tooltip_text = "Where to use the meter." if local else "Repair a single failed feed or fuse on the selected motor."
		_read(true)


func _act(part: StringName) -> void:
	if not is_visible_in_tree():
		return
	var number := _number.get_selected_id()
	var motor: StringName = _motor.get_selected_metadata()
	var problem: String
	if part == &"environment":
		if not _conditions.visible:
			return
		if airflow.get_line_edit().has_focus():
			airflow.apply()
		problem = _controller.configure_drive_environment(number, motor, int(airflow.value), aging.get_selected_id())
	elif Config.assistance_level == AssistanceFilter.LEVEL_EXPERT:
		# Never use a remote repair attempt to probe the hidden condition.
		var tab := "Drive" if part == &"mechanical" else "Meter"
		feedback.text = "Set lane %02d to STOP. Select the motor with [E], then open [F] → Field service → %s." % [number, tab]
		feedback.add_theme_color_override(&"font_color", TEAL)
		feedback.show()
		return
	else:
		problem = _controller.service_drive_condition(number, motor, part)
	_read(part == &"environment")
	feedback.show()
	feedback.add_theme_color_override(&"font_color", TEAL if problem.is_empty() else UiTheme.AMBER)
	if not problem.is_empty():
		feedback.text = problem
	elif part == &"environment":
		feedback.text = "Updated airflow and wear rate."
	else:
		feedback.text = "Drive serviced." if part == &"mechanical" else "Circuit repaired."


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_refresh_in -= delta
	if _refresh_in <= 0.0:
		_read(false)


func _read(load_edits: bool) -> void:
	_refresh_in = 0.1
	var condition := _controller.drive_condition(_number.get_selected_id(), _motor.get_selected_metadata())
	if condition.is_empty():
		hide()
		return
	if load_edits:
		airflow.set_value_no_signal(condition.airflow)
		aging.select(aging.get_item_index(condition.aging))
	circuits.text = condition.circuits
	_meters.visible = Config.assistance_level != AssistanceFilter.LEVEL_EXPERT
	_stress.visible = _meters.visible and _motor.get_selected_metadata() == NexgenCycle.TABLE
	if not _meters.visible:
		_state.text = "Expert"
		_state.add_theme_color_override(&"font_color", TEAL)
		_readings.text = ""
		_stress.text = ""
		_hint.text = "Use the machine controls and switch history to check operation. Inspect and test parts at the machine."
		return
	_state.text = condition.status
	_state.add_theme_color_override(&"font_color", UiTheme.AMBER if condition.warning else TEAL)
	if _stress.visible:
		_stress.text = "Est. fuse stress    CW %.1f%%    CCW %.1f%%" % [condition.fuse_cw * 100.0, condition.fuse_ccw * 100.0]
	var seconds := floori(condition.hours * 3600.0)
	_readings.text = "Est. %.1f A     Run %d h %02d m %02d s" % [condition.current_a, seconds / 3600, (seconds / 60) % 60, seconds % 60]
	_update_meter(_heat, _heat_label, "Motor heat", condition.heat)
	_update_meter(_wear, _wear_label, "Drive wear", condition.wear)
	_update_meter(_contacts, _contacts_label, "Contact wear", condition.contact_wear)
	_hint.text = condition.service
	if _hint.text.is_empty():
		_hint.text = "Heat and wear are estimates. At 100% heat, the motor trips."
