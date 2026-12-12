class_name SandboxPanel
extends Control
## Sandbox tools (modal, toggle_sandbox / F9), SPEC section 20: "edit probabilities, choose codes
## and causes, adjust conditions, trigger faults, inspect sensors". Shown only in a Sandbox
## session; in any other mode the panel shows a status line that says why and no tools.
##
## Everything goes through SandboxTools (the session's instance, GameSession.sandbox): probability
## and multiplier edits on its in-memory copy of the data, the start state, apply(seed), and fault
## generation with force_fault / inject_incident. The tools only GENERATE faults; nothing here
## repairs, clears a code or verifies anything. Each call's returned refusal is shown verbatim.
## Probabilities are gameplay values (SPEC section 8), never real failure rates.

const PROBABILITY_STEP: float = 0.0005
const MULTIPLIER_MAX: float = 100.0
const MULTIPLIER_STEP: float = 0.05
const SEED_MAX: float = 2147483647.0

var status_label: Label = null
var tools_box: VBoxContainer = null
var close_button: Button = null
## Per supported code: base probability slider, its value label, training multiplier box.
var probability_sliders: Dictionary[String, HSlider] = {}
var probability_labels: Dictionary[String, Label] = {}
var training_boxes: Dictionary[String, SpinBox] = {}
var mode_multiplier_box: SpinBox = null
var start_state_picker: OptionButton = null
var seed_box: SpinBox = null
var apply_button: Button = null
var code_picker: OptionButton = null
var cause_picker: OptionButton = null
var variant_picker: OptionButton = null
var force_button: Button = null
var inject_button: Button = null
var sensor_grid: GridContainer = null
var max_label: Label = null
## The tools in use (the session's SandboxTools, or this panel's own when the session has none).
var tools: SandboxTools = null

