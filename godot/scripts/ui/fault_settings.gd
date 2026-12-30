class_name FaultSettings
extends Control
## The profile editor owns only unsaved drafts. GameSession applies a saved
## profile at the mode boundary. The journal reads actual controller events.
const TRIGGERS := {
	"guard": "Sweep drop", "detect": "Detection", "sweep": "Sweep travel",
	"set": "Table stroke", "lift": "Table lift", "elevator": "Elevator",
	"shark": "Shark feed", "accelerator": "Ball return", "load": "Station feed",
	"diagnostic": "Detector test", "interrupted": "Mid-cycle STOP",
}
const PAGE_SIZE := 10
const MUTED := UiTheme.DIM_TEXT_COLOR
const TEAL := UiTheme.ACCENT
const NAVY := UiTheme.INK_COLOR

var draft: Dictionary = {}
var scope := "01"
var profile_picker := OptionButton.new()
var fixed_seed := CheckBox.new()
var auto_cycle := CheckBox.new()
var seed_box := SpinBox.new()
var cooldown_box := SpinBox.new()
var wear_box := SpinBox.new()
var _wear_row := HBoxContainer.new()
var rates: Dictionary[String, SpinBox] = {}
var switches: Dictionary[String, CheckBox] = {}
var save_button: Button
var start_practice_button: Button
var _practice_note := UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 14)
var _menu: MainMenu
var cycle_button: Button
var detector_button: Button
var history_list := VBoxContainer.new()
var status_label := UiTheme.label("", MUTED, 14)

var _session: GameSession
var _drafts: Array[Dictionary] = []
var _tabs: Dictionary[String, Button] = {}
var _editor := HBoxContainer.new()
var _footer := HBoxContainer.new()
var _rows := VBoxContainer.new()
var _rates_scroll := ScrollContainer.new()
var _live := UiTheme.label("", TEAL, 14)
var _info := UiTheme.label("", MUTED, 14)
var _practice := HBoxContainer.new()
var _journal := VBoxContainer.new()
var _history_button: Button
var _history_scroll := ScrollContainer.new()
var _history_page := 0
var _history_hash := 0
var _history_poll := 0.0
var show_open_causes := CheckBox.new()
var _page_note := UiTheme.label("", MUTED, 14)
var _previous: Button
var _next: Button


func _ready() -> void:
	hide()
	mouse_filter = MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(UiTheme.INK_COLOR, 0.86)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(shade)
	var frame := PanelContainer.new()
	var panel := UiTheme.panel_box()
	panel.bg_color = UiTheme.CELL_COLOR
	panel.set_content_margin_all(20)
	frame.add_theme_stylebox_override(&"panel", panel)
	add_child(frame)
	frame.set_anchors_and_offsets_preset(PRESET_CENTER)
	resized.connect(_resize_frame.bind(frame))
	_resize_frame(frame)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override(&"separation", 12)
	frame.add_child(layout)
	var header := HBoxContainer.new()
	layout.add_child(header)
	header.add_child(UiTheme.label("Fault probabilities", UiTheme.TEXT_COLOR, 26))
	_live.size_flags_horizontal = SIZE_EXPAND_FILL
	_live.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_child(_live)
	_history_button = _button(header, "Diagnostic history", show_history)
	_button(header, "Close   Esc", close)
	layout.add_child(HSeparator.new())
	_editor.size_flags_vertical = SIZE_EXPAND_FILL
	_editor.add_theme_constant_override(&"separation", 20)
	layout.add_child(_editor)
	_build_profile()
	_build_rates()
	_build_history()
	layout.add_child(_journal)
	layout.add_child(HSeparator.new())
	layout.add_child(_footer)
	status_label.size_flags_horizontal = SIZE_EXPAND_FILL
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.add_child(status_label)
	_button(_footer, "Reset profile", reset_profile).tooltip_text = "Restore the preset for all four lanes and both pairs. Save to apply."
	save_button = _button(_footer, "Save profile", apply)
	save_button.custom_minimum_size = Vector2(164, 40)
	save_button.add_theme_stylebox_override(&"normal", UiTheme.action_style(TEAL, TEAL))
	save_button.add_theme_stylebox_override(&"hover", UiTheme.action_style(Color("fffaf0"), TEAL))
	save_button.add_theme_stylebox_override(&"pressed", UiTheme.action_style(UiTheme.DIM_TEXT_COLOR, TEAL))
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		save_button.add_theme_color_override(state, NAVY)


