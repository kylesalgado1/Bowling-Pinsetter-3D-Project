class_name UiRoot
extends CanvasLayer
## The interface (Track 3 deliverables 7 and 8): mounts every panel and is the single owner of
## the mouse mode and of the gameplay input gate.
##
## Panels are Control scripts in scripts/ui/ listed in PANELS; each is added when its file exists,
## so the scene runs with any subset. A panel never reads the core directly: it reads
## LaneController's accessors, the AssistanceFilter snapshot and EventBus signals, and acts only
## through the services (InteractionSystem, OperatorControls, GameSession, SaveService,
## AssistantClient, SandboxTools). No panel has a control that repairs or clears a code.
##
## Input gate. Bowler and PlayerController poll Input (throw, aim, walk); a focused LineEdit or a
## click on a button does not stop polling, so while the interface has the player's attention their
## `ui_captured` is set: a modal panel is open (open_modal), a text field has focus, or the mouse
## is over an interface control. InteractionSystem uses _unhandled_input, which the GUI already
## consumes first; its input_enabled follows the modal state too.
##
## Mouse mode. The mechanic looks around with a captured mouse; any modal panel shows the cursor,
## and closing the last one gives the capture back if the mechanic had it. Back in the bowler role
## the cursor is shown and no later close captures it again: the bowler's interface (assistant
## tab, quick questions, "New game") is used with the pointer.

signal modal_changed(open: bool)

const GROUP: StringName = &"ui_root"
const LAYER: int = 10
## Panel scripts, in drawing order (later ones draw on top).
const PANELS: Array[String] = [
	"res://scripts/ui/assistant/part_labels.gd",
	"res://scripts/ui/bowling_hud.gd",
	"res://scripts/ui/mechanic_hud.gd",
	"res://scripts/ui/practice_display.gd",
	"res://scripts/ui/challenge_hud.gd",
	"res://scripts/ui/workstation/workstation.gd",
	"res://scripts/ui/nexgen_panel.gd",
	"res://scripts/ui/assistant_panel.gd",
	"res://scripts/ui/sandbox_panel.gd",
	"res://scripts/ui/save_load_panel.gd",
	"res://scripts/ui/main_menu.gd",
	"res://scripts/ui/fault_settings.gd",
	"res://scripts/ui/shot_setup.gd",
	"res://scripts/ui/physics_inspector.gd",
	"res://scripts/ui/repair_guide.gd",
]

## Full-screen container the panels anchor to (it ignores the mouse itself).
var root: Control = null
var _modals: Array[Control] = []
var _mouse_was_captured: bool = false
var _captured: bool = false


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> UiRoot:
	return tree.get_first_node_in_group(GROUP) as UiRoot


func _ready() -> void:
	layer = LAYER
	root = Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = UiTheme.build()
	add_child(root)
	for path: String in PANELS:
		if not ResourceLoader.exists(path):
			continue
		var script: Script = load(path) as Script
		var panel: Control = script.new() as Control
		if panel == null:
			push_error("UiRoot: %s is not a Control" % path)
			continue
		panel.name = path.get_file().get_basename().to_pascal_case()
		root.add_child(panel)
	EventBus.player_role_changed.connect(_on_player_role_changed)


func _exit_tree() -> void:
	if EventBus.player_role_changed.is_connected(_on_player_role_changed):
		EventBus.player_role_changed.disconnect(_on_player_role_changed)


## The panel of a script file name ("assistant_panel"), or null.
func panel(file_basename: String) -> Control:
	return root.get_node_or_null(NodePath(file_basename.to_pascal_case())) as Control if root != null else null


## A panel that takes the keyboard and the mouse (menu, action menu, sandbox, save/load, the
## assistant while typing) calls this when it opens and close_modal when it closes. A modal panel
## implements close() (hides itself and calls close_modal).
func open_modal(panel_node: Control) -> void:
	if _modals.has(panel_node):
		return
	if _modals.is_empty():
		_mouse_was_captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if _can_set_mouse():
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_modals.append(panel_node)
	_apply_gate()
	modal_changed.emit(true)


func close_modal(panel_node: Control) -> void:
	if not _modals.has(panel_node):
		return
	_modals.erase(panel_node)
	if _modals.is_empty():
		if _mouse_was_captured and _can_set_mouse():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_mouse_was_captured = false
		modal_changed.emit(false)
	_apply_gate()


## Closes every open modal panel (each modal panel implements close()); tests and the game's
## "back to the lane" use it.
func close_all() -> void:
	for panel_node: Control in _modals.duplicate():
		if is_instance_valid(panel_node) and panel_node.has_method(&"close"):
			panel_node.call(&"close")
		else:
			close_modal(panel_node)


## Esc order: a panel that is open without being modal (the expanded assistant) implements
## wants_cancel() -> bool; the main menu opens on Esc only when no other panel wants it.
func other_panel_wants_cancel(asker: Control) -> bool:
	if root == null:
		return false
	for child: Node in root.get_children():
		if child != asker and child.has_method(&"wants_cancel") and bool(child.call(&"wants_cancel")):
			return true
	return false


func has_modal() -> bool:
	_modals = _modals.filter(func(c: Control) -> bool: return is_instance_valid(c) and c.is_visible_in_tree())
	return not _modals.is_empty()


## True while gameplay input is held back for the interface.
func is_capturing() -> bool:
	return _captured


func _process(_delta: float) -> void:
	_apply_gate()


func _apply_gate() -> void:
	var viewport: Viewport = get_viewport()
	var modal: bool = has_modal()
	var focus: Control = viewport.gui_get_focus_owner() if viewport != null else null
	var typing: bool = focus is LineEdit or focus is TextEdit
	var hovered: Control = viewport.gui_get_hovered_control() if viewport != null and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED else null
	var captured: bool = modal or typing or hovered != null
	_captured = captured
	var lane: BowlingLane = _lane()
	if lane != null and lane.bowler != null:
		lane.bowler.ui_captured = captured
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null:
		player.ui_captured = captured
	var interaction: InteractionSystem = get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem
	if interaction != null:
		interaction.input_enabled = not modal


func _lane() -> BowlingLane:
	var center: BowlingCenter = get_parent() as BowlingCenter
	if center != null:
		return center.lane
	var controller: LaneController = LaneController.find(get_tree())
	return controller.get_parent() as BowlingLane if controller != null else null


func _on_player_role_changed(role: StringName) -> void:
	if role != PlayerController.ROLE_BOWLER:
		return
	_mouse_was_captured = false
	if not has_modal() and _can_set_mouse():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _can_set_mouse() -> bool:
	return DisplayServer.get_name() != "headless"
