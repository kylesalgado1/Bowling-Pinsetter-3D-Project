class_name BowlingHud
extends Control
## The bowler's HUD (Track 3 deliverable 7): the score sheet, the delivery controls readout, the
## key hints and the lane status line. Shown in the bowler role only; never modal.
##
## What it reads, and nothing else:
## - The score: the lane's Scoring through LaneController.scoring (read fresh on every refresh:
##   a new game, a new lane or a loaded save replaces the object).
## - The delivery parameters: the lane's Bowler (power while charging, aim, spin, stance, ball).
## - The lane status: LaneController.machine_state(), displayed_code() and trouble_light(), the
##   pinsetter cycle and the Bowler's can_throw(). A stopped machine is reported as plain status
##   with the code the Nexgen display shows; the code's meaning is never written here.
## The only action is "New game" after the tenth frame: LaneController.new_game(), a scoring reset
## that leaves the machine, its display and any open diagnosis case untouched. It is offered only
## once the pinsetter has set the rack for the next ball (PinsetterCycle.is_ready()).

## How long a foul or gutter flash stays up (seconds, gameplay_assumption).
const FLASH_S: float = 1.6
## The machine state the lane runs in (the core never enters the running sub-phases, and
## PinsetterCycle.is_ready() uses the same test); any other state is a stop.
const RUNNING_STATE: StringName = &"running"
const STOPPED_PREFIX: String = "stopped"

var sheet: ScoreSheet = null
var guide: ShotGuide = null
var mode_label: Label = null
var toggle_label: Label = null
var frame_label: Label = null
var status_label: Label = null
var power_bar: ProgressBar = null
var power_label: Label = null
var aim_label: Label = null
var spin_label: Label = null
var ball_label: Label = null
var stance_label: Label = null
var hints_label: Label = null
var flash_label: Label = null
var game_over_panel: PanelContainer = null
var final_label: Label = null
var new_game_button: Button = null

var _flash_left: float = 0.0
var _bowler: Bowler = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	guide = ShotGuide.new()
	guide.name = "ShotGuide"
	add_child(guide)
	_build_top()
	_build_readout()
	_build_hints()
	_build_flash()
	_build_game_over()
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.frame_scored.connect(_on_frame_scored)
	EventBus.game_started.connect(_on_game_changed)
	EventBus.lane_reset.connect(_on_game_changed)
	EventBus.ready_to_bowl.connect(_on_status_event)
	EventBus.pinsetter_cycle_changed.connect(_on_cycle_changed)
	EventBus.machine_state_changed.connect(_on_machine_state_changed)
	EventBus.display_changed.connect(_on_display_changed)
	EventBus.trouble_light_changed.connect(_on_trouble_light_changed)
	EventBus.nexgen_power_changed.connect(_on_trouble_light_changed)
	EventBus.ball_released.connect(_on_ball_released)
	EventBus.ball_returned.connect(_on_ball_returned)
	EventBus.foul_detected.connect(_on_foul_detected)
	EventBus.gutter_entered.connect(_on_gutter_entered)
	EventBus.player_role_changed.connect(_on_player_role_changed)
	_attach_bowler()
	var player: PlayerController = PlayerController.find(get_tree())
	visible = player == null or player.role == PlayerController.ROLE_BOWLER
	refresh()


# --- Public (tests and other panels) ---------------------------------------------------------

## Redraws everything from the current lane state.
func refresh() -> void:
	refresh_score()
	refresh_delivery()
	refresh_status()


func refresh_score() -> void:
	var scoring: Scoring = _scoring()
	sheet.refresh(scoring)
	if scoring == null:
		frame_label.text = ""
		game_over_panel.visible = false
		return
	if scoring.is_complete():
		frame_label.text = "Game complete  ·  Total %d" % scoring.total()
	else:
		frame_label.text = "Frame %d  ·  Ball %d  ·  Total %d" % [scoring.current_frame(), scoring.ball_in_frame(), scoring.total()]
	game_over_panel.visible = scoring.is_complete()
	final_label.text = "Game over  ·  Final score %d" % scoring.total()
	new_game_button.disabled = not can_start_new_game()


