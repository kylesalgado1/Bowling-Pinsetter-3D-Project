class_name TelemetryClient
extends Node
## Sends what the recorder notes to the backend, and never makes the game wait for it.
##
## The main thread does two cheap things: it puts each entry into a queue, and once a second it copies
## what the four machines show. The slow work (JSON, the connection, the answer) happens on one thread
## of its own. The queue holds MAX_QUEUE entries; while the backend is away longer than that lasts, the
## oldest entries go and are counted. Entries keep their ids, so sending one twice stores it once.
## Nothing the backend says comes back into the simulation.
##
## BOWLINGSIM_TELEMETRY=0 switches it off. A headless run (tests, traces) only sends with
## BOWLINGSIM_TELEMETRY=1. BOWLINGSIM_API_TOKEN is sent when it is set in the environment; it is
## only needed for a backend on another computer.

const GROUP: StringName = &"telemetry_client"
const SWITCH: String = "BOWLINGSIM_TELEMETRY"
const TOKEN: String = "BOWLINGSIM_API_TOKEN"
const PATH: String = "/api/v1/telemetry"
const MAX_QUEUE: int = 4096
## The backend takes at most 500 entries in one batch.
const MAX_BATCH: int = 400
const BEAT_S: float = 1.0
const CONNECT_MS: int = 1500
const ANSWER_MS: int = 5000
## How long to leave the backend alone after one, two, three… failures in a row.
const PAUSES_MS: Array[int] = [500, 1000, 2000, 5000, 15000]
## When the game closes, the last entries get this long to leave.
const LAST_WORD_MS: int = 400
## These go out at once, so that a question about a stop finds it stored.
const URGENT: Array[String] = ["state", "fault", "step", "verification", "clock"]
## An abandoned session with nothing but these entries is not worth a row.
const OPENING: Array[String] = ["session", "snapshot"]

enum { OFF, WAITING, CONNECTED, AWAY }

## Set before the node enters the tree. Tests use it to send from a headless run.
var forced: bool = false
var url: String = ""

var _recorder: TelemetryRecorder = null
var _lane: LaneController = null
var _floor: BowlingLane = null
var _wait: float = 0.0
var _host: String = ""
var _port: int = 80
var _secure: bool = false
var _headers: PackedStringArray = PackedStringArray()

var _thread: Thread = null
var _bell: Semaphore = Semaphore.new()
# Everything below is shared with the thread and only touched while _lock is held.
var _lock: Mutex = Mutex.new()
var _queue: Array[Dictionary] = []
# Entries taken from the queue that the backend has not confirmed yet.
var _on_the_way: int = 0
var _sessions: Dictionary[String, Dictionary] = {}
var _view: Dictionary = {}
var _dropped: int = 0
var _sent: int = 0
var _refused: int = 0
var _state: int = OFF
var _error: String = ""
var _stopping: bool = false
var _give_up_ms: int = 0


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> TelemetryClient:
	return tree.get_first_node_in_group(GROUP) as TelemetryClient


static func wanted() -> bool:
	var set_to: String = OS.get_environment(SWITCH)
	return set_to == "1" if DisplayServer.get_name() == "headless" else set_to != "0"


## Listens to a recorder. Call it before the recorder starts, so that the first session is complete.
func follow(recorder: TelemetryRecorder, hall: BowlingLane) -> void:
	_recorder = recorder
	_floor = hall
	_lane = hall.controller
	if not (forced or wanted()) or not _read_url(url if not url.is_empty() else Config.backend_url):
		set_process(false)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	_state = WAITING
	_recorder.event_added.connect(_on_event)
	_thread = Thread.new()
	_thread.start(_work, Thread.PRIORITY_LOW)


## {state, sent, waiting, dropped, refused, error}, for the instruments.
func report() -> Dictionary:
	_lock.lock()
	var result: Dictionary = {"state": _state, "sent": _sent, "waiting": _queue.size() + _on_the_way, "dropped": _dropped, "refused": _refused, "error": _error}
	_lock.unlock()
	return result


func is_connected_to_backend() -> bool:
	return int(report()["state"]) == CONNECTED


func _read_url(address: String) -> bool:
	var rest: String = address.strip_edges().trim_suffix("/")
	_secure = rest.begins_with("https://")
	if not _secure and not rest.begins_with("http://"):
		return false
	rest = rest.get_slice("://", 1).get_slice("/", 0)
	_host = rest.get_slice(":", 0)
	_port = int(rest.get_slice(":", 1)) if rest.contains(":") else (443 if _secure else 80)
	_headers = PackedStringArray(["Content-Type: application/json", "Accept: application/json"])
	var token: String = OS.get_environment(TOKEN)
	if not token.is_empty():
		_headers.append("Authorization: Bearer " + token)
	return not _host.is_empty()