func _resize_frame(frame: PanelContainer) -> void:
	var extent := (size - Vector2(72, 48)).min(Vector2(1440, 920))
	frame.offset_left = -extent.x * 0.5
	frame.offset_right = extent.x * 0.5
	frame.offset_top = -extent.y * 0.5
	frame.offset_bottom = extent.y * 0.5


func _build_profile() -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 304
	panel.add_theme_stylebox_override(&"panel", UiTheme.panel_box())
	_editor.add_child(panel)
	var side := VBoxContainer.new()
	side.add_theme_constant_override(&"separation", 8)
	panel.add_child(side)
	side.add_child(UiTheme.label("SIMULATION PROFILE", TEAL, 13))
	for title: String in FaultProfiles.NAMES:
		profile_picker.add_item(title)
	profile_picker.item_selected.connect(select_profile)
	side.add_child(profile_picker)
	_note(side, "Applies only in Sandbox and Bowling Center Operations.")
	side.add_child(HSeparator.new())
	var cooldown := HBoxContainer.new()
	side.add_child(cooldown)
	_column(cooldown, "Cooldown", 0, UiTheme.TEXT_COLOR, 16)
	_number(cooldown_box, 3600, 1, "s", 108)
	cooldown.add_child(cooldown_box)
	cooldown_box.value_changed.connect(func(v: float) -> void:
		draft.cooldown = int(v)
		_changed())
	side.add_child(_wear_row)
	_column(_wear_row, "Drive wear", 0, UiTheme.TEXT_COLOR, 16)
	_number(wear_box, 100, 1, "%", 108)
	wear_box.tooltip_text = "Starting wear on the table and sweep. At 100% the drive binds. Use F9 to service a seized drive."
	_wear_row.add_child(wear_box)
	wear_box.value_changed.connect(func(v: float) -> void:
		if not draft.has("wear_percent"):
			draft.wear_percent = {}
		draft.wear_percent[scope] = v
		_changed())
	cooldown_box.tooltip_text = "Minimum interval per fault and machine."
	var seed_row := HBoxContainer.new()
	side.add_child(seed_row)
	fixed_seed.text = "Fixed seed"
	fixed_seed.size_flags_horizontal = SIZE_EXPAND_FILL
	seed_row.add_child(fixed_seed)
	_number(seed_box, FaultProfiles.MAX_SEED, 1, "", 152)
	seed_row.add_child(seed_box)
	fixed_seed.toggled.connect(func(on: bool) -> void:
		draft.fixed_seed = on
		seed_box.editable = on
		_changed())
	seed_box.value_changed.connect(func(v: float) -> void:
		draft.seed = int(v)
		_changed())
	_note(side, "Replay the same service events in a new session with the same seed and settings.")
	side.add_child(HSeparator.new())
	auto_cycle.text = "Automatic practice cycles"
	auto_cycle.toggled.connect(func(on: bool) -> void:
		draft.auto_cycle = on
		_changed())
	side.add_child(auto_cycle)
	_note(side, "Lane 01 runs automatically for mechanics before scoring. Bowlers trigger it by throwing.")
	var spacer := Control.new()
	spacer.size_flags_vertical = SIZE_EXPAND_FILL
	side.add_child(spacer)
	_note(side, "These fictional failure rates set the difficulty of the simulation.", UiTheme.DIM_TEXT_COLOR)


