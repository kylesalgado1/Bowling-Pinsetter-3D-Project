extends VBoxContainer
## Replaces the contents of the F menu while it retains the input gate.
## Keep the machine running so a contact bounce or a stroke is observable.
const Station := preload("res://scripts/interaction/field_station.gd")
const Meter := Station.Meter
const Circuit := Station.Circuit
const Strip := preload("res://scripts/ui/meter_strip.gd")
signal back

var station: Station
var _page := "Meter"
var _body := VBoxContainer.new()
var _tabs := HBoxContainer.new()
var _branch := OptionButton.new()
var _title := UiTheme.label("", UiTheme.TEXT_COLOR, 19)
var _status := UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 14)
var _note := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var _screen: Label
var _explain: Label
var _strip: Strip
var _mode := Meter.VOLTS
var _red := Meter.SUPPLY
var _black := Meter.COMMON
var _refresh := 0.0
var _actions := {}
var _hold := false
var _inspect: Label
var _recorder := preload("res://scripts/interaction/meter_log.gd").new()
var _history: Label


func _ready() -> void:
	custom_minimum_size.x = 430
	add_theme_constant_override(&"separation", 10)
	var row := HBoxContainer.new()
	add_child(row)
	row.add_child(UiTheme.label("FIELD SERVICE", UiTheme.ACCENT, 14))
	_expand(row, _status)
	_button(row, "Back", back.emit, false)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_title)
	_branch.fit_to_longest_item = false
	_branch.item_selected.connect(_select_branch)
	add_child(_branch)
	add_child(_tabs)
	add_child(_body)
	_note.custom_minimum_size.y = 20
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_note)
	add_child(UiTheme.label("Virtual equipment only     ·     F / Esc  Close", UiTheme.DIM_TEXT_COLOR, 13))


func open(work: Station) -> void:
	station = work
	_red = Meter.SUPPLY
	_black = Meter.COMMON
	_mode = Meter.VOLTS
	_note.text = ""
	_title.text = ComponentRegistry.display_name(station.mount)
	_branch.clear()
	_clear(_tabs)
	for n: int in [station.first, station.first + 1]:
		if not work.board and n != work.number:
			continue
		if work.id == &"table.motor":
			_add_branch(n,work.id,"Table  ·  CW",false)
			_add_branch(n,work.id,"Table  ·  CCW",true)
		elif work.board:
			_add_branch(n,Circuit.TONG,"Spotting tong",false)
			_add_branch(n,Circuit.RELEASE,"Sweep release",false)
	if work.board and work.id == Circuit.TONG:
		for n: int in [station.first, station.first + 1]:
			for i: int in Circuit.HOLDER_COILS.size():
				_add_branch(n, Circuit.HOLDER_COILS[i], "Pin holder %02d" % (i + 1), false)
		for n: int in [station.first, station.first + 1]:
			_add_branch(n, Circuit.SHARK, "Shark", false)
			_add_branch(n, Circuit.LIMITER, "Stroke limiter", false)
			_add_branch(n, Circuit.DOOR, "Ball door lock", false)
	_branch.visible = _branch.item_count > 0
	if _recorder.at_mount(work):
		for i: int in _branch.item_count:
			var spec: Array = _branch.get_item_metadata(i)
			if spec == [_recorder.number, _recorder.id, _recorder.ccw]:
				_branch.select(i)
				station.select(spec[0],spec[1],spec[2])
		_red = _recorder.red
		_black = _recorder.black
	for tab: String in ["Meter","Connector","Drive","Chain","Exercise"]:
		if tab == "Chain" and work.lift() == null:
			continue
		if tab == "Drive" and (work.board or work.motor == null):
			continue
		if tab == "Exercise" and work.faults().is_empty():
			continue
		_button(_tabs, "Fuses" if work.board and tab == "Connector" else tab, _show.bind(tab)).name = tab
	show()
	_show("Meter")


func _add_branch(n: int, id: StringName, label: String, reverse: bool) -> void:
	_branch.add_item("Lane %02d    /    %s    /    %s" % [n, label, Meter.fuse_name(id,n % 2 == 0,reverse)])
	_branch.set_item_metadata(_branch.item_count - 1,[n,id,reverse])


func _select_branch(index: int) -> void:
	var spec: Array = _branch.get_item_metadata(index)
	station.select(spec[0],spec[1],spec[2])
	_show(_page)


func _show(tab: String) -> void:
	_hold = false
	_page = tab
	_note.text = ""
	_clear(_body)
	for button: Button in _tabs.get_children():
		button.theme = UiTheme.recommended_action() if String(button.name) == tab else null
		if String(button.name) == tab:
			button.grab_focus()
	if tab == "Meter":
		_meter_panel()
	else:
		_service_panel()
	_update()


