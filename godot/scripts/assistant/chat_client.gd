class_name ChatClient
extends Node
## Asks the backend's assistant (POST /api/v1/chat/stream) and hands on its answer while it grows.
##
## The connection is polled once per frame and never waited for, so neither the picture nor the
## simulation is held up. One question at a time: an answer always belongs to the question that was
## asked last.
##
## The client only reads. It sends the question, the conversation it belongs to and the game's own
## context snapshot (AssistanceFilter has removed what the assistance level hides). What comes back is
## told as events and shown by the panel. An action in it is checked again by AssistantActions.
##
## An answer belongs to the assistance level, the session and the lane it was asked for. When one of
## them changes the answer is dropped, and the next question begins a new conversation: what was said at
## the Beginner level must not reach an Expert through the assistant's memory.
##
## It is only used while the telemetry link to the backend stands. Otherwise, and after a failure, the
## panel asks AssistantClient, which works without a backend too.

## The backend took the question.
signal began(question: String)
## One event of the answer: plan, notice, evidence, statement, action, follow_up or done.
signal told(event: StringName, data: Dictionary)
## The answer is complete (problem == "") or broke off.
signal ended(question: String, problem: String)
signal dropped(question: String, reason: String)
## The backend's model, or its absence, became known.
signal service_changed
## The stored conversations were deleted, or not all of them could be.
signal forgotten(done: bool)

const GROUP: StringName = &"chat_client"
const STREAM: String = "/api/v1/chat/stream"
const CHAT: String = "/api/v1/chat/%s"
const PAGE: String = "/api/v1/documents/%s/pages/%s"
const HEALTH: String = "/health"
const TOKEN: String = "BOWLINGSIM_API_TOKEN"
const CONNECT_S: float = 2.0
## Until the first event, and between two events. The language model may take its time for the first word.
const SILENCE_S: float = 45.0
const WHOLE_ANSWER_S: float = 100.0
const LOOK_AGAIN_S: float = 20.0
## It is not running, or it went away before it took the question.
const NOBODY: String = "the backend is not reachable"
## It is there and would answer a moment later.
const CROWDED: Dictionary[int, String] = {429: "too many questions in one minute", 503: "too many questions are being answered at the moment"}

enum { IDLE, CONNECTING, ASKING, READING }

## Tests and tools set these before the node enters the tree.
var forced: bool = false
var url_override: String = ""

var busy: bool = false
var last_question: String = ""
## The conversation the next question goes on with, "" for a new one.
var chat_id: String = ""
## Who writes the answers, from /health: {"provider", "model"}. A provider "records" means that no language model is connected.
var service: Dictionary = {}

var _http: HTTPClient = HTTPClient.new()
var _events: EventStream = null
var _step: int = IDLE
var _body: String = ""
var _host: String = ""
var _port: int = 80
var _secure: bool = false
var _step_ends: int = 0
var _answer_ends: int = 0
var _level: StringName = &""
var _reveal: bool = false
var _health: HTTPRequest = null
var _delete: HTTPRequest = null
var _look_in: float = 0.0
var _to_forget: PackedStringArray = PackedStringArray()
var _all_forgotten: bool = true


func _enter_tree() -> void:
	add_to_group(GROUP)
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	Config.settings_changed.connect(_on_settings_changed)
	EventBus.session_started.connect(_on_session_started)
	EventBus.lane_reset.connect(_on_lane_reset)


func _exit_tree() -> void:
	_http.close()
	busy = false
	Config.settings_changed.disconnect(_on_settings_changed)
	EventBus.session_started.disconnect(_on_session_started)
	EventBus.lane_reset.disconnect(_on_lane_reset)


func _ready() -> void:
	# The player may pause the machines and go on reading.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_health = HTTPRequest.new()
	_health.name = "Health"
	_health.timeout = 5.0
	add_child(_health)
	_health.request_completed.connect(_on_health)
	_delete = HTTPRequest.new()
	_delete.name = "Delete"
	_delete.timeout = 5.0
	add_child(_delete)
	_delete.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _content: PackedByteArray) -> void:
		_next_to_forget(result == HTTPRequest.RESULT_SUCCESS and code in [204, 404]))


static func find(tree: SceneTree) -> ChatClient:
	return tree.get_first_node_in_group(GROUP) as ChatClient


func base_url() -> String:
	return (url_override if not url_override.is_empty() else Config.backend_url).strip_edges().trim_suffix("/")


## Whether a question can go to the backend now.
func is_ready_to_ask() -> bool:
	if base_url().is_empty():
		return false
	if forced:
		return true
	var link: TelemetryClient = TelemetryClient.find(get_tree()) if is_inside_tree() else null
	return link != null and link.is_connected_to_backend()


## The name of the language model that writes the answers, "" when there is none or it is not known yet.
func model_name() -> String:
	return str(service.get("model", "")) if str(service.get("provider", "records")) != "records" and service.get("model") != null else ""