func _build_rates() -> void:
	var body := VBoxContainer.new()
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 10)
	_editor.add_child(body)
	var tabs := HBoxContainer.new()
	body.add_child(tabs)
	for key: String in FaultProfiles.SCOPES:
		var tab := _button(tabs, ("Pair " if key.contains("/") else "Lane ") + key, select_scope.bind(key))
		tab.size_flags_horizontal = SIZE_EXPAND_FILL
		tab.custom_minimum_size.y = 38
		tab.toggle_mode = true
		tab.add_theme_color_override(&"font_pressed_color", TEAL)
		tab.add_theme_color_override(&"font_hover_pressed_color", TEAL)
		tab.add_theme_stylebox_override(&"pressed", UiTheme.action_style(UiTheme.PLATE_DOWN, TEAL))
		_tabs[key] = tab
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_info)
	var columns := HBoxContainer.new()
	body.add_child(columns)
	_column(columns, "  ON", 40)
	_column(columns, "CODE", 50)
	_column(columns, "PHYSICAL CONDITION", 0)
	_column(columns, "OPPORTUNITY", 128)
	_column(columns, "CHANCE PER EVENT", 244)
	_scroll(_rates_scroll, _rows, body)
	_rows.add_theme_constant_override(&"separation", 3)
	body.add_child(_practice)
	start_practice_button = _button(_practice, "Start practice", _start_practice)
	start_practice_button.add_theme_color_override(&"font_color", TEAL)
	cycle_button = _button(_practice, "Practice cycle", _run.bind(false))
	detector_button = _button(_practice, "Detector test", _run.bind(true))
	_practice_note.size_flags_horizontal = SIZE_EXPAND_FILL
	_practice_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_practice.add_child(_practice_note)


func _build_history() -> void:
	_journal.size_flags_vertical = SIZE_EXPAND_FILL
	var controls := HBoxContainer.new()
	_journal.add_child(controls)
	controls.add_child(UiTheme.label("Diagnostic history", TEAL, 20))
	_page_note.size_flags_horizontal = SIZE_EXPAND_FILL
	controls.add_child(_page_note)
	show_open_causes.text = "Show unresolved causes"
	show_open_causes.toggled.connect(func(_on: bool) -> void: _page(0))
	controls.add_child(show_open_causes)
	_previous = _button(controls, "Newer", _page.bind(-1))
	_next = _button(controls, "Older", _page.bind(1))
	_button(controls, "Refresh", _page.bind(0))
	_note(_journal, "Live session history, newest first. A controller code appears only after detection.")
	_scroll(_history_scroll, history_list, _journal)


func _unhandled_input(event: InputEvent) -> void:
	if visible:
		if event.is_action_pressed(&"toggle_fault_settings") or event.is_action_pressed(&"cancel") or event.is_action_pressed(&"pause_menu"):
			close()
		elif not event is InputEventKey and not event is InputEventJoypadButton:
			return
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"toggle_fault_settings"):
		var ui := UiRoot.find(get_tree())
		if ui != null and (not ui.has_modal() or ui.panel("main_menu").visible):
			open()
			get_viewport().set_input_as_handled()


func open() -> void:
	_session = GameSession.find(get_tree())
	if _session == null or visible:
		return
	_menu = UiRoot.find(get_tree()).panel("main_menu") as MainMenu
	_drafts = _session.profiles.profiles.duplicate(true)
	_editor.show()
	_footer.show()
	_journal.hide()
	show_open_causes.set_pressed_no_signal(Config.reveal_root_cause)
	_history_button.text = "Diagnostic history"
	var index := maxi(0, _session.profiles.selected)
	if not _session.active_profile.is_empty():
		# A loaded session can have different settings from the last saved
		# preferences. Opening the panel must show the current live values.
		index = int(_session.active_profile.index)
		_drafts[index] = _session.active_profile.duplicate(true)
	select_profile(index)
	if not _session.profiles.warning.is_empty():
		_status(_session.profiles.warning, UiTheme.WARN_COLOR)
	show()
	UiRoot.find(get_tree()).open_modal(self)
	profile_picker.grab_focus()


func close() -> void:
	hide()
	UiRoot.find(get_tree()).close_modal(self)


func select_profile(index: int) -> void:
	profile_picker.select(index)
	draft = _drafts[index]
	fixed_seed.set_pressed_no_signal(draft.fixed_seed)
	auto_cycle.set_pressed_no_signal(draft.auto_cycle)
	seed_box.set_value_no_signal(draft.seed)
	seed_box.editable = draft.fixed_seed
	cooldown_box.set_value_no_signal(draft.cooldown)
	select_scope(scope)
	if _session.profiles.selected == index:
		_status(_saved_status())
	else:
		_status("Save the selected profile to use it. Closing discards unsaved edits.")
	if draft != _session.profiles.profiles[index]:
		_changed()