func _meter_panel() -> void:
	var meter := station.meter
	meter.sample(station.lane,station.number,station.id,station.ccw)
	var lcd := PanelContainer.new()
	lcd.add_theme_stylebox_override("panel",UiTheme.action_style(UiTheme.PLATE_DOWN, UiTheme.PANEL_BORDER))
	_body.add_child(lcd)
	var display := VBoxContainer.new()
	lcd.add_child(display)
	display.add_child(UiTheme.label("VIRTUAL MULTIMETER    /    AUTO RANGE",UiTheme.DIM_TEXT_COLOR,12))
	_screen = UiTheme.label("—", UiTheme.ACCENT, 36)
	_screen.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	display.add_child(_screen)
	_strip = Strip.new()
	_strip.points = meter.names
	_body.add_child(_strip)
	var modes := HBoxContainer.new()
	_body.add_child(modes)
	for mode: int in 3:
		var option := _button(modes, ["Voltage","Resistance","Continuity"][mode], _range.bind(mode))
		option.name = "Mode%d" % mode
		option.theme = UiTheme.recommended_action() if _mode == mode else null
	var probes := HBoxContainer.new()
	_body.add_child(probes)
	for positive: bool in [true,false]:
		var side := VBoxContainer.new()
		_expand(probes, side)
		side.add_child(UiTheme.label("RED   +" if positive else "BLACK   COM",Strip.RED if positive else Strip.COM,13))
		var select := OptionButton.new()
		select.name = "Red" if positive else "Black"
		for point: String in meter.names:
			select.add_item(point)
		select.select(_red if positive else _black)
		select.item_selected.connect(_move_probe.bind(positive))
		side.add_child(select)
	_explain = _paragraph("")
	var controls := HBoxContainer.new()
	_body.add_child(controls)
	_button(controls, "Equip meter", _equip).name = "Equip"
	_button(controls, "Hold reading", _toggle_hold).name = "Hold"
	_button(controls, "Log voltage", _toggle_log).name = "Log"
	_history = _paragraph("")
	_history.add_theme_color_override("font_color", UiTheme.ACCENT)
	_history.add_theme_font_size_override("font_size", 14)


func _toggle_log() -> void:
	if _recorder.running and _recorder.matches(station):
		_recorder.running = false
		_note.text = ""
	elif station.hands.current_tool == RepairValidator.TOOL_OHMMETER and station.access().is_empty():
		_recorder.start(station, _red, _black)
		_note.text = "Close F to run a cycle. Return here to read the log."
	_update()


func _physics_process(_delta: float) -> void:
	if _recorder.running:
		_recorder.sample()


func _paragraph(message: String) -> Label:
	var line := UiTheme.label(message,UiTheme.DIM_TEXT_COLOR,15)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(line)
	return line


func _range(index: int) -> void:
	_mode = index
	_hold = false
	for i: int in 3:
		_body.find_child("Mode%d" % i,true,false).theme = UiTheme.recommended_action() if i == index else null
	_update()


func _equip() -> void:
	if not station.hands.set_tool(RepairValidator.TOOL_OHMMETER):
		_note.text = "The meter is unavailable. Check the tool bench."
	_update()


func _toggle_hold() -> void:
	if station.hands.current_tool == RepairValidator.TOOL_OHMMETER and station.access().is_empty():
		_hold = not _hold
		_update()


func _move_probe(index: int, positive: bool) -> void:
	if positive:
		_red = index
	else:
		_black = index
	_hold = false
	_update()


func _service_panel() -> void:
	var exercise := _page == "Exercise"
	if exercise:
		_paragraph("Sandbox   /   Add a fault to this branch. Existing faults stay in place.")
		_actions = station.faults()
	else:
		_inspect = _paragraph("Inspect this mounting or select a part to work on.")
		if not station.board:
			_button(_body, "Inspect mounting", _look)
		else:
			_inspect.text = "Use the two fuse test points on the meter before replacing a link."
		if _page == "Chain":
			_actions = station.lift().chain_actions()
		else:
			_actions = station.motor.workshop_actions() if _page == "Drive" else station.connector_actions()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation",8)
	grid.add_theme_constant_override("v_separation",6)
	_body.add_child(grid)
	for key: String in _actions:
		var button := _button(grid, _actions[key], _apply.bind(key))
		button.name = key
		button.add_theme_font_size_override("font_size",14)
	if exercise and not station.board:
		_button(_body, "Blind exercise   ·   Random cause on this lane", _blind)