func refresh_delivery() -> void:
	if _bowler == null:
		return
	guide.update_shot()
	var curve: bool = _bowler.curve_mode
	if mode_label.text != ("CURVE" if curve else "MOVE"):
		mode_label.text = "CURVE" if curve else "MOVE"
		# The plate carries the paint of the line on the lane.
		mode_label.add_theme_color_override(&"font_color", UiTheme.TEXT_COLOR)
		var badge: InkBox = UiTheme.action_style(ShotGuide.CURVE if curve else ShotGuide.MOVE, UiTheme.PANEL_BORDER)
		badge.set_content_margin_all(3)
		mode_label.add_theme_stylebox_override(&"normal", badge)
		toggle_label.text = "%s   %s" % [_keys([&"toggle_curve"], true), "to move" if curve else "to curve"]
	power_bar.value = _bowler.power * 100.0 if _bowler.charging else 0.0
	power_label.text = "Power %d%%    Release to bowl" % roundi(_bowler.power * 100.0) if _bowler.charging else "Guide at %d%% power" % roundi(Bowler.PREVIEW_POWER * 100.0)
	power_label.add_theme_color_override(&"font_color", UiTheme.TEXT_COLOR if _bowler.charging else UiTheme.DIM_TEXT_COLOR)
	aim_label.text = "Aim %+.1f°" % _bowler.aim_deg
	spin_label.text = "Spin %+d%%" % roundi(_bowler.spin * 100.0)
	ball_label.text = "Ball %d lb" % _bowler.ball.weight_lb if _bowler.ball != null else "Ball -"
	stance_label.text = "Stance %+.2f m    ·    Approach %.1f m" % [_bowler.stance_x, _bowler.start_distance]


func refresh_status() -> void:
	var text: String = status_text()
	if text != status_label.text or not status_label.has_theme_color_override(&"font_color"):
		status_label.text = text
		status_label.add_theme_color_override(&"font_color", _status_color())
	if new_game_button != null:
		new_game_button.disabled = not can_start_new_game()


## The lane status line: a stopped machine first (with the Nexgen display's code), then the
## pinsetter cycle, then whether the bowler may throw.
func status_text() -> String:
	var controller: LaneController = _controller()
	if controller == null or controller.scoring == null:
		return ""
	var state: StringName = controller.machine_state()
	var lane: BowlingLane = _lane()
	var recover := ""
	if lane != null and lane.ball_return != null and not lane.ball_return.channels.is_empty():
		var floor_run := lane.ball_return.channels[0].floor_service
		if floor_run != null and floor_run.target() != null:
			var item := "Ball jam" if floor_run.ball != null else "Pin"
			recover = "%s under the approach  ·  [%s] Mechanic  ·  Use the plunger by the ball rack" % [
					item, MechanicUiText.key_name(&"toggle_role")]
	if lane != null and lane.ball_return != null and lane.ball_return.dead_on_lane():
		recover = "Dead ball  ·  [%s] Mechanic  ·  [%s] Grab ball" % [
			MechanicUiText.key_name(&"toggle_role"), MechanicUiText.key_name(&"interact")]
	if state != RUNNING_STATE:
		var text: String = "Machine stopped" if String(state).begins_with(STOPPED_PREFIX) else "Machine not running"
		var code: String = controller.displayed_code()
		if not controller.nexgen_powered():
			text = "Machine without power — the Nexgen display is dark"
		elif not code.is_empty():
			var title: String = MechanicUiText.display_title(code)
			text += " — %s on the Nexgen display%s" % [("code %s" % code) if MechanicUiText.code_title(code) != "" else code, " (%s)" % title if not title.is_empty() and MechanicUiText.code_title(code).is_empty() else ""]
		if controller.trouble_light():
			text += "  ·  trouble light on"
		if controller.can_request_restart(1):
			text += "  ·  [%s] Nexgen  ·  Press SET or RESET" % MechanicUiText.key_name(&"toggle_nexgen")
			if not MechanicUiText.retry_code(controller, 1).is_empty():
				text += " to retry"
		return text if recover.is_empty() else text + "\n" + recover
	if lane == null:
		return ""
	if not recover.is_empty():
		return recover
	if lane.cycle != null and lane.cycle.running:
		# Pins the mechanic holds or left out of the machine: the rack waits for them.
		if lane.cycle.waiting_for_pins() and lane.deck != null and lane.deck.pins_out_of_machine() > 0:
			var short: int = lane.deck.pins_short(lane.cycle.waiting_holders())
			if short > 0:
				return "Pinsetter cycling  ·  machine short of pins (%d missing)" % short
		return "Pinsetter cycling"
	if controller.scoring.is_complete():
		return "Game over"
	if lane.bowler != null and lane.bowler.delivering:
		return "Ball in play"
	if lane.bowler != null and lane.bowler.can_throw():
		return "Ready to bowl"
	if lane.ball_return != null and not lane.ball_return.on_rack:
		return "Waiting for the ball return"
	return "Waiting for the pinsetter"


