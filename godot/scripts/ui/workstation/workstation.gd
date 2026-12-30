class_name Workstation
extends Control
## The monitoring and maintenance workstation: ten numbered instruments, one for each number key.
##
## The rail on the right edge is laid out like a score sheet turned on its side. Each of its ten cells
## has a corner box with its key, a word and a live mark. Cell 9 is the assistant's own tab.
## A number shows or hides its instrument, [-] makes the last one smaller and [=] larger. The dock
## left of the rail holds what is open; when it runs out of room the oldest panel folds to its plate.
## A sheet is modal: the cursor is free, the bowler and the mechanic hold still, the machines go on.
##
## [,] and [.] choose the lane the lane instruments read. Until then they follow the mechanic.
## The workstation shows visible facts from LaneController and TelemetryRecorder. It has no control
## that changes a machine.

const CELL: float = 44.0
const GAP: float = 2.0
const EDGE: float = 8.0
const ASK_KEY: int = 9
const FILE: String = "user://workstation.cfg"
const PANELS: Array[String] = ["house", "lane", "drives", "faults", "switches", "history", "cycle", "speed", "", "setup"]
const WORDS: Array[String] = ["HOUSE", "LANE", "DRIVES", "FAULTS", "SWITCH", "LOG", "CYCLE", "SPEED", "ASK", "SET-UP"]

var lane: LaneController = null
var hall: BowlingLane = null
var recorder: TelemetryRecorder = null
var graphics: GraphicsSettings = null
## Instruments by key (1 to 8 and 0).
var panels: Dictionary[int, StationPanel] = {}
## The lane chosen with [,] and [.], or 0 to follow the mechanic.
var chosen_lane: int = 0
var _open: Array[StationPanel] = []
var _rail: Control = null
var _shade: ColorRect = null
var _sheet_from: int = StationPanel.PANEL
var _folded_by_assistant: Array[StationPanel] = []
var _talking: bool = false
var _rail_age: float = 0.0
var _assistant: AssistantPanel = null
var _hover: int = -1


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	lane = LaneController.find(get_tree())
	hall = get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	recorder = TelemetryRecorder.find(get_tree())
	graphics = GraphicsSettings.find(get_tree())
	_shade = ColorRect.new()
	_shade.name = "Shade"
	_shade.color = Color(UiTheme.INK_COLOR, 0.6)
	_shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_shade.hide()
	add_child(_shade)
	for i: int in PANELS.size():
		if PANELS[i].is_empty():
			continue
		var key: int = (i + 1) % 10
		var panel: StationPanel = (load("res://scripts/ui/workstation/%s_panel.gd" % PANELS[i]) as Script).new() as StationPanel
		panel.name = PANELS[i].to_pascal_case()
		panel.key = key
		panel.station = self
		add_child(panel)
		panel.size_asked.connect(set_size_of)
		panels[key] = panel
	_rail = Control.new()
	_rail.name = "Rail"
	_rail.mouse_filter = MOUSE_FILTER_IGNORE
	_rail.draw.connect(_draw_rail)
	add_child(_rail)
	for i: int in PANELS.size():
		if i + 1 != ASK_KEY:
			_rail.add_child(_cell_button(i))
	resized.connect(_place)
	_place.call_deferred()


