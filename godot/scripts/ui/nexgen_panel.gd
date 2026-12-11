class_name NexgenPanel
extends PanelContainer
## The Nexgen Controller panel (toggle_nexgen, N; any role). Modal while open, so the mechanic's
## captured mouse is released to click its switches; N or Esc closes it.
##
## - The diagnostic display shows LaneController.displayed_code() exactly (blank stays blank),
##   with the code's title from the error code data; the trouble light follows
##   EventBus.trouble_light_changed / LaneController.trouble_light(); the machine state its
##   display name from data/machine_states.json.
## - Three controls, all through OperatorControls.operate (the same service the switches in the
##   world use): the STOP/RUN switch (position read back from the core), RESET (a controller reset:
##   the core decides what it does; it never repairs a mechanical fault) and the rear mechanic's
##   stop switch on the pinsetter. A refusal from OperatorControls is shown as it is.
## - Every name is the registry's display name and the caption cites the figure the registry
##   gives for the STOP/RUN switch (doc_refs). Nothing here fixes a fault or clears a code.

const ASSEMBLY: StringName = &"nexgen.assembly"
const DISPLAY: StringName = &"nexgen.diagnostic_display"
const TROUBLE_LIGHT: StringName = &"elevator.trouble_light"
const WIDTH: float = 400.0
const LCD_BACKGROUND: Color = Color(0.05, 0.12, 0.06)
const LCD_TEXT: Color = Color(0.55, 1.0, 0.55)
const LIGHT_OFF: Color = Color(0.25, 0.08, 0.08)

var lcd_label: Label = null
var code_title_label: Label = null
var trouble_light_rect: ColorRect = null
var trouble_light_label: Label = null
var state_label: Label = null
var stop_run_button: Button = null
var reset_button: Button = null
var mechanic_stop_button: Button = null
var refusal_label: Label = null
var caption_label: Label = null

var _dirty: bool = true


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0.0)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	_build()
	for bus_signal: Signal in [EventBus.display_changed, EventBus.trouble_light_changed, EventBus.machine_state_changed, EventBus.stop_run_changed, EventBus.mechanic_stop_switch_changed, EventBus.controller_reset, EventBus.lane_reset, EventBus.verification_changed]:
		_connect_dirty(bus_signal)


## Shows the panel (modal) and focuses the STOP/RUN switch.
func open() -> void:
	refusal_label.text = ""
	show()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	refresh()
	stop_run_button.grab_focus()


func close() -> void:
	var ui: UiRoot = UiRoot.find(get_tree()) if is_inside_tree() else null
	if ui != null:
		ui.close_modal(self)
	hide()


## The three control buttons, in panel order.
func buttons() -> Array[Button]:
	return [stop_run_button, reset_button, mechanic_stop_button]


## True while the panel shows the trouble light on.
func shows_trouble_light() -> bool:
	return trouble_light_rect.color == UiTheme.FAULT_COLOR


func refresh() -> void:
	_dirty = false
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	var code: String = lane.displayed_code()
	lcd_label.text = code
	code_title_label.text = MechanicUiText.code_title(code)
	var light: bool = lane.trouble_light()
	trouble_light_rect.color = UiTheme.FAULT_COLOR if light else LIGHT_OFF
	trouble_light_label.text = "%s: %s" % [ComponentRegistry.display_name(TROUBLE_LIGHT), "ON" if light else "off"]
	state_label.text = "Machine: %s" % MechanicUiText.state_name(lane.machine_state())
	var controls: OperatorControls = OperatorControls.find(get_tree())
	var at_run: bool = controls != null and controls.stop_run_at_run()
	var rear_on: bool = controls != null and controls.mechanic_stop_switch_on()
	stop_run_button.text = "%s: %s" % [ComponentRegistry.display_name(OperatorControls.STOP_RUN), "RUN" if at_run else "STOP"]
	reset_button.text = ComponentRegistry.display_name(OperatorControls.RESET)
	mechanic_stop_button.text = "%s (on the %s): %s" % [ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP), _rear_switch_location(), "ON" if rear_on else "OFF"]


func _process(_delta: float) -> void:
	if _dirty and visible:
		refresh()