## True when "New game" may start a game now: the tenth frame is complete and the pinsetter has
## set the rack for the next ball (the machine runs and no cycle is in progress).
func can_start_new_game() -> bool:
	var scoring: Scoring = _scoring()
	var lane: BowlingLane = _lane()
	if scoring == null or not scoring.is_complete() or lane == null or lane.cycle == null:
		return false
	return lane.cycle.is_ready()


# --- Building --------------------------------------------------------------------------------

func _build_top() -> void:
	var top: VBoxContainer = VBoxContainer.new()
	top.name = "Top"
	_ignore(top)
	top.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	top.grow_horizontal = Control.GROW_DIRECTION_BOTH
	top.offset_top = UiTheme.MARGIN
	top.alignment = BoxContainer.ALIGNMENT_BEGIN
	add_child(top)
	sheet = ScoreSheet.new()
	sheet.name = "ScoreSheet"
	sheet.alignment = BoxContainer.ALIGNMENT_CENTER
	top.add_child(sheet)
	var status: PanelContainer = PanelContainer.new()
	_ignore(status)
	var backing: InkBox = UiTheme.panel_box()
	backing.set_content_margin_all(4)
	status.add_theme_stylebox_override(&"panel", backing)
	top.add_child(status)
	var row: HBoxContainer = HBoxContainer.new()
	_ignore(row)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 24)
	status.add_child(row)
	frame_label = _label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	frame_label.name = "FrameLabel"
	row.add_child(frame_label)
	status_label = _label("", UiTheme.DIM_TEXT_COLOR, UiTheme.FONT_SIZE)
	status_label.name = "StatusLabel"
	row.add_child(status_label)