## An invisible button over each cell. The rail draws the cell itself.
func _cell_button(index: int) -> Button:
	var key: int = (index + 1) % 10
	var button: Button = Button.new()
	button.name = "Key%d" % key
	button.focus_mode = Control.FOCUS_NONE
	button.position = Vector2(0.0, index * (CELL + GAP))
	button.size = Vector2(CELL, CELL)
	button.tooltip_text = "%s  [%d]" % [panels[key].title, key]
	for style: StringName in [&"normal", &"hover", &"pressed", &"disabled", &"hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	button.pressed.connect(toggle.bind(key))
	button.mouse_entered.connect(func() -> void: _hover = index; _rail.queue_redraw())
	button.mouse_exited.connect(func() -> void: _hover = -1; _rail.queue_redraw())
	return button


## Height of the whole rail, and where the assistant's cell sits in it.
static func rail_height() -> float:
	return 10.0 * CELL + 9.0 * GAP


static func cell_offset(key: int) -> float:
	return ((key + 9) % 10) * (CELL + GAP)


## The lane the lane instruments read.
func number() -> int:
	if chosen_lane > 0:
		return chosen_lane
	var ui: UiRoot = UiRoot.find(get_tree())
	var hud: MechanicHud = ui.panel("mechanic_hud") as MechanicHud if ui != null else null
	return hud.machine_number if hud != null and hud.visible else 1


func status_of(which: int) -> StringName:
	return MachineStatus.of(MachineStatus.facts(lane, which, hall.cycles[which - 1].waiting_holders()))


func toggle(key: int) -> void:
	if key == ASK_KEY:
		if _assistant != null:
			_assistant.toggle()
		return
	var panel: StationPanel = panels[key]
	if panel.shown != StationPanel.HIDDEN:
		set_size_of(panel, StationPanel.HIDDEN)
	else:
		set_size_of(panel, StationPanel.SHEET if panel.open_height <= 0.0 else StationPanel.PANEL)


## Moves a panel to a size. Only one sheet is up at a time.
func set_size_of(panel: StationPanel, wanted: int) -> void:
	var before: int = panel.shown
	wanted = clampi(wanted, StationPanel.HIDDEN, StationPanel.SHEET)
	# Set-up needs the cursor, so it has no size between hidden and the sheet.
	if panel.open_height <= 0.0 and wanted != StationPanel.SHEET:
		wanted = StationPanel.HIDDEN
	if wanted == before:
		return
	# What was open before the conversation waits as a plate. What is opened during it stays open.
	_fold_for_assistant()
	if wanted == StationPanel.SHEET:
		var up: StationPanel = sheet()
		if up != null:
			_leave_sheet(up, _sheet_from)
		_sheet_from = before
	panel.apply_size(wanted)
	_open.erase(panel)
	if wanted != StationPanel.HIDDEN:
		_open.append(panel)
	else:
		panel.put_first("")
	_modal(sheet() != null)
	_place()


func _leave_sheet(panel: StationPanel, to: int) -> void:
	panel.apply_size(to if panel.open_height > 0.0 else StationPanel.HIDDEN)
	if panel.shown == StationPanel.HIDDEN:
		_open.erase(panel)


## The panel that is up as a sheet, or null.
func sheet() -> StationPanel:
	for panel: StationPanel in _open:
		if panel.shown == StationPanel.SHEET:
			return panel
	return null


## The panel [-] and [=] act on: the one opened or resized last.
func active() -> StationPanel:
	return _open[-1] if not _open.is_empty() else null


## UiRoot.close_all calls this. The sheet goes back to the size it had.
func close() -> void:
	var up: StationPanel = sheet()
	if up != null:
		_leave_sheet(up, _sheet_from)
	_modal(false)
	_place()


func hide_all() -> void:
	close()
	for panel: StationPanel in _open.duplicate():
		set_size_of(panel, StationPanel.HIDDEN)


func _modal(on: bool) -> void:
	_shade.visible = on
	# The assistant's tab stands on the rail but belongs to its own panel, above the shade.
	if _assistant != null:
		_assistant.tab_button.modulate = Color(0.45, 0.45, 0.45) if on else Color.WHITE
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui == null:
		return
	if on:
		move_child(_shade, get_child_count() - 1)
		move_child(sheet(), get_child_count() - 1)
		ui.open_modal(self)
	else:
		ui.close_modal(self)


func wants_cancel() -> bool:
	return sheet() != null


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or not event.is_pressed() or lane == null:
		return
	var up: StationPanel = sheet()
	var ui: UiRoot = UiRoot.find(get_tree())
	if up == null and ui != null and ui.has_modal():
		return
	if up != null and event.is_action_pressed(&"cancel"):
		close()
	elif event.is_action_pressed(&"panel_smaller"):
		if active() != null:
			set_size_of(active(), active().shown - 1)
	elif event.is_action_pressed(&"panel_larger"):
		if active() != null:
			set_size_of(active(), active().shown + 1)
	elif event.is_action_pressed(&"panel_lane_back"):
		_step_lane(-1)
	elif event.is_action_pressed(&"panel_lane_next"):
		_step_lane(1)
	else:
		for key: int in 10:
			if event.is_action_pressed(StringName("panel_%d" % key)):
				if up != null and key != up.key and key != ASK_KEY:
					set_size_of(panels[key], StationPanel.SHEET)
				elif up != null:
					close()
				else:
					toggle(key)
				get_viewport().set_input_as_handled()
				return
		return
	get_viewport().set_input_as_handled()


## Lanes 1 to 4, then back to following the mechanic (0).
func _step_lane(by: int) -> void:
	choose_lane(posmod(chosen_lane + by, 5))


## What an instrument shows first: a contact for the switches, "stops" for the log, "" for nothing special.
func put_first(panel: StationPanel, what: String) -> void:
	panel.put_first(what)
	_place()


## The lane the instruments read and the assistant is asked about. 0 follows the mechanic.
func choose_lane(which: int) -> void:
	chosen_lane = clampi(which, 0, 4)
	for panel: StationPanel in _open:
		panel.queue_redraw()


func _process(delta: float) -> void:
	if _assistant == null:
		var ui: UiRoot = UiRoot.find(get_tree())
		_assistant = ui.panel("assistant_panel") as AssistantPanel if ui != null else null
	_rail_age += delta
	if _rail_age < 0.25:
		return
	_rail_age = 0.0
	_rail.queue_redraw()
	if not _open.is_empty():
		_place()


## The lowest edge of the older panels that stand in the dock's column.
func _dock_top(left: float, right: float) -> float:
	var top: float = float(UiTheme.MARGIN)
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui == null:
		return top
	for pair: Array in [["bowling_hud", "Top"], ["mechanic_hud", "Assistance"], ["mechanic_hud", "MachineStatus"], ["challenge_hud", "Panel"]]:
		var owner_panel: Control = ui.panel(str(pair[0]))
		var box: Control = owner_panel.get_node_or_null(str(pair[1])) as Control if owner_panel != null else null
		if box == null or not box.is_visible_in_tree():
			continue
		var area: Rect2 = box.get_global_rect()
		if area.position.x < right and area.end.x > left and area.position.y < size.y * 0.4:
			top = maxf(top, area.end.y + 8.0)
	return top


func _place() -> void:
	if _rail == null:
		return
	_rail.position = Vector2(size.x - EDGE - CELL, (size.y - rail_height()) * 0.5)
	_rail.size = Vector2(CELL, rail_height())
	_fold_for_assistant()
	var right: float = size.x - EDGE * 2.0 - CELL - (_assistant.body_width + EDGE if _talking else 0.0)
	var top: float = _dock_top(right - StationPanel.WIDTH, right)
	var room: float = size.y - UiTheme.MARGIN - top
	var docked: Array[StationPanel] = []
	for panel: StationPanel in _open:
		if panel.shown == StationPanel.SHEET:
			var box: Vector2 = Vector2(minf(1120.0, size.x - 2.0 * (CELL + EDGE * 3.0)), minf(640.0, size.y - 32.0))
			panel.size = box
			panel.position = ((size - box) * 0.5).round()
		else:
			docked.append(panel)
	# Newest at the bottom. The oldest open panels give way first.
	for panel: StationPanel in docked:
		if _stack(docked) <= room:
			break
		if panel.shown == StationPanel.PANEL and panel != docked[-1]:
			panel.apply_size(StationPanel.PLATE)
	var y: float = top
	for panel: StationPanel in docked:
		panel.size = Vector2(StationPanel.WIDTH, panel.dock_height())
		panel.position = Vector2(right - StationPanel.WIDTH, y).round()
		y += panel.size.y + 6.0


static func _stack(docked: Array[StationPanel]) -> float:
	var total: float = -6.0
	for panel: StationPanel in docked:
		total += panel.dock_height() + 6.0
	return total


## The conversation takes the dock's place, so open panels wait as plates until it closes.
func _fold_for_assistant() -> void:
	var talking: bool = _assistant != null and _assistant.is_expanded()
	if talking == _talking:
		return
	_talking = talking
	if talking:
		for panel: StationPanel in _open:
			if panel.shown == StationPanel.PANEL:
				panel.apply_size(StationPanel.PLATE)
				_folded_by_assistant.append(panel)
		return
	for panel: StationPanel in _folded_by_assistant:
		if panel.shown == StationPanel.PLATE:
			panel.apply_size(StationPanel.PANEL)
	_folded_by_assistant.clear()


func _draw_rail() -> void:
	for i: int in PANELS.size():
		var key: int = (i + 1) % 10
		if key == ASK_KEY:
			continue
		var panel: StationPanel = panels[key]
		draw_cell(_rail, Vector2(0.0, i * (CELL + GAP)), key, WORDS[i], panel.rail_status(), panel.rail_text(), panel.shown != StationPanel.HIDDEN, _hover == i)


## A rail cell: the key in its corner box, the live mark beside it and the word below. An open
## instrument's cell is the bone plate.
static func draw_cell(on: Control, at: Vector2, key: int, word: String, status: StringName, words: String, open: bool, hovered: bool) -> void:
	var ground: Color = UiTheme.ACCENT if open else (UiTheme.PLATE_HOVER if hovered else UiTheme.PANEL_COLOR)
	var ink: Color = UiTheme.INK_COLOR if open else UiTheme.TEXT_COLOR
	Ink.plate(on, Rect2(at, Vector2.ONE * CELL), ground, UiTheme.PANEL_BORDER)
	var corner: Rect2 = Rect2(at + Vector2(CELL - 17.0, 0.0), Vector2(17.0, 17.0))
	on.draw_line(corner.position, corner.position + Vector2(0.0, 17.0), UiTheme.PANEL_BORDER)
	on.draw_line(corner.position + Vector2(0.0, 17.0), corner.end, UiTheme.PANEL_BORDER)
	on.draw_string(UiTheme.stencil_font(), corner.position + Vector2(0.0, 13.0), str(key), HORIZONTAL_ALIGNMENT_CENTER, 17.0, 13, ink)
	if status != &"":
		if open:
			Ink.disc(on, at + Vector2(14.0, 15.0), 9.0, UiTheme.INK_COLOR)
		UiTheme.draw_status(on, at + Vector2(14.0, 15.0), 6.5, status)
	elif not words.is_empty():
		on.draw_string(UiTheme.bold_font(), at + Vector2(2.0, 21.0), words, HORIZONTAL_ALIGNMENT_CENTER, CELL - 18.0, 12, ink)
	on.draw_string(UiTheme.plate_font(), at + Vector2(0.0, CELL - 7.0), word, HORIZONTAL_ALIGNMENT_CENTER, CELL, 11, ink)
