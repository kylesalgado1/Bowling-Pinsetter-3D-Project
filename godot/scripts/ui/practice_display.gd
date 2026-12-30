extends PanelContainer
## A repeater for the four powered Nexgen displays in probability sessions.
## Never reveal a pending condition, a hidden cause or an old history entry.
var _ui: UiRoot
var _session: GameSession
var _lane: LaneController
var _title: Label
var _codes: Array[Label] = []
var _next_refresh := 0.0


func _ready() -> void:
	hide()
	_ui = UiRoot.find(get_tree())
	_session = GameSession.find(get_tree())
	_lane = LaneController.find(get_tree())
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_TOP_RIGHT, PRESET_MODE_MINSIZE, UiTheme.MARGIN)
	grow_horizontal = GROW_DIRECTION_BEGIN
	var layout := VBoxContainer.new()
	layout.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override(&"separation", 3)
	add_child(layout)
	_title = UiTheme.label("", UiTheme.ACCENT, UiTheme.SMALL_FONT_SIZE)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layout.add_child(_title)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.mouse_filter = MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override(&"h_separation", 7)
	grid.add_theme_constant_override(&"v_separation", 0)
	layout.add_child(grid)
	for number: int in range(1, 5):
		var caption := UiTheme.label("LANE %02d" % number, UiTheme.DIM_TEXT_COLOR, 12)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grid.add_child(caption)
	for number: int in range(1, 5):
		var value := UiTheme.label("", UiTheme.FAULT_COLOR, 24)
		value.name = "Lane%02d" % number
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grid.add_child(value)
		_codes.append(value)


func _process(delta: float) -> void:
	if _session == null or _lane == null or _session.active_profile.is_empty() or _ui.has_modal():
		hide()
		return
	var mechanic := _ui.panel("mechanic_hud") as MechanicHud
	var inspector := _ui.panel("physics_inspector")
	if (mechanic != null and mechanic.details_open()) or (inspector != null and inspector.visible):
		hide()
		return
	_next_refresh -= delta
	if visible and _next_refresh > 0:
		return
	_next_refresh = 0.1
	var alarm := false
	for i: int in _codes.size():
		var state := _lane.lane_view(i % 2, 1 if i < 2 else 3)
		var code: String = state.displayed_code if state.nexgen_powered else ""
		var text := code if not code.is_empty() else ("–" if state.nexgen_powered else "OFF")
		alarm = alarm or not code.is_empty()
		if text == _codes[i].text:
			continue
		_codes[i].text = text
		_codes[i].add_theme_color_override(&"font_color", UiTheme.DIM_TEXT_COLOR if code.is_empty() else UiTheme.FAULT_COLOR)
		if not code.is_empty():
			print("Nexgen display | Lane %02d | Code %s" % [i + 1, code])
	_title.text = "NEXGEN   /   ERROR CODES" if alarm else "PRACTICE   /   NO CODES"
	show()