func _build_readout() -> void:
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Delivery"
	_ignore(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = UiTheme.MARGIN
	panel.offset_bottom = -UiTheme.MARGIN - 36
	add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	_ignore(column)
	panel.add_child(column)
	var mode: HBoxContainer = HBoxContainer.new()
	_ignore(mode)
	column.add_child(mode)
	mode_label = _label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	mode_label.custom_minimum_size.x = 80.0
	mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode.add_child(mode_label)
	toggle_label = _label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	toggle_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	mode.add_child(toggle_label)
	var metrics: HBoxContainer = HBoxContainer.new()
	_ignore(metrics)
	metrics.add_theme_constant_override(&"separation", 16)
	column.add_child(metrics)
	aim_label = _label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	aim_label.custom_minimum_size.x = 78.0
	metrics.add_child(aim_label)
	spin_label = _label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	spin_label.custom_minimum_size.x = 102.0
	metrics.add_child(spin_label)
	ball_label = _label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
	metrics.add_child(ball_label)
	stance_label = _label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	column.add_child(stance_label)
	power_label = _label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	column.add_child(power_label)
	power_bar = ProgressBar.new()
	power_bar.name = "PowerBar"
	_ignore(power_bar)
	power_bar.min_value = 0.0
	power_bar.max_value = 100.0
	power_bar.show_percentage = false
	power_bar.custom_minimum_size = Vector2(220.0, 14.0)
	power_bar.add_theme_stylebox_override(&"fill", UiTheme.bar(UiTheme.TEXT_COLOR, 0))
	column.add_child(power_bar)


func _build_hints() -> void:
	hints_label = _label(_hints_text(), UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	hints_label.name = "Hints"
	hints_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	hints_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	hints_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hints_label.offset_bottom = -UiTheme.MARGIN
	hints_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# A dark backing so the hints stay readable over the light lane and the ball return.
	var backing: InkBox = UiTheme.panel_box()
	backing.set_content_margin_all(4)
	backing.content_margin_left = 10
	backing.content_margin_right = 10
	hints_label.add_theme_stylebox_override(&"normal", backing)
	hints_label.add_theme_color_override(&"font_color", UiTheme.TEXT_COLOR)
	add_child(hints_label)


func _build_flash() -> void:
	flash_label = _label("", UiTheme.TEXT_COLOR, 40)
	flash_label.add_theme_font_override(&"font", UiTheme.stencil_font())
	flash_label.name = "Flash"
	flash_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	flash_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	flash_label.grow_vertical = Control.GROW_DIRECTION_BOTH
	flash_label.offset_top = -120.0
	flash_label.offset_bottom = -60.0
	flash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	flash_label.visible = false
	add_child(flash_label)


func _build_game_over() -> void:
	game_over_panel = PanelContainer.new()
	game_over_panel.name = "GameOver"
	# The panel itself passes clicks on; only its button takes the mouse.
	_ignore(game_over_panel)
	game_over_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	game_over_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	game_over_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	game_over_panel.visible = false
	add_child(game_over_panel)
	var column: VBoxContainer = VBoxContainer.new()
	_ignore(column)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	game_over_panel.add_child(column)
	final_label = _label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	final_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(final_label)
	new_game_button = Button.new()
	new_game_button.name = "NewGameButton"
	new_game_button.text = "New game"
	new_game_button.tooltip_text = "Starts a new score sheet. The machine is not changed."
	# Never takes the keyboard: Space is the throw key.
	new_game_button.focus_mode = Control.FOCUS_NONE
	new_game_button.pressed.connect(_on_new_game_pressed)
	column.add_child(new_game_button)


func _label(text: String, color: Color, font_size: int) -> Label:
	var label: Label = UiTheme.label(text, color, font_size)
	_ignore(label)
	return label


static func _ignore(control: Control) -> void:
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE


## The key hints, read from the input map Config registered (keyboard and mouse only).
func _hints_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append("Hold %s to bowl" % _keys([&"throw"], true))
	parts.append("%s move or curve" % _keys([&"move_left", &"move_right"], false))
	parts.append("%s aim" % _keys([&"aim_left", &"aim_right"], false))
	parts.append("%s spin" % _keys([&"spin_left", &"spin_right"], false))
	parts.append("%s depth" % _keys([&"move_forward", &"move_back"], false))
	parts.append("%s ball" % _keys([&"ball_next", &"ball_prev"], false))
	parts.append("%s release" % _keys([&"shot_setup"], false))
	parts.append("%s center" % _keys([&"center_shot"], false))
	parts.append("%s mechanic" % _keys([&"toggle_role"], false))
	return "  ·  ".join(parts)


## The keys bound to the actions, joined with "/": the first key of each action, or every key
## and mouse button of one action when `all_events` is set.
func _keys(actions: Array[StringName], all_events: bool) -> String:
	var names: PackedStringArray = PackedStringArray()
	for action: StringName in actions:
		if not InputMap.has_action(action):
			continue
		for event: InputEvent in InputMap.action_get_events(action):
			var key_name: String = _event_name(event)
			if key_name.is_empty():
				continue
			names.append(key_name)
			if not all_events:
				break
	return "/".join(names) if not names.is_empty() else "-"


static func _event_name(event: InputEvent) -> String:
	var key: InputEventKey = event as InputEventKey
	if key != null:
		var code: Key = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		return OS.get_keycode_string(code)
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if mouse != null:
		if mouse.button_index == MOUSE_BUTTON_RIGHT:
			return "Right click"
		return "Click" if mouse.button_index == MOUSE_BUTTON_LEFT else "Mouse %d" % mouse.button_index
	return ""


# --- Lane access -----------------------------------------------------------------------------

func _lane() -> BowlingLane:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		var center: BowlingCenter = ui.get_parent() as BowlingCenter
		if center != null and center.lane != null:
			return center.lane
	var controller: LaneController = LaneController.find(get_tree())
	return controller.get_parent() as BowlingLane if controller != null else null


func _controller() -> LaneController:
	var lane: BowlingLane = _lane()
	if lane != null and lane.controller != null:
		return lane.controller
	return LaneController.find(get_tree())


func _scoring() -> Scoring:
	var controller: LaneController = _controller()
	return controller.scoring if controller != null else null


func _attach_bowler() -> void:
	var lane: BowlingLane = _lane()
	var bowler: Bowler = lane.bowler if lane != null else null
	if bowler == _bowler:
		return
	if _bowler != null and is_instance_valid(_bowler) and _bowler.parameters_changed.is_connected(refresh_delivery):
		_bowler.parameters_changed.disconnect(refresh_delivery)
	_bowler = bowler
	if _bowler != null:
		guide.setup(_bowler, lane.deck.spots[1].origin.z)
		_bowler.parameters_changed.connect(refresh_delivery)


func _status_color() -> Color:
	var controller: LaneController = _controller()
	if controller == null or controller.scoring == null:
		return UiTheme.DIM_TEXT_COLOR
	# A stop is a warning, never red: red is reserved for an engine-confirmed cause.
	if controller.machine_state() != RUNNING_STATE:
		return UiTheme.WARN_COLOR
	var text: String = status_label.text
	if text == "Ready to bowl":
		return UiTheme.OK_COLOR
	if text == "Pinsetter cycling" or text == "Ball in play":
		return UiTheme.TEXT_COLOR
	return UiTheme.DIM_TEXT_COLOR


# --- Events ----------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _flash_left > 0.0:
		_flash_left -= delta
		if _flash_left <= 0.0:
			flash_label.visible = false
	if not visible:
		return
	# Continuous values: the power meter swings while the throw key is held, and the status
	# follows the ball return and the cycle between their signals.
	if _bowler != null and (_bowler.charging or power_bar.value > 0.0):
		refresh_delivery()
	refresh_status()


func _on_delivery_recorded(_frame: int, _ball: int, _pinfall: int, _foul: bool, _next_mask: int, _game_over: bool) -> void:
	refresh_score()
	refresh_status()


func _on_frame_scored(_frame: int, _frame_score: int, _total: int) -> void:
	refresh_score()


func _on_game_changed() -> void:
	_attach_bowler()
	refresh()


func _on_status_event() -> void:
	refresh_status()


func _on_cycle_changed(_running: bool) -> void:
	refresh_status()


func _on_machine_state_changed(_from_state: StringName, _to_state: StringName) -> void:
	refresh_status()


func _on_display_changed(_code: String) -> void:
	refresh_status()


func _on_trouble_light_changed(_on: bool) -> void:
	refresh_status()


func _on_ball_released(_ball_id: StringName, _weight_lb: float) -> void:
	refresh_status()


func _on_ball_returned(_ball_id: StringName) -> void:
	# The delivery changed the oil film even if the aim never changed.
	refresh_delivery()
	refresh_status()


func _on_foul_detected() -> void:
	_flash("FOUL", UiTheme.TEXT_COLOR)


func _on_gutter_entered(_side: StringName) -> void:
	_flash("Gutter ball", UiTheme.TEXT_COLOR)


func _on_player_role_changed(role: StringName) -> void:
	visible = role == PlayerController.ROLE_BOWLER
	if visible:
		refresh()


func _on_new_game_pressed() -> void:
	if not can_start_new_game():
		return
	var controller: LaneController = _controller()
	if controller != null:
		controller.new_game()


func _flash(text: String, color: Color) -> void:
	flash_label.text = text
	flash_label.add_theme_color_override(&"font_color", color)
	flash_label.visible = true
	_flash_left = FLASH_S