func reset_profile() -> void:
	var index := int(draft.index)
	_drafts[index] = FaultProfiles.factory(index)
	select_profile(index)
	_status("Preset restored for all lanes and pairs. Save to apply the reset.", UiTheme.WARN_COLOR)


func apply() -> String:
	var problem := _session.save_profile(draft.duplicate(true))
	if not problem.is_empty():
		_status(problem, UiTheme.WARN_COLOR)
		return problem
	if _menu != null:
		_menu.refresh_mode_note()
	_refresh_live()
	_status(_saved_status(), TEAL)
	return ""


func _saved_status() -> String:
	if _menu != null and _menu.visible and _menu.selected_mode() == Config.MODE_MECHANIC_TRAINING:
		return "Fault rates saved. Return to the menu to start or save Mechanic Training."
	if not _can_apply():
		if _menu != null and _menu.at_title():
			return "Saved. Use Start practice to run a cycle with these rates."
		return "Saved. Choose Center Operations or Sandbox from the main menu to use these rates."
	if not draft.auto_cycle:
		return "Automatic cycles are off. Cycle a lane, use SET or bowl to operate the machine."
	return "Profile active. Automatic practice runs on available lanes."


func _can_apply() -> bool:
	return _session.active and _session.mode in FaultProfiles.MODES


func _refresh_live() -> void:
	if not _session.active_profile.is_empty():
		_live.text = "Active   %s   /   Seed %d" % [FaultProfiles.NAMES[int(_session.active_profile.index)], _session.probability_seed]
	else:
		if _session.mode == Config.MODE_FREE_BOWLING:
			_live.text = "Free Bowling   /   Faults off"
		elif _can_apply():
			_live.text = "Save to activate this profile"
		else:
			_live.text = "This mode uses its own scenario"
	save_button.text = "Save and apply" if _can_apply() else "Save profile"
	var launch := _menu != null and _menu.at_title()
	var in_session := _can_apply() and not _session.active_profile.is_empty() and not scope.contains("/")
	_practice.visible = launch or in_session
	start_practice_button.visible = launch
	cycle_button.visible = not launch
	detector_button.visible = not launch
	if launch:
		var mode := "Sandbox" if _menu.selected_mode() == Config.MODE_SANDBOX else "Center Operations"
		_practice_note.text = "Starts %s as mechanic. A detector-only profile runs a 50–59 test." % mode
	else:
		_practice_note.text = MechanicUiText.timing_note(_session.manual_timing)
	_refresh_scope()
	cycle_button.text = "Cycle lane %s" % scope
	detector_button.text = "Test 50–59"


func _selected_saved() -> bool:
	var index := int(draft.index)
	return _session.profiles.selected == index and draft == _session.profiles.profiles[index]


func _practice_lane() -> int:
	# The even machine feeds a spare into the selected pair. The player’s
	# lane 01 ball remains available for a scored delivery.
	return int(scope.get_slice("/", 1)) if scope.contains("/") else int(scope)


func _refresh_scope() -> void:
	var count := 0
	for entry: Dictionary in draft.rows[scope].values():
		if entry.enabled and entry.percent > 0:
			count += 1
	var hint := "A ball jam only triggers BA if the accelerator overheats. An AS cable fault stops both lanes." if scope.contains("/") else "100% applies at the next matching machine event."
	_info.text = "%d of %d enabled on %s.  %s" % [count, draft.rows[scope].size(), scope, hint]
	var action := "Start practice" if _selected_saved() else "Save and start practice"
	start_practice_button.text = "%s  ·  %02d" % [action, _practice_lane()]


func _start_practice() -> void:
	if _menu == null or not _menu.at_title():
		return
	if not _selected_saved() and not apply().is_empty():
		return
	var problem := _menu.start_practice(_practice_lane())
	if not problem.is_empty():
		_refresh_live()
		_status(problem, UiTheme.WARN_COLOR)
		return
	close()


