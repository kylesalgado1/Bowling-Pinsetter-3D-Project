class_name StopList
extends HTTPRequest
## The past stops of one lane: from the backend's history of every session, or from this session alone
## while the history is away. It only reads, and nothing waits for it.

signal changed

const PATH: String = "/api/v1/lanes/%d/faults?limit=%d"
const MAX_STOPS: int = 100

## Newest first: {code, title, at, here, repaired_ms}. `here` is true for this session, repaired_ms is the
## simulated time until a restart proved the repair, or -1.
var stops: Array[Dictionary] = []
var lane: int = 0
## False while the first answer is on its way.
var known: bool = false
## Whether this is the history of every session, and whether that holds more than the list.
var whole: bool = false
var more: bool = false


func _init() -> void:
	name = "StopList"
	timeout = 5.0
	# The history can be read while the machines are paused.
	process_mode = PROCESS_MODE_ALWAYS


func _ready() -> void:
	request_completed.connect(_on_answer)


func look(which: int) -> void:
	if which != lane:
		lane = which
		known = false
		stops.clear()
	cancel_request()
	var chat: ChatClient = ChatClient.find(get_tree())
	if chat == null or not chat.is_ready_to_ask() or request(chat.base_url() + PATH % [lane, MAX_STOPS], ChatClient.headers()) != OK:
		_take_this_session()


func _on_answer(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var json: JSON = JSON.new()
	if result != RESULT_SUCCESS or code != 200 or json.parse(body.get_string_from_utf8()) != OK or not json.data is Dictionary:
		_take_this_session()
		return
	var recorder: TelemetryRecorder = TelemetryRecorder.find(get_tree())
	var session: String = str(recorder.session.get("id", "")) if recorder != null else ""
	var found: Dictionary = json.data
	stops.clear()
	for row: Variant in found.get("faults", []):
		if not row is Dictionary:
			continue
		var until: Variant = (row as Dictionary).get("resolved_sim_ms")
		stops.append({
			"code": str(row.get("code", "")), "title": str(row.get("title", "")), "here": str(row.get("session_id")) == session,
			# The backend tells times in UTC, with fractions of a second that the engine does not read.
			"at": float(Time.get_unix_time_from_datetime_string(str(row.get("recorded_at", "")).left(19))),
			"repaired_ms": int(until) - int(row.get("sim_ms", 0)) if until != null else -1,
		})
	whole = true
	more = bool(found.get("more", false))
	known = true
	changed.emit()


func _take_this_session() -> void:
	var recorder: TelemetryRecorder = TelemetryRecorder.find(get_tree())
	stops.clear()
	for event: Dictionary in recorder.events if recorder != null else []:
		if int(event["lane"]) != lane:
			continue
		if event["kind"] == "fault":
			stops.push_front({"code": str(event["code"]), "title": "", "at": float(event["at"]), "here": true, "repaired_ms": -1, "ms": int(event["ms"])})
		elif event["kind"] == "verification" and event["status"] == "passed":
			for stop: Dictionary in stops:
				if stop["code"] == event["code"] and int(stop["repaired_ms"]) < 0:
					stop["repaired_ms"] = int(event["ms"]) - int(stop["ms"])
	whole = false
	more = false
	known = true
	changed.emit()


## How often each code stands in the list, the most frequent first: "J1 ×12, EJ ×3".
func by_code() -> String:
	var counts: Dictionary[String, int] = {}
	for stop: Dictionary in stops:
		counts[stop["code"]] = counts.get(stop["code"], 0) + 1
	var codes: Array[String] = counts.keys()
	codes.sort_custom(func(a: String, b: String) -> bool: return counts[a] > counts[b] or (counts[a] == counts[b] and a < b))
	var words: PackedStringArray = PackedStringArray()
	for code: String in codes:
		words.append("%s ×%d" % [code, counts[code]])
	return ", ".join(words)