# --- Main thread --------------------------------------------------------------------------------

func _on_event(event: Dictionary) -> void:
	_lock.lock()
	if event["kind"] == "session":
		# Sessions that have nothing left to send are forgotten. A batch on its way has its own copy.
		var waiting: Dictionary[String, bool] = {}
		for entry: Dictionary in _queue:
			waiting[str(entry["session_id"])] = true
		for old: String in _sessions.keys():
			if not waiting.has(old):
				_sessions.erase(old)
		_sessions[str(event["session_id"])] = _recorder.session.duplicate()
	if _queue.size() + _on_the_way >= MAX_QUEUE:
		_queue.pop_front()
		_dropped += 1
	_queue.append(event)
	var ring: bool = _queue.size() == MAX_BATCH or URGENT.has(event["kind"])
	_lock.unlock()
	if ring:
		_bell.post()


func _process(delta: float) -> void:
	# Real seconds, whatever the simulation's speed is.
	_wait -= delta / maxf(0.001, Engine.time_scale)
	if _wait <= 0.0:
		_wait = BEAT_S
		look()


## Copies what the machines show now and sends it.
func look() -> void:
	if _thread == null:
		return
	var seen: Dictionary = {
		"session_id": _recorder.session["id"], "sim_ms": _recorder.now_ms(), "paused": get_tree().paused, "rate": Engine.time_scale,
		"lanes": range(1, TelemetryRecorder.LANES + 1).map(_lane_view),
	}
	_lock.lock()
	_view = seen
	_lock.unlock()
	_bell.post()


func _lane_view(number: int) -> Dictionary:
	var record: TelemetryRecorder.LaneRecord = _recorder.lane(number)
	var shown: Dictionary = MachineStatus.facts(_lane, number, _floor.cycles[number - 1].waiting_holders())
	var contacts: Dictionary[String, bool] = {}
	for id: StringName in record.edges:
		contacts[String(id)] = (record.edges[id][-1] as Array)[1]
	var drives: Dictionary[String, bool] = {}
	for drive: StringName in TelemetryRecorder.DRIVES:
		drives[String(drive)] = _recorder.is_running(number, drive)
	return {
		"lane": number, "state": String(shown["state"]), "status": String(MachineStatus.of(shown)), "display": shown["code"],
		"isolated": shown["isolated"], "case_open": shown["case_open"], "case_code": _lane.case_code(number), "verification": String(shown["verification"]),
		"contacts": contacts, "drives": drives, "cycles": record.full_cycles, "mean_cycle_ms": _recorder.mean_cycle_ms(number),
		"stops": _recorder.stop_count(number), "availability": _recorder.availability(number),
	}


func _exit_tree() -> void:
	if _recorder != null and is_instance_valid(_recorder) and _recorder.event_added.is_connected(_on_event):
		_recorder.event_added.disconnect(_on_event)
	if _thread == null:
		return
	_lock.lock()
	_stopping = true
	_give_up_ms = Time.get_ticks_msec() + (LAST_WORD_MS if _state == CONNECTED else 0)
	_lock.unlock()
	_bell.post()
	_thread.wait_to_finish()
	_thread = null


# --- The sending thread -------------------------------------------------------------------------

func _work() -> void:
	var http: HTTPClient = HTTPClient.new()
	var pending: Dictionary = {}
	var failures: int = 0
	var next_try_ms: int = 0
	while true:
		_bell.wait()
		while _bell.try_wait():
			pass
		var closing: bool = _is_stopping()
		if closing and failures > 0:
			break
		if Time.get_ticks_msec() < next_try_ms:
			continue
		# One round sends everything that waits.
		while true:
			if pending.is_empty():
				pending = _next_batch()
			if pending.is_empty() or (closing and Time.get_ticks_msec() > _give_up_ms):
				break
			var problem: String = _post(http, pending)
			if problem.is_empty():
				failures = 0
				pending = {}
				continue
			next_try_ms = Time.get_ticks_msec() + PAUSES_MS[mini(failures, PAUSES_MS.size() - 1)]
			failures += 1
			http.close()
			_say(AWAY, problem)
			break
		if closing:
			break
	http.close()


func _is_stopping() -> bool:
	_lock.lock()
	var result: bool = _stopping
	_lock.unlock()
	return result


