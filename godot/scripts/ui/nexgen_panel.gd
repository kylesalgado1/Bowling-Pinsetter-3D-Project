class_name NexgenPanel
extends PanelContainer
## The Nexgen Controller panel (toggle_nexgen, N; any role). Modal while open, so the mechanic's
## captured mouse is released to click its switches; N or Esc closes it.
##
## - The diagnostic display shows LaneController.displayed_code() exactly (blank stays blank),
##   with the code's title from the error code data; the trouble light follows
##   EventBus.trouble_light_changed / LaneController.trouble_light(); the machine state its
##   display name from data/machine_states.json.
## - STOP/RUN, SET, RESET and the rear stop switch all use the same
##   OperatorControls service as the physical buttons. The panel operates
##   lane 01. The other lanes have their own controls on the cabinets.
## - Without Nexgen power (the GS-X Safety Power Controller's contactors off) the display is dark;
##   "PF" (power failure) is explained by the power_failure state's name (data/machine_states.json,
##   bb_om_47_902005_gbr p.46), never as an error code.
## - The GS-X lane pair (Figure 6-1 shows LEFT LANE and RIGHT LANE controls on one controller): the
##   partner lane's (lane 2) display, trouble light, machine state and STOP/RUN position are shown
##   read-only. Its STOP/RUN switch is operated on lane 2's Nexgen box in the world
##   (OperatorControls.PARTNER_STOP_RUN). Both start keys label a retry
##   with its fault code while the controller accepts a restart.
## - Controls use registry names. The caption cites the figure the registry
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
var set_button: Button = null
var reset_button: Button = null
var mechanic_stop_button: Button = null
var refusal_label: Label = null
var caption_label: Label = null
## The partner lane (read-only, see the header).
var partner_label: Label = null

var effect_label: Label
var _pointed: StringName = OperatorControls.STOP_RUN
var _dirty: bool = true
var _retry_pulse: Tween
var _ba_status := ""
var _cue_theme := UiTheme.recommended_action()


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0.0)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	_build()
	EventBus.verification_changed.connect(_on_verification)
	EventBus.component_state_changed.connect(_on_component_changed)
	for bus_signal: Signal in [EventBus.display_changed, EventBus.trouble_light_changed, EventBus.machine_state_changed, EventBus.stop_run_changed, EventBus.mechanic_stop_switch_changed, EventBus.controller_reset, EventBus.lane_reset, EventBus.verification_changed, EventBus.nexgen_power_changed, EventBus.partner_machine_state_changed, EventBus.partner_display_changed, EventBus.partner_trouble_light_changed, EventBus.lane_input]:
		_connect_dirty(bus_signal)


## Show the panel and focus the suggested control when service is complete.
func open() -> void:
	refusal_label.text = ""
	refusal_label.hide()
	_pointed = OperatorControls.STOP_RUN
	show()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	refresh()
	if not _focus_recommendation():
		stop_run_button.grab_focus()


func close() -> void:
	var ui: UiRoot = UiRoot.find(get_tree()) if is_inside_tree() else null
	if ui != null:
		ui.close_modal(self)
	hide()


## The control buttons in panel order.
func buttons() -> Array[Button]:
	return [stop_run_button, set_button, reset_button, mechanic_stop_button]


## True while the panel shows the trouble light on.
func shows_trouble_light() -> bool:
	return trouble_light_rect.color == UiTheme.FAULT_COLOR


func refresh() -> void:
	_dirty = false
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	var code: String = lane.displayed_code()
	var powered: bool = lane.nexgen_powered()
	lcd_label.text = code if powered else ""
	code_title_label.text = MechanicUiText.display_title(code, lane.machine(1).monitors.load_ms) if powered else "No power to the Nexgen box (%s)" % ComponentRegistry.display_name(&"safety_controller.assembly")
	code_title_label.visible = not code_title_label.text.is_empty()
	var light: bool = lane.trouble_light()
	trouble_light_rect.color = UiTheme.FAULT_COLOR if light else LIGHT_OFF
	trouble_light_label.text = "%s: %s" % [ComponentRegistry.display_name(TROUBLE_LIGHT), "ON" if light else "off"]
	state_label.text = "Machine: %s" % MechanicUiText.machine_status(lane, 1)
	var controls: OperatorControls = OperatorControls.find(get_tree())
	var at_run: bool = controls != null and controls.stop_run_at_run()
	var rear_on: bool = controls != null and controls.mechanic_stop_switch_on()
	stop_run_button.text = "%s: %s" % [ComponentRegistry.display_name(OperatorControls.STOP_RUN), "RUN" if at_run else "STOP"]
	var waiting := lane.can_request_restart(1)
	_ba_status = MechanicUiText.ba_pair_status(lane, 1)
	var retry := MechanicUiText.retry_code(lane, 1)
	var start_effect := "Retry %s" % retry if not retry.is_empty() else "Restart"
	if not MechanicUiText.ba_reset_wait(lane, 1).is_empty():
		start_effect = "BA latched"
	var can_set := lane.accepts_rack_request(1)
	var set_effect := "Last leave" if can_set else "Unavailable"
	var reset_effect := "Full rack" if can_set else "Display"
	set_button.text = ComponentRegistry.display_name(OperatorControls.SET_PINS) + "  ·  " + (start_effect if waiting else set_effect)
	reset_button.text = ComponentRegistry.display_name(OperatorControls.RESET) + "  ·  " + (start_effect if waiting else reset_effect)
	mechanic_stop_button.text = "%s    ·    %s" % [ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP), "ON (RUN)" if rear_on else "OFF (STOP)"]
	_restart_cues(lane, powered, at_run, rear_on, waiting)
	_describe(_pointed)
	partner_label.text = MechanicHud.partner_text(lane) + "\nLane 2's STOP/RUN switch is on lane 2's Nexgen box."