var _session: GameSession = null
var _return_to: Control = null
var _sensors_dirty: bool = true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -480.0
	panel.offset_top = float(UiTheme.MARGIN)
	panel.offset_bottom = -float(UiTheme.MARGIN)
	panel.offset_right = -float(UiTheme.MARGIN)
	add_child(panel)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	box.add_child(UiTheme.label("Sandbox tools", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	status_label = UiTheme.label("", UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
	status_label.name = "Status"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(status_label)
	tools_box = VBoxContainer.new()
	tools_box.name = "Tools"
	box.add_child(tools_box)
	_build_tools()
	close_button = Button.new()
	close_button.name = "Close"
	close_button.text = "Close"
	close_button.pressed.connect(back)
	box.add_child(close_button)
	visible = false
	EventBus.switch_changed.connect(_on_switch_changed)
	EventBus.machine_state_changed.connect(_on_machine_state_changed)
	EventBus.lane_reset.connect(_on_lane_reset)
	_session = GameSession.find(get_tree())
	if _session != null:
		_session.session_changed.connect(_on_session_changed)


func _exit_tree() -> void:
	if EventBus.switch_changed.is_connected(_on_switch_changed):
		EventBus.switch_changed.disconnect(_on_switch_changed)
	if EventBus.machine_state_changed.is_connected(_on_machine_state_changed):
		EventBus.machine_state_changed.disconnect(_on_machine_state_changed)
	if EventBus.lane_reset.is_connected(_on_lane_reset):
		EventBus.lane_reset.disconnect(_on_lane_reset)


func _build_tools() -> void:
	tools_box.add_child(UiTheme.label("Fault probabilities (gameplay values, not real failure rates)", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	var probability_grid: GridContainer = GridContainer.new()
	probability_grid.name = "Probabilities"
	probability_grid.columns = 4
	tools_box.add_child(probability_grid)
	for code: String in GameSession.training_codes():
		probability_grid.add_child(UiTheme.label(code))
		var slider: HSlider = HSlider.new()
		slider.name = "Probability_%s" % code
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = PROBABILITY_STEP
		slider.custom_minimum_size = Vector2(160.0, 0.0)
		slider.value_changed.connect(_on_probability_changed.bind(code))
		probability_grid.add_child(slider)
		var value_label: Label = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
		value_label.custom_minimum_size = Vector2(110.0, 0.0)
		probability_grid.add_child(value_label)
		var training: SpinBox = SpinBox.new()
		training.name = "Training_%s" % code
		training.min_value = 0.0
		training.max_value = MULTIPLIER_MAX
		training.step = MULTIPLIER_STEP
		training.prefix = "x"
		training.tooltip_text = "Training multiplier"
		training.value_changed.connect(_on_training_changed.bind(code))
		probability_grid.add_child(training)
		probability_sliders[code] = slider
		probability_labels[code] = value_label
		training_boxes[code] = training
	var mode_row: HBoxContainer = HBoxContainer.new()
	tools_box.add_child(mode_row)
	mode_row.add_child(UiTheme.label("Sandbox mode multiplier", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	mode_multiplier_box = SpinBox.new()
	mode_multiplier_box.name = "ModeMultiplier"
	mode_multiplier_box.min_value = 0.0
	mode_multiplier_box.max_value = MULTIPLIER_MAX
	mode_multiplier_box.step = MULTIPLIER_STEP
	mode_multiplier_box.value_changed.connect(_on_mode_multiplier_changed)
	mode_row.add_child(mode_multiplier_box)
	max_label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	tools_box.add_child(max_label)

	var start_row: HBoxContainer = HBoxContainer.new()
	tools_box.add_child(start_row)
	start_row.add_child(UiTheme.label("Start state", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	start_state_picker = OptionButton.new()
	start_state_picker.name = "StartState"
	start_state_picker.item_selected.connect(_on_start_state_selected)
	start_row.add_child(start_state_picker)
	start_row.add_child(UiTheme.label("Seed", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	seed_box = SpinBox.new()
	seed_box.name = "Seed"
	seed_box.min_value = 0.0
	seed_box.max_value = SEED_MAX
	seed_box.step = 1.0
	seed_box.rounded = true
	start_row.add_child(seed_box)
	apply_button = Button.new()
	apply_button.name = "Apply"
	apply_button.text = "Apply (restart lane)"
	apply_button.pressed.connect(apply_edits)
	tools_box.add_child(apply_button)

	tools_box.add_child(UiTheme.label("Generate a fault", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	var fault_row: HBoxContainer = HBoxContainer.new()
	tools_box.add_child(fault_row)
	code_picker = OptionButton.new()
	code_picker.name = "Code"
	code_picker.item_selected.connect(_on_code_selected)
	fault_row.add_child(code_picker)
	cause_picker = OptionButton.new()
	cause_picker.name = "Cause"
	cause_picker.item_selected.connect(_on_cause_selected)
	fault_row.add_child(cause_picker)
	variant_picker = OptionButton.new()
	variant_picker.name = "Variant"
	fault_row.add_child(variant_picker)
	var fault_buttons: HBoxContainer = HBoxContainer.new()
	tools_box.add_child(fault_buttons)
	force_button = Button.new()
	force_button.name = "ForceNext"
	force_button.text = "Force next"
	force_button.tooltip_text = "The next machine event raises this fault if it is eligible then."
	force_button.pressed.connect(force_next)
	fault_buttons.add_child(force_button)
	inject_button = Button.new()
	inject_button.name = "InjectNow"
	inject_button.text = "Inject now"
	inject_button.tooltip_text = "Applied now if the machine state makes it eligible."
	inject_button.pressed.connect(inject_now)
	fault_buttons.add_child(inject_button)

	tools_box.add_child(UiTheme.label("Sensor readings (what the controller sees)", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	sensor_grid = GridContainer.new()
	sensor_grid.name = "Sensors"
	sensor_grid.columns = 2
	tools_box.add_child(sensor_grid)


## Toggle key and cancel. F9 does not open the panel over another modal panel or while the player
## types a question (the assistant field is a modal then), like N and F1; over the main menu it
## does (open() steps out of the menu and back).
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_sandbox"):
		if visible:
			back()
		elif _other_modal_open():
			return
		else:
			open()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed(&"cancel"):
		back()
		get_viewport().set_input_as_handled()


func _other_modal_open() -> bool:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui == null or not ui.has_modal():
		return false
	var menu: Control = ui.panel("main_menu")
	return not (menu != null and menu.visible)


## Shows the panel (modal). Outside a Sandbox session it shows only why.
func open(return_to: Control = null) -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if return_to == null and ui != null:
		# F9 over the open main menu: the menu draws above this panel, so step out of it and come
		# back to it on Close.
		var menu: Control = ui.panel("main_menu")
		if menu != null and menu.visible and menu.has_method(&"close"):
			menu.call(&"close")
			return_to = menu
	_return_to = return_to
	visible = true
	_sync_tools()
	if ui != null:
		ui.open_modal(self)
	close_button.grab_focus()


func close() -> void:
	visible = false
	var focus: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus != null and is_ancestor_of(focus):
		focus.release_focus()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_modal(self)


## Close: back to what opened the panel (the main menu), if anything.
func back() -> void:
	var target: Control = _return_to
	_return_to = null
	close()
	if target != null and is_instance_valid(target) and target.has_method(&"open"):
		target.call(&"open")


## True when the running session is a Sandbox session.
func sandbox_session() -> bool:
	if _session == null:
		_session = GameSession.find(get_tree())
	return _session != null and _session.active and _session.mode == Config.MODE_SANDBOX


## Picks up the session's SandboxTools (a new one after every start or restore) and refills the
## controls from it.
func _sync_tools() -> void:
	if not sandbox_session():
		tools = null
		tools_box.visible = false
		var mode_title: String = "no session"
		if _session != null and _session.active:
			mode_title = str(Config.MODE_TITLES.get(_session.mode, String(_session.mode)))
		_set_status("Sandbox tools are available only in a Sandbox session (current mode: %s). Start one from the menu." % mode_title, UiTheme.WARN_COLOR)
		return
	if _session.sandbox == null:
		# GameSession builds the SandboxTools of every Sandbox session; the panel never makes its
		# own (that would edit and restart the lane behind the session's back).
		tools = null
		tools_box.visible = false
		_set_status("This Sandbox session has no sandbox tools.", UiTheme.WARN_COLOR)
		return
	tools = _session.sandbox
	tools_box.visible = true
	_set_status("Edits change an in-memory copy of the data; Apply restarts the lane with them.", UiTheme.INFO_COLOR)
	_fill_from_tools()


func _fill_from_tools() -> void:
	for code: String in probability_sliders:
		probability_sliders[code].set_value_no_signal(tools.base_probability(code))
		training_boxes[code].set_value_no_signal(tools.training_multiplier(code))
		_update_probability_label(code)
	mode_multiplier_box.set_value_no_signal(tools.mode_multiplier(Config.MODE_SANDBOX))
	_update_max_label()
	start_state_picker.clear()
	for state: StringName in tools.start_states():
		start_state_picker.add_item(String(state))
		start_state_picker.set_item_metadata(start_state_picker.item_count - 1, String(state))
		if state == tools.start_state:
			start_state_picker.select(start_state_picker.item_count - 1)
	seed_box.set_value_no_signal(float(_session.seed_value) if _session != null else float(Config.rng_seed))
	var previous_code: String = selected_code()
	code_picker.clear()
	for code: String in tools.supported_codes():
		code_picker.add_item(_code_title(code))
		code_picker.set_item_metadata(code_picker.item_count - 1, code)
		if code == previous_code:
			code_picker.select(code_picker.item_count - 1)
	_fill_causes()
	_sensors_dirty = true
	_refresh_sensors()


static func _code_title(code: String) -> String:
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if entry is Dictionary:
		var name_value: Variant = (entry as Dictionary).get("extended_code")
		if name_value is String and not (name_value as String).is_empty():
			return "%s (%s)" % [code, name_value]
	return code


func selected_code() -> String:
	return str(code_picker.get_selected_metadata()) if code_picker.selected >= 0 else ""


## The picked cause ("" lets the core's seeded RNG pick).
func selected_cause() -> String:
	return str(cause_picker.get_selected_metadata()) if cause_picker.selected >= 0 else ""


## The picked variant (-1 lets the core pick).
func selected_variant() -> int:
	return int(variant_picker.get_selected_metadata()) if variant_picker.selected >= 0 else -1


func _fill_causes() -> void:
	cause_picker.clear()
	cause_picker.add_item("Any cause (seeded)")
	cause_picker.set_item_metadata(0, "")
	if tools != null:
		for cause: String in tools.cause_ids(selected_code()):
			cause_picker.add_item(cause)
			cause_picker.set_item_metadata(cause_picker.item_count - 1, cause)
	cause_picker.select(0)
	_fill_variants()


func _fill_variants() -> void:
	variant_picker.clear()
	variant_picker.add_item("Any variant (seeded)")
	variant_picker.set_item_metadata(0, -1)
	var cause: String = selected_cause()
	if tools != null and not cause.is_empty():
		for index: int in tools.variant_count(selected_code(), cause):
			variant_picker.add_item(tools.variant_label(selected_code(), cause, index))
			variant_picker.set_item_metadata(variant_picker.item_count - 1, index)
	variant_picker.select(0)


func _on_code_selected(_index: int) -> void:
	_fill_causes()


func _on_cause_selected(_index: int) -> void:
	_fill_variants()


func _on_probability_changed(value: float, code: String) -> void:
	if tools == null:
		return
	var problem: String = tools.set_base_probability(code, value)
	if not problem.is_empty():
		probability_sliders[code].set_value_no_signal(tools.base_probability(code))
	_update_probability_label(code)
	_update_max_label()
	_show_result(problem, "%s base probability set to %s." % [code, _format(tools.base_probability(code))])


func _on_training_changed(value: float, code: String) -> void:
	if tools == null:
		return
	var problem: String = tools.set_training_multiplier(code, value)
	if not problem.is_empty():
		training_boxes[code].set_value_no_signal(tools.training_multiplier(code))
	_update_probability_label(code)
	_update_max_label()
	_show_result(problem, "%s training multiplier set to %s." % [code, _format(tools.training_multiplier(code))])


func _on_mode_multiplier_changed(value: float) -> void:
	if tools == null:
		return
	var problem: String = tools.set_mode_multiplier(Config.MODE_SANDBOX, value)
	if not problem.is_empty():
		mode_multiplier_box.set_value_no_signal(tools.mode_multiplier(Config.MODE_SANDBOX))
	for code: String in probability_sliders:
		_update_probability_label(code)
	_update_max_label()
	_show_result(problem, "Sandbox mode multiplier set to %s." % _format(tools.mode_multiplier(Config.MODE_SANDBOX)))


func _on_start_state_selected(index: int) -> void:
	if tools == null or index < 0:
		return
	var problem: String = tools.set_start_state(StringName(str(start_state_picker.get_item_metadata(index))))
	_show_result(problem, "The next applied lane starts in %s." % String(tools.start_state))


## Apply: restarts the lane on the edited data (SandboxTools.apply).
func apply_edits() -> void:
	if tools == null:
		_set_status("Sandbox tools are available only in a Sandbox session.", UiTheme.WARN_COLOR)
		return
	var problem: String = tools.apply(int(seed_box.value))
	_show_result(problem, "Applied: the lane restarted with the edited data (seed %d)." % int(seed_box.value))


## Force next: the next machine event raises the picked fault if it is eligible then.
func force_next() -> void:
	if tools == null:
		_set_status("Sandbox tools are available only in a Sandbox session.", UiTheme.WARN_COLOR)
		return
	var code: String = selected_code()
	var problem: String = tools.force_fault(code, selected_cause(), selected_variant())
	_show_result(problem, "%s is forced on the next machine event." % code)


## Inject now: the core applies the picked fault now if the machine state makes it eligible.
func inject_now() -> void:
	if tools == null:
		_set_status("Sandbox tools are available only in a Sandbox session.", UiTheme.WARN_COLOR)
		return
	var code: String = selected_code()
	var problem: String = tools.inject_incident(code, selected_cause(), selected_variant())
	_show_result(problem, "%s was injected." % code)
	_sensors_dirty = true


func _show_result(problem: String, done: String) -> void:
	if problem.is_empty():
		_set_status(done, UiTheme.OK_COLOR)
	else:
		_set_status(problem, UiTheme.WARN_COLOR)


func _set_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.add_theme_color_override(&"font_color", color)


func _update_probability_label(code: String) -> void:
	var value_label: Label = probability_labels[code]
	value_label.text = "%s (eff. %s)" % [_format(tools.base_probability(code)), _format(tools.probability_of(code))]


func _update_max_label() -> void:
	max_label.text = "Largest per-event sum over the modes: %s (must stay at or below 1)" % _format(tools.max_event_probability())


static func _format(value: float) -> String:
	return String.num(value, 4)


func _process(_delta: float) -> void:
	if visible and _sensors_dirty:
		_refresh_sensors()


func _refresh_sensors() -> void:
	_sensors_dirty = false
	for child: Node in sensor_grid.get_children():
		sensor_grid.remove_child(child)
		child.queue_free()
	if tools == null:
		return
	var readings: Dictionary = tools.sensor_readings()
	var ids: Array[String] = []
	for key: Variant in readings:
		ids.append(str(key))
	ids.sort()
	for id: String in ids:
		sensor_grid.add_child(UiTheme.label(ComponentRegistry.display_name(StringName(id)), UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
		var reading: String = str(readings.get(id, ""))
		sensor_grid.add_child(UiTheme.label(reading, UiTheme.OK_COLOR if reading == "open" else UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE))


## The rows a sensor reading table shows: [display name, reading] pairs (tests read it).
func sensor_rows() -> Array[PackedStringArray]:
	var rows: Array[PackedStringArray] = []
	var children: Array[Node] = sensor_grid.get_children()
	for index: int in range(0, children.size() - 1, 2):
		var name_label: Label = children[index] as Label
		var value_label: Label = children[index + 1] as Label
		if name_label != null and value_label != null and not name_label.is_queued_for_deletion():
			rows.append(PackedStringArray([name_label.text, value_label.text]))
	return rows


func _on_switch_changed(_component_id: StringName, _closed: bool) -> void:
	_sensors_dirty = true


func _on_machine_state_changed(_from_state: StringName, _to_state: StringName) -> void:
	_sensors_dirty = true


func _on_lane_reset() -> void:
	_sensors_dirty = true


## A new session (or a load) replaces the session's SandboxTools: pick it up while shown.
func _on_session_changed() -> void:
	if visible and (tools == null or _session == null or tools != _session.sandbox):
		_sync_tools()
