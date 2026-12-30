class_name AssistantClient
extends Node
## The AI mechanic assistant client (SPEC sections 13, 18, 21; Track 3 deliverable 7).
##
## ask(question):
##   1. builds the context with LaneController.context_snapshot(scene_info): the core's
##      AssistanceFilter whitelist, hidden data removed by level. scene_info comes from what the
##      scene services announced on the EventBus (camera target, selection, tool, role), never
##      from the simulation;
##   2. POSTs {"question", "context"} to <backend>/assistant/query with HTTPRequest and a
##      wall-clock timeout;
##   3. validates the answer again in Godot (AssistantCommandValidator: whole response and each
##      command);
##   4. on ANY failure (no connection, timeout, non-200, invalid JSON, a response failing
##      validation as a whole, no backend URL) Godot's own OfflineAssistant answers from the same
##      context, and its commands pass the same validator;
##   5. emits answered(answer) and EventBus.assistant_answered(answer), where answer is
##      {message, citations, commands (valid only), rejected (with reasons), provider, offline}.
##      provider names who actually answered: the backend's provider name ("gemini",
##      "offline_fallback") with offline = false, or OfflineAssistant.PROVIDER ("godot_offline")
##      with offline = true.
##
## One request at a time: while busy, ask() refuses the question (emits refused(question,
## reason)) instead of queueing it, so an answer always belongs to the question the player sees
## last (gameplay_assumption: UI choice; the panel disables its send button while busy).
##
## An answer is validated against the context snapshot taken when the question was asked, so it
## belongs to that level and lane. A real change of the assistance level or reveal toggle
## (Config.settings_changed), a new session (EventBus.session_started) or a rebuilt lane
## (EventBus.lane_reset) while a request is in flight cancels it and emits dropped(question,
## reason) instead of an answer: no message or command validated for the old level or lane is
## ever shown or run. So an accepted question ends in exactly one answered or one dropped.
## gameplay_assumption: dropping (and letting the player ask again) rather than re-validating the
## old answer against the new snapshot, because the message text is level-dependent too.
##
## The client never runs commands and never changes machine state: AssistantCommandRunner runs
## the validated commands; repairs are decided only by the core (LaneController.interact).

signal answered(answer: Dictionary)
signal refused(question: String, reason: String)
## The request in flight was cancelled because the level, session or lane changed (no answer).
signal dropped(question: String, reason: String)

const GROUP: StringName = &"assistant_client"
const QUERY_PATH: String = "/assistant/query"
## gameplay_assumption: above the backend's own provider timeout (backend/config.py, 8 s), so a
## slow provider still gets the backend's offline fallback rather than Godot's.
const DEFAULT_TIMEOUT_S: float = 12.0
## backend/schemas/models.py AssistantQuery.question: 1..2000 characters.
const MAX_QUESTION_CHARS: int = 2000
## gameplay_assumption: the snake_id sent as player_location for each player role.
const ROLE_LOCATIONS: Dictionary = {&"bowler": "approach", &"mechanic": "mechanic_area"}

## Wall-clock timeout of one backend request in seconds. HTTPRequest.timeout runs on engine time,
## which a fixed-fps run can advance much faster than real time, so the client keeps its own
## deadline on Time.get_ticks_msec().
@export var timeout_s: float = DEFAULT_TIMEOUT_S
## Backend base URL; empty uses Config.backend_url (which BOWLINGSIM_BACKEND_URL overrides).
## Tests point it at the runner's backend or at a dead port.
var backend_url_override: String = ""
## The lane to ask about; null finds the scene's LaneController by group.
var lane_controller: LaneController = null
## The machine the question is about (1 to 4).
var lane_number: int = 1
## Extra scene_info merged over the tracked values (AssistanceFilter ignores unknown keys and
## validates every value it keeps).
var scene_info_override: Dictionary = {}
## True while a backend request is in flight.
var busy: bool = false
## The question and context of the last request (what left Godot), for the panel and tests.
var last_question: String = ""
var last_context: Dictionary = {}
## The JSON body of the last backend POST ("" when the backend was not tried).
var last_request_body: String = ""
## Why the last answer came from Godot's offline assistant ("" when the backend answered).
var last_failure: String = ""
## The last answer emitted.
var last_answer: Dictionary = {}