func _look() -> void:
	_note.text = station.access()
	if not _note.text.is_empty():
		return
	if _page == "Chain":
		_inspect.text = station.lift().inspect_chain()
	elif _page == "Drive":
		var store := station.lane.machine(station.number).store
		var belt: bool = station.motor.distributor and store.get_field(&"distributor.motor_belt", &"mechanical_condition") == "loose"
		var broken: bool = station.motor.distributor and store.get_field(&"distributor.motor", &"mechanical_condition") == "broken"
		_inspect.text = station.motor.inspection(belt, broken)
	else:
		_inspect.text = station.circuit.inspect(station.id)


func _apply(action: String) -> void:
	var what: String = _actions[action]
	var reason := station.apply(action, _page == "Exercise")
	if reason.is_empty():
		_show(_page)
		if _page != "Exercise" and not station.board:
			_look()
		_note.text = "Exercise added." if _page == "Exercise" else what + "   ·   Done"
	else:
		_note.text = reason


func _blind() -> void:
	_note.text = station.access()
	if not _note.text.is_empty() or station.lane.machine(station.number).mode != Config.MODE_SANDBOX:
		return
	# Log the chosen physical action, never a code or the random draw.
	var picks := [[Circuit.RELEASE,"open_coil"],[Circuit.RELEASE,"blow"],
		[&"sweep.switch_g","misalign"],[&"sweep.switch_g","damage"],
		[Circuit.EC,"damage"],[&"distributor.motor","break_terminal"],
		[&"sweep.motor","unseat"],[&"sweep.motor","intermittent"]]
	var pick: Array = picks[RandomNumberGenerator.new().randi_range(0,picks.size()-1)]
	station.lane.machine_input(station.number,Circuit.EVENT,{"id":String(pick[0]),"action":pick[1]})
	_note.text = "Exercise added. Observe the next cycle and compare the switch trace."


func _process(delta: float) -> void:
	if not is_visible_in_tree() or station == null:
		return
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = 0.08
		_update()


func _update() -> void:
	var number := station.number
	var lane := station.lane
	_status.text = "  %02d   /   %s" % [number, str(lane.machine_state(number)).replace("_"," ").capitalize()]
	if _page != "Meter":
		return
	var equip := _body.find_child("Equip",true,false) as Button
	equip.disabled = station.hands.current_tool == RepairValidator.TOOL_OHMMETER
	equip.text = "Meter equipped" if equip.disabled else "Equip meter"
	_body.find_child("Hold", true, false).text = "Resume live" if _hold else "Hold reading"
	var log_button := _body.find_child("Log", true, false) as Button
	_history.visible = _recorder.matches(station)
	_history.text = _recorder.summary() if _history.visible else ""
	log_button.text = "Stop log" if _history.visible and _recorder.running else "Log voltage"
	log_button.disabled = not equip.disabled or _mode != Meter.VOLTS or not station.access().is_empty()
	if _hold:
		return
	_strip.red = _red
	_strip.black = _black
	_strip.queue_redraw()
	var reason := station.access()
	if not reason.is_empty() or station.hands.current_tool != RepairValidator.TOOL_OHMMETER:
		_screen.text = "— — —"
		_explain.text = reason if not reason.is_empty() else "Equip the meter, then select two probe points."
		return
	var meter := station.meter
	meter.sample(lane,number,station.id,station.ccw)
	_screen.text = meter.reading(_mode, _red, _black)
	match _screen.text:
		"LIVE":
			var target := "lane %02d" % number
			if station.id in [Circuit.AS_LEAD, Circuit.P1]:
				target = "lanes %02d and %02d" % [station.first, station.first + 1]
			_explain.text = "Set %s to STOP. The virtual meter isolates the test points for Ω and continuity." % target
		"FLOAT": _explain.text = "Floating lead. This point has no reference to either side of the supply."
		"OL": _explain.text = "Open path between the selected probes."
		_:
			if not meter.fuse.is_empty():
				_explain.text = "Source → Fuse out tests %s. Lead → Device tests the seated connection." % meter.fuse
			else:
				_explain.text = "Feed → Lead tests the wire. Lead → %s tests the plug. The last pair tests the load." % meter.names[4]
			if _mode == Meter.CONTINUITY:
				_explain.text = "CLOSED at 2 Ω or less. Use resistance to distinguish a winding from an open path."


func _expand(parent: Container, child: Control) -> void:
	child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(child)


func _button(parent: Container, label: String, callback: Callable, expand: bool = true) -> Button:
	var button := Button.new()
	button.text = label
	button.custom_minimum_size.y = 34
	button.pressed.connect(callback)
	if expand:
		_expand(parent, button)
	else:
		parent.add_child(button)
	return button


func _clear(parent: Node) -> void:
	for item: Node in parent.get_children():
		parent.remove_child(item)
		item.queue_free()
