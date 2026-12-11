extends Node
## Config autoload (SPEC section 22): session settings, the shared CoreData and the input map.
##
## Game modes are the mode keys of data/probabilities/default.json (SPEC section 20); an unknown
## mode is refused. Assistance levels change only the assistance, never the simulation (SPEC
## section 19). Nothing here decides a game result.

signal settings_changed()

const BACKEND_URL_DEFAULT: String = "http://127.0.0.1:8765"
const BACKEND_URL_ENV: String = "BOWLINGSIM_BACKEND_URL"
const LANE_ID: String = "lane_01"
const LEVELS: Array[StringName] = [&"beginner", &"intermediate", &"expert"]
const MODE_FREE_BOWLING: StringName = &"free_bowling"
const MODE_CENTER_OPERATIONS: StringName = &"center_operations"
const MODE_MECHANIC_TRAINING: StringName = &"mechanic_training"
const MODE_EXPERT_CHALLENGE: StringName = &"expert_challenge"
const MODE_SANDBOX: StringName = &"sandbox"
## Display names of the modes, in menu order (the ids come from the data file).
const MODE_TITLES: Dictionary = {
	MODE_FREE_BOWLING: "Free Bowling",
	MODE_CENTER_OPERATIONS: "Bowling Center Operations",
	MODE_MECHANIC_TRAINING: "Mechanic Training",
	MODE_EXPERT_CHALLENGE: "Expert Challenge",
	MODE_SANDBOX: "Sandbox",
}
## SPEC section 25: shown in the menu and the HUD.
const DISCLAIMER: String = "Training and entertainment simulator. Not a replacement for manufacturer-approved technician training. Fault probabilities are gameplay values, not real Brunswick failure rates."

## Base URL of the assistant backend (POST /assistant/query). The env var overrides it.
var backend_url: String = BACKEND_URL_DEFAULT
var game_mode: StringName = MODE_FREE_BOWLING
var assistance_level: StringName = &"beginner"
## Beginner only: the explicit, optional "reveal root cause" toggle (SPEC section 15).
var reveal_root_cause: bool = false
## Seed of the next lane simulation. Every scenario is reproducible from (seed, event_log).
var rng_seed: int = 20261211
## Mouse look sensitivity (radians per pixel).
var mouse_sensitivity: float = 0.0025

var _core_data: CoreData = null


func _ready() -> void:
	var env_url: String = OS.get_environment(BACKEND_URL_ENV)
	if not env_url.is_empty():
		backend_url = env_url.trim_suffix("/")
	register_input_actions()


## The repository data (data/), loaded once. Fails loudly: the game cannot run without it.
func core_data() -> CoreData:
	if _core_data == null:
		_core_data = CoreData.load_from(CoreData.default_root())
		if not _core_data.ok:
			push_error("Config: data failed to load: %s" % "; ".join(_core_data.errors))
	return _core_data


## The game modes the probability config defines, in menu order.
func modes() -> Array[StringName]:
	var result: Array[StringName] = []
	var multipliers: Variant = core_data().probabilities.get("mode_multipliers", {})
	for mode: StringName in MODE_TITLES:
		if multipliers is Dictionary and (multipliers as Dictionary).has(String(mode)):
			result.append(mode)
	return result


func set_game_mode(mode: StringName) -> bool:
	if not modes().has(mode):
		push_error("Config: unknown game mode '%s'" % mode)
		return false
	game_mode = mode
	settings_changed.emit()
	return true


func set_assistance_level(level: StringName) -> bool:
	if not LEVELS.has(level):
		push_error("Config: unknown assistance level '%s'" % level)
		return false
	assistance_level = level
	if level != &"beginner":
		reveal_root_cause = false
	settings_changed.emit()
	return true


## The reveal toggle exists only at the beginner level (SPEC section 15, ADR 0004).
func set_reveal_root_cause(on: bool) -> void:
	reveal_root_cause = on and assistance_level == &"beginner"
	settings_changed.emit()


## Input actions for mouse, keyboard and controller (SPEC section 5). Registered in code so the
## map is reviewable in one place; existing actions (from the editor) are left alone.
func register_input_actions() -> void:
	_action(&"move_forward", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action(&"move_back", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	_action(&"move_left", [_key(KEY_A), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action(&"move_right", [_key(KEY_D), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action(&"look_left", [_axis(JOY_AXIS_RIGHT_X, -1.0)])
	_action(&"look_right", [_axis(JOY_AXIS_RIGHT_X, 1.0)])
	_action(&"look_up", [_axis(JOY_AXIS_RIGHT_Y, -1.0)])
	_action(&"look_down", [_axis(JOY_AXIS_RIGHT_Y, 1.0)])
	_action(&"aim_left", [_key(KEY_LEFT), _button(JOY_BUTTON_DPAD_LEFT)])
	_action(&"aim_right", [_key(KEY_RIGHT), _button(JOY_BUTTON_DPAD_RIGHT)])
	_action(&"spin_left", [_key(KEY_Z), _button(JOY_BUTTON_LEFT_SHOULDER)])
	_action(&"spin_right", [_key(KEY_C), _button(JOY_BUTTON_RIGHT_SHOULDER)])
	_action(&"throw", [_key(KEY_SPACE), _mouse(MOUSE_BUTTON_LEFT), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_action(&"ball_next", [_key(KEY_TAB), _button(JOY_BUTTON_DPAD_UP)])
	_action(&"ball_prev", [_key(KEY_Q), _button(JOY_BUTTON_DPAD_DOWN)])
	_action(&"interact", [_key(KEY_E), _button(JOY_BUTTON_A)])
	_action(&"orbit", [_mouse(MOUSE_BUTTON_RIGHT), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])
	_action(&"exploded_view", [_key(KEY_X), _button(JOY_BUTTON_X)])
	_action(&"toggle_role", [_key(KEY_M), _button(JOY_BUTTON_BACK)])
	_action(&"toggle_assistant", [_key(KEY_F1), _button(JOY_BUTTON_Y)])
	_action(&"toggle_nexgen", [_key(KEY_N)])
	_action(&"toggle_sandbox", [_key(KEY_F9)])
	_action(&"cancel", [_key(KEY_ESCAPE), _button(JOY_BUTTON_B)])
	_action(&"save_game", [_key(KEY_F5)])
	_action(&"load_game", [_key(KEY_F8)])
	_action(&"pause_menu", [_key(KEY_P), _button(JOY_BUTTON_START)])
	_action(&"tool_next", [_key(KEY_T)])
	_action(&"tool_prev", [_key(KEY_G)])
	_action(&"close_up", [_key(KEY_V), _button(JOY_BUTTON_RIGHT_STICK)])
	_action(&"action_menu", [_key(KEY_F), _button(JOY_BUTTON_LEFT_STICK)])


func _action(action: StringName, events: Array[InputEvent]) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for event: InputEvent in events:
		InputMap.action_add_event(action, event)


func _key(code: Key) -> InputEvent:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	return event


func _mouse(button: MouseButton) -> InputEvent:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button
	return event


func _button(button: JoyButton) -> InputEvent:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.button_index = button
	return event


func _axis(axis: JoyAxis, direction: float) -> InputEvent:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = direction
	return event