func _run(test: bool) -> void:
	var problem := _session.detector_test(int(scope)) if test else _session.service_cycle(int(scope))
	if not problem.is_empty():
		_status(problem, UiTheme.WARN_COLOR)
	elif test:
		var sim := LaneController.find(get_tree()).machine(int(scope))
		if sim.state() == &"machine_cycling_diagnostics" and sim.monitors.detector_ms > 0:
			_status("Lane %s is waiting up to %d seconds for detector confirmation." % [scope, sim.monitors.detector_ms / 1000], UiTheme.AMBER)
		else:
			_status("Detector test on lane %s finished. Check the display, return both switches to RUN and press SET or RESET." % scope, UiTheme.AMBER)
	else:
		_status("Unscored practice cycle requested on lane %s using the active profile." % scope, TEAL)


func select_scope(key: String) -> void:
	scope = key
	_wear_row.visible = not scope.contains("/")
	wear_box.set_value_no_signal(float(draft.get("wear_percent", {}).get(scope, 0.0)))
	for tab: String in _tabs:
		_tabs[tab].set_pressed_no_signal(tab == key)
	_refresh_live()
	rates.clear()
	switches.clear()
	_clear(_rows)
	for code: String in FaultProfiles.codes(scope):
		_rate_row(code, draft.rows[scope][code])
	_rates_scroll.scroll_vertical = 0


func _rate_row(code: String, entry: Dictionary) -> void:
	var row := HBoxContainer.new()
	_rows.add_child(row)
	var toggle := CheckBox.new()
	switches[code] = toggle
	toggle.custom_minimum_size.x = 40
	toggle.tooltip_text = "Enable %s and keep its stored percentage when switched off." % ("ball jams" if code == "JAM" else code)
	if NexgenCycle.is_interruption(code):
		toggle.tooltip_text += " Stop a moving guard, sweep or table. Return both switches to RUN, then press SET or RESET."
	toggle.button_pressed = entry.enabled
	row.add_child(toggle)
	_column(row, "—" if code == "JAM" else code, 50, TEAL, 16)
	var condition := _column(row, MachineProbabilities.label_for(code), 0, UiTheme.TEXT_COLOR, 15)
	condition.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_column(row, TRIGGERS[MachineProbabilities.opportunity_for(code)], 128)
	var slider := HSlider.new()
	slider.custom_minimum_size.x = 108
	slider.scrollable = false
	slider.step = 0.01
	slider.value = entry.percent
	row.add_child(slider)
	var rate := SpinBox.new()
	_number(rate, 100, 0.01, "%", 114)
	rates[code] = rate
	rate.value = entry.percent
	row.add_child(rate)
	slider.share(rate)
	toggle.toggled.connect(func(on: bool) -> void:
		entry.enabled = on
		_changed())
	rate.value_changed.connect(func(v: float) -> void:
		entry.percent = v
		if v > 0.0:
			toggle.button_pressed = true
		_changed())


func show_history() -> void:
	if _journal.visible:
		_journal.hide()
		_editor.show()
		_footer.show()
		_history_button.text = "Diagnostic history"
		return
	_editor.hide()
	_footer.hide()
	_journal.show()
	_history_button.text = "Edit probabilities"
	_page(0)


## The journal can stay open through a trial, a watchdog deadline and a
## repair. Observe evidence only. This timer never advances the simulation.
func _process(delta: float) -> void:
	if not _journal.is_visible_in_tree():
		return
	_history_poll -= delta
	if _history_poll <= 0.0:
		_history_poll = 0.25
		_page(0, true)