func _say(state: int, problem: String = "", sent: int = 0, refused: int = 0) -> void:
	_lock.lock()
	_state = state
	_error = problem
	if state == CONNECTED:
		_on_the_way = 0
	_sent += sent
	_refused += refused
	_lock.unlock()


## The next batch: entries of one session, or only the machines' present state. {} when nothing is due.
func _next_batch() -> Dictionary:
	_lock.lock()
	var seen: Dictionary = _view
	_view = {}
	var entries: Array[Dictionary] = []
	var id: String = str(seen.get("session_id", ""))
	while not _queue.is_empty():
		id = str(_queue[0]["session_id"])
		var count: int = 0
		var opening: bool = true
		while count < mini(_queue.size(), MAX_BATCH) and _queue[count]["session_id"] == id:
			opening = opening and OPENING.has(_queue[count]["kind"])
			count += 1
		var over: bool = count < _queue.size() and _queue[count]["session_id"] != id
		entries = _queue.slice(0, count)
		_queue = _queue.slice(count)
		if not (opening and over):
			break
		entries = []
		_sessions.erase(id)
	var session: Dictionary = _sessions.get(id, {})
	if seen.get("session_id", id) != id:
		# The machines' state belongs to the newer session. It goes with the next batch.
		_view = seen
		seen = {}
	var dropped: int = _dropped
	_on_the_way = entries.size()
	_lock.unlock()
	if session.is_empty() or (entries.is_empty() and seen.is_empty()):
		return {}
	return {
		"session": session, "sent_at": Time.get_unix_time_from_system(), "sim_ms": seen.get("sim_ms", entries[-1]["ms"] if not entries.is_empty() else 0),
		"paused": seen.get("paused", false), "rate": seen.get("rate", 1.0), "dropped": dropped, "lanes": seen.get("lanes", []), "events": entries,
	}


## Sends one batch. "" when the backend took it, or when it never will (a batch it calls malformed is
## counted and not repeated); otherwise why it has to be sent again.
func _post(http: HTTPClient, batch: Dictionary) -> String:
	if http.get_status() != HTTPClient.STATUS_CONNECTED:
		http.close()
		var started: Error = http.connect_to_host(_host, _port, TLSOptions.client() if _secure else null)
		if started != OK:
			return "no connection (%s)" % error_string(started)
		_wait_for(http, [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING], CONNECT_MS)
		if http.get_status() != HTTPClient.STATUS_CONNECTED:
			return "the backend is not reachable at %s:%d" % [_host, _port]
	var asked: Error = http.request(HTTPClient.METHOD_POST, PATH, _headers, JSON.stringify(batch))
	if asked != OK:
		return "the request could not start (%s)" % error_string(asked)
	_wait_for(http, [HTTPClient.STATUS_REQUESTING], ANSWER_MS)
	# has_response() alone still tells of the answer before, when the wait ran out.
	if not [HTTPClient.STATUS_BODY, HTTPClient.STATUS_CONNECTED].has(http.get_status()) or not http.has_response():
		return "the backend did not answer"
	var code: int = http.get_response_code()
	var body: PackedByteArray = PackedByteArray()
	var until: int = Time.get_ticks_msec() + ANSWER_MS
	while http.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < until and body.size() < 65536:
		http.poll()
		var part: PackedByteArray = http.read_response_body_chunk()
		if part.is_empty():
			OS.delay_msec(1)
		body.append_array(part)
	if http.get_status() == HTTPClient.STATUS_BODY:
		http.close()
	var count: int = (batch["events"] as Array).size()
	if code == 200:
		var answer: Variant = JSON.parse_string(body.get_string_from_utf8())
		var refused: int = int((answer as Dictionary).get("rejected", 0)) if answer is Dictionary else 0
		if refused > 0:
			print("TelemetryClient: the backend refused %d entries: %s" % [refused, (answer as Dictionary).get("reasons", [])])
		_say(CONNECTED, "", count - refused, refused)
		return ""
	if code in [400, 413, 422]:
		print("TelemetryClient: the backend refused a batch of %d entries (HTTP %d)." % [count, code])
		_say(CONNECTED, "a batch was refused (HTTP %d)" % code, 0, count)
		return ""
	return "the backend answered HTTP %d" % code


## Polls until the client leaves the given states or the time is up. Closing the game cuts it short.
func _wait_for(http: HTTPClient, states: Array[int], limit_ms: int) -> void:
	var until: int = Time.get_ticks_msec() + limit_ms
	while states.has(http.get_status()):
		http.poll()
		var now: int = Time.get_ticks_msec()
		if now > until or (_is_stopping() and now > _give_up_ms):
			return
		OS.delay_msec(2)