func _operate(component_id: StringName) -> void:
	var controls: OperatorControls = OperatorControls.find(get_tree())
	var refusal: String = "no operator controls in this scene" if controls == null else controls.operate(component_id)
	refusal_label.text = refusal
	refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.is_action_pressed(&"toggle_nexgen"):
		if visible:
			close()
			get_viewport().set_input_as_handled()
			return
		var ui: UiRoot = UiRoot.find(get_tree())
		if ui != null and ui.has_modal():
			return
		open()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed(&"cancel"):
		close()
		get_viewport().set_input_as_handled()


func _mark_dirty() -> void:
	_dirty = true


func _connect_dirty(source: Signal) -> void:
	var count: int = 0
	for info: Dictionary in source.get_object().get_signal_list():
		if StringName(str(info.get("name", ""))) == source.get_name():
			count = (info.get("args", []) as Array).size()
	source.connect(_mark_dirty.unbind(count) if count > 0 else _mark_dirty)


func _build() -> void:
	var box: VBoxContainer = VBoxContainer.new()
	box.name = "Box"
	add_child(box)
	box.add_child(UiTheme.label(ComponentRegistry.display_name(ASSEMBLY), UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	box.add_child(UiTheme.label(ComponentRegistry.display_name(DISPLAY), UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	var lcd: PanelContainer = PanelContainer.new()
	lcd.name = "Lcd"
	var lcd_box: StyleBoxFlat = UiTheme.panel_box()
	lcd_box.bg_color = LCD_BACKGROUND
	lcd.add_theme_stylebox_override(&"panel", lcd_box)
	lcd.custom_minimum_size = Vector2(0.0, 56.0)
	box.add_child(lcd)
	lcd_label = UiTheme.label("", LCD_TEXT, 32)
	lcd_label.name = "Code"
	lcd_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lcd_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lcd.add_child(lcd_label)
	code_title_label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	code_title_label.name = "CodeTitle"
	code_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(code_title_label)
	var light_row: HBoxContainer = HBoxContainer.new()
	light_row.name = "TroubleLight"
	box.add_child(light_row)
	trouble_light_rect = ColorRect.new()
	trouble_light_rect.custom_minimum_size = Vector2(18.0, 18.0)
	trouble_light_rect.color = LIGHT_OFF
	trouble_light_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	light_row.add_child(trouble_light_rect)
	trouble_light_label = UiTheme.label("", UiTheme.TEXT_COLOR)
	light_row.add_child(trouble_light_label)
	state_label = UiTheme.label("", UiTheme.TEXT_COLOR)
	state_label.name = "MachineState"
	box.add_child(state_label)
	box.add_child(HSeparator.new())
	stop_run_button = _button("StopRun", OperatorControls.STOP_RUN)
	box.add_child(stop_run_button)
	reset_button = _button("Reset", OperatorControls.RESET)
	box.add_child(reset_button)
	mechanic_stop_button = _button("MechanicStop", OperatorControls.MECHANIC_STOP)
	box.add_child(mechanic_stop_button)
	refusal_label = UiTheme.label("", UiTheme.FAULT_COLOR)
	refusal_label.name = "Refusal"
	refusal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(refusal_label)
	caption_label = UiTheme.label(_caption(), UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	caption_label.name = "Caption"
	caption_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(caption_label)
	box.add_child(UiTheme.label("N or Esc: close", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))


func _button(button_name: String, component_id: StringName) -> Button:
	var button: Button = Button.new()
	button.name = button_name
	button.text = ComponentRegistry.display_name(component_id)
	button.focus_mode = Control.FOCUS_ALL
	button.pressed.connect(_operate.bind(component_id))
	return button


## Where the rear mechanic's stop switch sits: the display name of its registry parent.
func _rear_switch_location() -> String:
	var parent: Variant = ComponentRegistry.entry(OperatorControls.MECHANIC_STOP).get("parent_id")
	return ComponentRegistry.display_name(StringName(str(parent))) if parent != null else "pinsetter"


## The controls' names and the figure the registry cites for the STOP/RUN switch.
func _caption() -> String:
	var names: PackedStringArray = PackedStringArray()
	for id: StringName in [OperatorControls.STOP_RUN, OperatorControls.RESET, DISPLAY]:
		names.append(ComponentRegistry.display_name(id))
	var text: String = "%s: %s" % [ComponentRegistry.display_name(ASSEMBLY), ", ".join(names)]
	var figure: Dictionary = MechanicUiText.figure_reference(OperatorControls.STOP_RUN)
	if not figure.is_empty():
		text += " (%s)" % MechanicUiText.citation(figure)
	return text