func _page(offset: int, live: bool = false) -> void:
	var controller := LaneController.find(get_tree())
	var rows: Array[Dictionary] = controller.probability_history() if controller != null else []
	var expert := Config.assistance_level == AssistanceFilter.LEVEL_EXPERT
	show_open_causes.visible = not expert
	if expert:
		# A hidden draw is not a controller event. Keep it out of counts,
		# pagination and rows until the controller actually detects it.
		show_open_causes.set_pressed_no_signal(false)
		rows = rows.filter(func(row: Dictionary) -> bool: return row.resolved or not str(row.detected_code).is_empty())
	var fingerprint := hash([rows, expert])
	if live and fingerprint == _history_hash:
		return
	_history_hash = fingerprint
	var scroll := _history_scroll.scroll_vertical if live else 0
	var pages := maxi(1, ceili(float(rows.size()) / PAGE_SIZE))
	_history_page = clampi(_history_page + offset, 0, pages - 1) if offset != 0 or live else 0
	_previous.disabled = _history_page == 0
	_next.disabled = _history_page == pages - 1
	_page_note.text = "   %d events    /    Page %d of %d" % [rows.size(), _history_page + 1, pages]
	_clear(history_list)
	if rows.is_empty():
		_note(history_list, "No profile faults detected in this session." if expert else "No profile faults have occurred in this session.")
	var start := _history_page * PAGE_SIZE
	for index: int in range(start, mini(start + PAGE_SIZE, rows.size())):
		_history_item(rows[index])
	_history_scroll.scroll_vertical = scroll


func _history_item(record: Dictionary) -> void:
	var card := PanelContainer.new()
	history_list.add_child(card)
	var stack := VBoxContainer.new()
	card.add_child(stack)
	var row := HBoxContainer.new()
	stack.add_child(row)
	var number := int(record.number)
	var concealed: bool = Config.assistance_level == AssistanceFilter.LEVEL_EXPERT and not record.resolved
	var where := "Pair %02d/%02d" % [number, number + 1] if record.shared else "Lane %02d" % number
	if not concealed and record.has("feed_lane"):
		where = "Lane %02d" % int(record.feed_lane)
	_column(row, where, 108, TEAL, 16)
	# Unique rates and the trial timestamp can identify a cause by themselves.
	if not concealed:
		_column(row, "%.1f s" % (float(record.clock_ms) / 1000), 100)
		_column(row, "%.2f%%" % (float(record.probability) * 100), 91)
	var reveal: bool = record.resolved or (not concealed and show_open_causes.button_pressed)
	_column(row, record.condition if reveal else "Awaiting investigation", 0, UiTheme.TEXT_COLOR, 16)
	var code := "No code" if str(record.detected_code).is_empty() else "Code %s" % record.detected_code
	_column(row, code, 100, UiTheme.TEXT_COLOR, 16)
	_column(row, "Resolved" if record.resolved else "Open", 90, TEAL if record.resolved else UiTheme.AMBER, 16)
	var when := "No alarm recorded"
	if record.detected_ms >= 0:
		when = "Detected at %.2f s" % (float(record.detected_ms) / 1000.0)
	if record.resolved:
		when += "     /     Verified at %.2f s" % (float(record.resolved_ms) / 1000.0)
	if reveal:
		_note(stack, "%s     /     %s     /     %s     /     %s" % [TRIGGERS[record.opportunity], record.component_id, record.sensor_id, record.sensor_state])
	_note(stack, when)


func _changed() -> void:
	_refresh_scope()
	_status("Unsaved changes to %s. Closing discards unsaved edits." % FaultProfiles.NAMES[int(draft.index)], UiTheme.WARN_COLOR)


func _status(message: String, color: Color = MUTED) -> void:
	status_label.text = message
	status_label.add_theme_color_override(&"font_color", color)


static func _scroll(view: ScrollContainer, content: VBoxContainer, parent: Control) -> void:
	view.follow_focus = true
	view.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	view.size_flags_vertical = SIZE_EXPAND_FILL
	parent.add_child(view)
	content.size_flags_horizontal = SIZE_EXPAND_FILL
	view.add_child(content)


static func _clear(container: Control) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()


static func _number(field: SpinBox, limit: float, step: float, suffix: String, width: float) -> void:
	field.max_value = limit
	field.step = step
	field.suffix = suffix
	field.custom_minimum_size.x = width


static func _button(parent: Control, title: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)
	return button


static func _column(parent: Control, text: String, width: int, color: Color = MUTED, font_size: int = 14) -> Label:
	var label := UiTheme.label(text, color, font_size)
	if width == 0:
		label.size_flags_horizontal = SIZE_EXPAND_FILL
	else:
		label.custom_minimum_size.x = width
	parent.add_child(label)
	return label


static func _note(parent: Control, text: String, color: Color = MUTED) -> void:
	var label := _column(parent, text, 0, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