## Only point to a restart after service. Both start keys remain available
## for manual retries even without a recommendation.
func _restart_cues(lane: LaneController, powered: bool, front: bool, rear: bool, waiting: bool) -> void:
	var next: Array[Button] = []
	if Config.assistance_level == &"beginner" and powered and lane.is_case_open() and lane.verification_status() == DiagnosticEngine.STATUS_PENDING:
		var remaining := preload("res://scripts/highlighting/fault_locator.gd").targets(lane, 1)
		if remaining.is_empty() and not (lane.case_code() == "BA" and lane.machine_pair(1).link.latched):
			if not rear:
				next.append(mechanic_stop_button)
			elif not front or MechanicUiText.needs_pf_acknowledgement(lane, 1):
				next.append(stop_run_button)
			elif waiting:
				next.assign([set_button, reset_button])
	for button: Button in buttons():
		button.theme = _cue_theme if button in next else null


func _focus_recommendation() -> bool:
	for button: Button in buttons():
		if button.theme == _cue_theme:
			button.grab_focus()
			return true
	return false


func _process(_delta: float) -> void:
	if not visible:
		return
	if _dirty or (not _ba_status.is_empty() and _ba_status != MechanicUiText.ba_pair_status(LaneController.find(get_tree()), 1)):
		refresh()


func _operate(component_id: StringName) -> void:
	var controls: OperatorControls = OperatorControls.find(get_tree())
	var refusal: String = "no operator controls in this scene" if controls == null else controls.operate(component_id)
	refusal_label.text = refusal
	refusal_label.visible = not refusal.is_empty()
	refresh()
	if refusal.is_empty():
		_focus_recommendation()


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


## Physical switches can release a few frames after the player lifts a pin.
func _on_component_changed(id: StringName, field: StringName, _value: Variant) -> void:
	if field == ComponentStore.FIELD_SENSOR_STATE and MechanicUiText.affects_retry_hint(id):
		_mark_dirty()


## Give each failed press visible feedback even if the LCD code is unchanged.
func _on_verification(_code: String, status: StringName) -> void:
	if not visible or status != DiagnosticEngine.STATUS_FAILED:
		return
	if _retry_pulse != null:
		_retry_pulse.kill()
	_retry_pulse = create_tween()
	_retry_pulse.tween_property(lcd_label, "modulate:a", 1.0, 0.25).from(0.25)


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
	var lcd_box: InkBox = UiTheme.panel_box()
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
	var keys := HBoxContainer.new()
	box.add_child(keys)
	set_button = _button("Set", OperatorControls.SET_PINS)
	reset_button = _button("Reset", OperatorControls.RESET)
	for key: Button in [set_button, reset_button]:
		key.size_flags_horizontal = SIZE_EXPAND_FILL
		keys.add_child(key)
	mechanic_stop_button = _button("MechanicStop", OperatorControls.MECHANIC_STOP)
	box.add_child(mechanic_stop_button)
	effect_label = UiTheme.label("", UiTheme.ACCENT, UiTheme.SMALL_FONT_SIZE)
	effect_label.name = "Effect"
	effect_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	effect_label.custom_minimum_size.y = 44.0
	box.add_child(effect_label)
	partner_label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	partner_label.name = "PartnerLane"
	partner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(partner_label)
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
	button.mouse_entered.connect(_describe.bind(component_id))
	button.focus_entered.connect(_describe.bind(component_id))
	button.pressed.connect(_operate.bind(component_id))
	return button


## The same next action and effect as the label at the machine, for mouse and pad.
func _describe(component_id: StringName) -> void:
	_pointed = component_id
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or effect_label == null:
		return
	var hint: Dictionary = MechanicUiText.control_hint(_pointed, lane)
	effect_label.text = "%s    ·    %s" % [hint["action"], hint["effect"]]


## The controls' names and the figure the registry cites for the STOP/RUN switch.
func _caption() -> String:
	var names: PackedStringArray = PackedStringArray()
	for id: StringName in [OperatorControls.STOP_RUN, OperatorControls.SET_PINS, OperatorControls.RESET, DISPLAY]:
		names.append(ComponentRegistry.display_name(id))
	var text: String = "%s: %s" % [ComponentRegistry.display_name(ASSEMBLY), ", ".join(names)]
	var figure: Dictionary = MechanicUiText.figure_reference(OperatorControls.STOP_RUN)
	if not figure.is_empty():
		text += " (%s)" % MechanicUiText.citation(figure)
	return text