var _http: HTTPRequest = null
var _validator: AssistantCommandValidator = null
var _offline: OfflineAssistant = null
var _deadline_msec: int = 0
var _camera_target: String = ""
var _selection: String = ""
var _tool: String = ""
var _role: StringName = &""
## The level and reveal toggle of the last seen settings (settings_changed also fires for a mode
## change or a no-op set, which keep an answer valid).
var _level: StringName = &""
var _reveal: bool = false


func _enter_tree() -> void:
	add_to_group(GROUP)
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	# Connected on every (re-)entry, so a reparented panel keeps tracking the scene.
	for connection: Array in _bus_connections():
		var sig: Signal = connection[0]
		var callable: Callable = connection[1]
		if not sig.is_connected(callable):
			sig.connect(callable)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_http = HTTPRequest.new()
	_http.name = "AssistantHTTP"
	_http.timeout = 0.0
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)
	set_process(busy)


func _exit_tree() -> void:
	for connection: Array in _bus_connections():
		var sig: Signal = connection[0]
		var callable: Callable = connection[1]
		if sig.is_connected(callable):
			sig.disconnect(callable)


func _bus_connections() -> Array[Array]:
	return [
		[EventBus.camera_target_changed, _on_camera_target_changed],
		[EventBus.selection_changed, _on_selection_changed],
		[EventBus.tool_changed, _on_tool_changed],
		[EventBus.player_role_changed, _on_player_role_changed],
		[Config.settings_changed, _on_settings_changed],
		[EventBus.session_started, _on_session_started],
		[EventBus.lane_reset, _on_lane_reset],
	]


func validator() -> AssistantCommandValidator:
	if _validator == null:
		_validator = AssistantCommandValidator.new(Config.core_data())
	return _validator


func offline_assistant() -> OfflineAssistant:
	if _offline == null:
		_offline = OfflineAssistant.new(Config.core_data())
	return _offline


## The base URL the next request goes to ("" means: answer offline at once).
func backend_url() -> String:
	var url: String = backend_url_override if not backend_url_override.is_empty() else Config.backend_url
	return url.strip_edges().trim_suffix("/")


## The scene_info passed to LaneController.context_snapshot: only what the scene services
## announced (AssistanceFilter keeps lane_id, player_location, camera_target, selected_tool).
## The camera target falls back to the selected component (gameplay_assumption: the part the
## player is pointing at is the part the question is about).
func scene_info() -> Dictionary:
	var target: String = _camera_target if not _camera_target.is_empty() else _selection
	var info: Dictionary = {
		"player_location": str(ROLE_LOCATIONS.get(_role, "")),
		"camera_target": target if not target.is_empty() else null,
		"selected_tool": _tool if not _tool.is_empty() else null,
	}
	info.merge(scene_info_override, true)
	return info


## The same with the part's plain name. On lanes 2 to 4 an instance carries its lane in its name, and
## a question says the lane separately.
func scene_of_question() -> Dictionary:
	var info: Dictionary = scene_info()
	if info.get("camera_target") is String:
		info["camera_target"] = String(ComponentRegistry.base_id(StringName(str(info["camera_target"]))))
	return info


## Asks the assistant. The answer arrives through answered / EventBus.assistant_answered (one
## emission per accepted question). A refused question (busy, empty, no lane) emits refused.
func ask(question: String) -> void:
	var text: String = question.strip_edges()
	if busy:
		_refuse(text, "the assistant is still answering the previous question")
		return
	if text.is_empty():
		_refuse(text, "the question is empty")
		return
	if text.length() > MAX_QUESTION_CHARS:
		text = text.substr(0, MAX_QUESTION_CHARS)
	var lane: LaneController = _lane()
	if lane == null:
		_refuse(text, "no lane is running")
		return
	last_question = text
	last_context = lane.context_snapshot(scene_of_question(), lane_number)
	last_request_body = ""
	last_failure = ""
	var url: String = backend_url()
	if url.is_empty():
		_answer_offline("no backend URL is configured")
		return
	last_request_body = JSON.stringify({"question": text, "context": last_context})
	var error: Error = _http.request(url + QUERY_PATH, ChatClient.headers() + PackedStringArray(["Accept: application/json"]), HTTPClient.METHOD_POST, last_request_body)
	if error != OK:
		_answer_offline("the request could not start (%s)" % error_string(error))
		return
	busy = true
	_deadline_msec = Time.get_ticks_msec() + int(timeout_s * 1000.0)
	set_process(true)