## Sends a question. False when it cannot be sent; nothing is told then.
func ask(question: String, context: Dictionary) -> bool:
	var text: String = question.strip_edges().left(AssistantClient.MAX_QUESTION_CHARS)
	if busy or text.is_empty() or not is_ready_to_ask() or not _read_url():
		return false
	var asked: Dictionary = {"question": text, "context": context if not context.is_empty() else null}
	if not chat_id.is_empty():
		asked["chat_id"] = chat_id
	# The backend may hear of several games. The present is that of this one.
	var recorder: TelemetryRecorder = TelemetryRecorder.find(get_tree())
	if recorder != null and recorder.session.has("id"):
		asked["session_id"] = recorder.session["id"]
	_body = JSON.stringify(asked)
	last_question = text
	_events = EventStream.new()
	_http.close()
	if _http.connect_to_host(_host, _port, TLSOptions.client() if _secure else null) != OK:
		return false
	busy = true
	_go(CONNECTING, CONNECT_S)
	_answer_ends = Time.get_ticks_msec() + int(WHOLE_ANSWER_S * 1000.0)
	return true


## Stops the answer that is being written. What has been told so far stays.
func stop() -> void:
	if busy:
		_end("stopped")


## The next question begins a new conversation. The old one stays stored.
func begin_new() -> void:
	chat_id = ""


## Deletes conversations at the backend, one after the other, and begins a new one.
func forget(chats: PackedStringArray) -> void:
	begin_new()
	var idle: bool = _to_forget.is_empty()
	_to_forget.append_array(chats)
	if idle and not _to_forget.is_empty():
		_all_forgotten = true
		_forget_first()


func _forget_first() -> void:
	if _delete.request(base_url() + CHAT % _to_forget[0].uri_encode(), headers(), HTTPClient.METHOD_DELETE) != OK:
		_next_to_forget(false)


func _next_to_forget(done: bool) -> void:
	_all_forgotten = _all_forgotten and done
	_to_forget.remove_at(0)
	if _to_forget.is_empty():
		forgotten.emit(_all_forgotten)
	else:
		_forget_first.call_deferred()


## A request header for every call to the backend.
static func headers() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray(["Content-Type: application/json"])
	var token: String = OS.get_environment(TOKEN)
	if not token.is_empty():
		result.append("Authorization: Bearer " + token)
	return result


func _process(delta: float) -> void:
	_look_in -= delta / maxf(0.001, Engine.time_scale)
	if _look_in <= 0.0:
		_look_in = LOOK_AGAIN_S if not service.is_empty() else 2.0
		if is_ready_to_ask() and _health.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
			_health.request(base_url() + HEALTH, headers())
	if busy:
		_poll()


func _poll() -> void:
	_http.poll()
	var status: int = _http.get_status()
	if Time.get_ticks_msec() > mini(_step_ends, _answer_ends):
		_end("the assistant did not answer in time")
		return
	match _step:
		CONNECTING:
			if status == HTTPClient.STATUS_CONNECTED:
				var sent: PackedStringArray = headers()
				sent.append("Accept: text/event-stream")
				if _http.request(HTTPClient.METHOD_POST, STREAM, sent, _body) != OK:
					_end("the question could not be sent")
					return
				_go(ASKING, SILENCE_S)
			elif not status in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
				_end(NOBODY)
		ASKING:
			if status == HTTPClient.STATUS_REQUESTING:
				return
			if not _http.has_response() or not status in [HTTPClient.STATUS_BODY, HTTPClient.STATUS_CONNECTED]:
				_end(NOBODY)
				return
			var code: int = _http.get_response_code()
			if code != 200:
				_end(CROWDED.get(code, "the backend answered HTTP %d" % code))
				return
			_go(READING, SILENCE_S)
			began.emit(last_question)
		READING:
			_read()


func _read() -> void:
	# Several short events can arrive in one frame.
	for _turn: int in 16:
		if _http.get_status() != HTTPClient.STATUS_BODY:
			break
		var part: PackedByteArray = _http.read_response_body_chunk()
		if part.is_empty():
			break
		_go(READING, SILENCE_S)
		for event: Dictionary in _events.feed(part):
			_tell(event["name"], event["data"])
			# A listener may have stopped the answer.
			if not busy:
				return
		_http.poll()
	if not _events.problem.is_empty():
		_end(_events.problem)
	elif _http.get_status() != HTTPClient.STATUS_BODY:
		_end("the answer ended early")


func _tell(event: StringName, data: Dictionary) -> void:
	match event:
		&"plan":
			chat_id = str(data.get("chat_id", ""))
		&"error":
			_end(str(data.get("text", "the backend ran into an error")))
			return
	told.emit(event, data)
	if event == &"done":
		_end("")


func _go(step: int, within_s: float) -> void:
	_step = step
	_step_ends = Time.get_ticks_msec() + int(within_s * 1000.0)


func _end(problem: String) -> void:
	_http.close()
	busy = false
	_step = IDLE
	_events = null
	ended.emit(last_question, problem)


func _read_url() -> bool:
	var rest: String = base_url()
	_secure = rest.begins_with("https://")
	if not _secure and not rest.begins_with("http://"):
		return false
	rest = rest.get_slice("://", 1).get_slice("/", 0)
	_host = rest.get_slice(":", 0)
	_port = int(rest.get_slice(":", 1)) if rest.contains(":") else (443 if _secure else 80)
	return not _host.is_empty()


func _on_health(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var json: JSON = JSON.new()
	var known: bool = result == HTTPRequest.RESULT_SUCCESS and code == 200 and json.parse(body.get_string_from_utf8()) == OK and json.data is Dictionary
	var chat: Variant = (json.data as Dictionary).get("chat") if known else null
	var now: Dictionary = chat if chat is Dictionary else {}
	if now != service:
		service = now
		service_changed.emit()


func _drop(reason: String) -> void:
	begin_new()
	if not busy:
		return
	_http.close()
	busy = false
	_step = IDLE
	_events = null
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
