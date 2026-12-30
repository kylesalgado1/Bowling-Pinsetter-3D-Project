class_name ChallengeHud
extends Control
## Session HUD for the scenario modes (Mechanic Training and Expert Challenge). Not modal and it
## never takes the mouse.
##
## It shows only GameSession.visible_state(): the mode, the assistance level, the Mechanic Training
## code (the Expert Challenge scenario stays hidden: visible_state never carries it) and the
## challenge's own counters (SessionChallenge.visible_state: clock, blocked actions, failed
## verifications, the code the controller displayed, the score). Everything here is game data;
## nothing decides or changes a result.
##
## Layout: top centre. In the bowler role BowlingHud's top box (score sheet and frame line) is at
## the top centre too, so the panel sits just below it then and never covers the frames.

## Modes this HUD is shown in.
const MODES: Array[StringName] = [Config.MODE_MECHANIC_TRAINING, Config.MODE_EXPERT_CHALLENGE]

var title_label: Label = null
var scenario_label: Label = null
var timer_label: Label = null
var blocked_label: Label = null
var failed_label: Label = null
var code_label: Label = null
var result_label: Label = null

var _session: GameSession = null
var _challenge_rows: Array[Control] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	offset_top = float(UiTheme.MARGIN)
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(300.0, 0.0)
	panel.position = Vector2(-150.0, 0.0)
	add_child(panel)
	# The scenario and the action menu both occupy the top centre at
	# 720p. Give the title and meter reading the full height of the menu.
	var ui := UiRoot.find(get_tree())
	var mechanic := ui.panel("mechanic_hud") as MechanicHud if ui != null else null
	if mechanic != null:
		var actions := mechanic.action_menu
		actions.visibility_changed.connect(func() -> void: panel.visible = not actions.is_visible_in_tree())
	var box: VBoxContainer = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(box)
	title_label = _add(box, UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	scenario_label = _add(box, UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	timer_label = _add(box, UiTheme.label(""))
	blocked_label = _add(box, UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE))
	failed_label = _add(box, UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE))
	code_label = _add(box, UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE))
	result_label = _add(box, UiTheme.label("", UiTheme.OK_COLOR))
	_challenge_rows = [timer_label, blocked_label, failed_label, code_label, result_label]
	_session = GameSession.find(get_tree())
	if _session != null:
		_session.session_changed.connect(refresh)
	EventBus.session_started.connect(_on_session_started)
	refresh()


func _exit_tree() -> void:
	if EventBus.session_started.is_connected(_on_session_started):
		EventBus.session_started.disconnect(_on_session_started)


func _add(parent: Control, label: Label) -> Label:
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _on_session_started(_mode: StringName, _level: StringName, _scenario: String) -> void:
	refresh()


## Light polling for the running clock and the placement; every other value follows
## session_changed.
func _process(_delta: float) -> void:
	if not visible or _session == null:
		return
	_place()
	var challenge: Dictionary = _session.visible_state().get("challenge", {}) as Dictionary
	if bool(challenge.get("running", false)):
		timer_label.text = _timer_text(challenge)


## Rebuilds every label from GameSession.visible_state().
func refresh() -> void:
	if _session == null:
		_session = GameSession.find(get_tree())
		if _session != null and not _session.session_changed.is_connected(refresh):
			_session.session_changed.connect(refresh)
	if _session == null:
		visible = false
		return
	var state: Dictionary = _session.visible_state()
	var mode: StringName = StringName(str(state.get("mode", "")))
	visible = bool(state.get("active", false)) and MODES.has(mode)
	if not visible:
		return
	_place()
	title_label.text = "%s - %s" % [str(state.get("mode_title", "")), str(state.get("level", "")).capitalize()]
	if bool(state.get("scenario_hidden", false)):
		scenario_label.text = "Scenario: hidden (find the fault)"
	else:
		var scenario: String = str(state.get("scenario", ""))
		scenario_label.text = "Scenario: %s" % (scenario if not scenario.is_empty() else "none")
	var challenge: Dictionary = state.get("challenge", {}) as Dictionary
	var has_challenge: bool = not challenge.is_empty()
	for row: Control in _challenge_rows:
		row.visible = has_challenge
	if not has_challenge:
		return
	timer_label.text = _timer_text(challenge)
	blocked_label.text = "Blocked actions: %d" % int(challenge.get("blocked_actions", 0))
	failed_label.text = "Failed verifications: %d" % int(challenge.get("failed_verifications", 0))
	var code: String = str(challenge.get("code", ""))
	code_label.text = "Displayed code: %s" % (code if not code.is_empty() else "-")
	if bool(challenge.get("completed", false)):
		result_label.text = "Completed - score %d" % int(challenge.get("score", 0))
	else:
		result_label.text = "In progress" if bool(challenge.get("running", false)) else "Waiting for the first fault"


## Below the bowler's score sheet while it is shown, else at the top.
func _place() -> void:
	var top: float = float(UiTheme.MARGIN)
	var ui: UiRoot = UiRoot.find(get_tree())
	var bowling: Control = ui.panel("bowling_hud") if ui != null else null
	var sheet: Control = bowling.get_node_or_null("Top") as Control if bowling != null else null
	var parent: Control = get_parent() as Control
	if sheet != null and sheet.is_visible_in_tree() and parent != null:
		top = sheet.get_global_rect().end.y - parent.get_global_rect().position.y + float(UiTheme.MARGIN)
	if not is_equal_approx(offset_top, top):
		offset_top = top
		offset_bottom = top


static func _timer_text(challenge: Dictionary) -> String:
	var seconds: float = float(challenge.get("elapsed_s", 0.0))
	var whole: int = int(seconds)
	return "Time: %d:%02d.%d" % [floori(seconds / 60.0), whole % 60, int((seconds - float(whole)) * 10.0)]