func _process(_delta: float) -> void:
	if busy and Time.get_ticks_msec() >= _deadline_msec:
		_http.cancel_request()
		_answer_offline("the backend did not answer within %.1f s" % timeout_s)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not busy:
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		_answer_offline("the backend is unreachable (HTTPRequest result %d)" % result)
		return
	if response_code != 200:
		_answer_offline("the backend answered HTTP %d" % response_code)
		return
	var json: JSON = JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK:
		_answer_offline("the backend's answer is not valid JSON")
		return
	var checked: Dictionary = validator().validate_response(json.data, last_context, last_question)
	if not bool(checked["ok"]):
		_answer_offline("the backend's answer failed validation: %s" % checked["error"])
		return
	_emit(checked, false)


func _answer_offline(reason: String) -> void:
	last_failure = reason
	print("AssistantClient: %s; Godot's offline assistant answers." % reason)
	var raw: Dictionary = offline_assistant().answer(last_question, last_context)
	var checked: Dictionary = validator().validate_response(raw, last_context, last_question)
	if not bool(checked["ok"]):
		# Never expected: the offline answer is built in the schema's shape. Say nothing rather
		# than show an unvalidated answer.
		push_warning("AssistantClient: the offline answer failed validation: %s" % checked["error"])
		checked = {"message": OfflineAssistant.NOT_SUPPORTED, "citations": [], "commands": [], "rejected": [], "provider": OfflineAssistant.PROVIDER}
	checked["provider"] = OfflineAssistant.PROVIDER
	_emit(checked, true)


func _emit(checked: Dictionary, offline: bool) -> void:
	busy = false
	set_process(false)
	var answer: Dictionary = {
		"message": str(checked["message"]),
		"citations": checked["citations"],
		"commands": checked["commands"],
		"rejected": checked["rejected"],
		"provider": str(checked["provider"]),
		"offline": offline,
	}
	last_answer = answer
	answered.emit(answer)
	EventBus.assistant_answered.emit(answer)


## Cancels the request in flight (if any): its answer would belong to another level or lane.
func _drop(reason: String) -> void:
	if not busy:
		return
	if _http != null:
		_http.cancel_request()
	busy = false
	set_process(false)
	print("AssistantClient: answer dropped: %s" % reason)
	dropped.emit(last_question, reason)


func _on_settings_changed() -> void:
	if Config.assistance_level == _level and Config.reveal_root_cause == _reveal:
		return
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	_drop("the assistance level or the reveal toggle changed while the assistant was answering; ask again")


func _on_session_started(_mode: StringName, _level_name: StringName, _scenario: String) -> void:
	_drop("a new session started while the assistant was answering; ask again")


func _on_lane_reset() -> void:
	_drop("the lane was rebuilt while the assistant was answering; ask again")


func _refuse(question: String, reason: String) -> void:
	push_warning("AssistantClient: question refused: %s" % reason)
	refused.emit(question, reason)


func _lane() -> LaneController:
	if lane_controller != null and is_instance_valid(lane_controller):
		return lane_controller
	if not is_inside_tree():
		return null
	return LaneController.find(get_tree())


func _on_camera_target_changed(component_id: StringName) -> void:
	_camera_target = String(component_id)


func _on_selection_changed(component_id: StringName) -> void:
	_selection = String(component_id)


func _on_tool_changed(tool: StringName) -> void:
	_tool = String(tool)


func _on_player_role_changed(role: StringName) -> void:
	_role = role
