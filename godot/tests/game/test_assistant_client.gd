extends GutTest
## AssistantClient: the AssistanceFilter context goes to POST /assistant/query; the answer is
## validated again in Godot; any failure falls back to Godot's OfflineAssistant; the answer
## names the provider that answered and whether it came from Godot's offline fallback.
##
## Backend ON uses the real FastAPI backend that godot/tests/run_tests.sh starts with the offline
## provider forced (BOWLINGSIM_TEST_BACKEND_URL). Without that variable (BOWLINGSIM_NO_BACKEND=1)
## that one test is marked pending, never silently passed. Backend OFF uses a dead localhost port;
## timeout, HTTP errors, invalid JSON and invalid responses use a stub TCP server in this test.

const DEAD_URL: String = "http://127.0.0.1:1"
const TEST_BACKEND_ENV: String = "BOWLINGSIM_TEST_BACKEND_URL"
const WAIT_MS: int = 60000
## Keys that exist only inside the core (hidden fault data); none may ever leave Godot.
const HIDDEN_KEYS: Array[String] = ["actual_fault", "fault_status", "hidden", "hidden_state", "draw_log", "draws", "variant_index", "chosen_cause", "faults"]

var lane: LaneController = null
var client: AssistantClient = null
var answers: Array[Dictionary] = []
var bus_answers: Array[Dictionary] = []
var refusals: Array[String] = []
var drops: Array[String] = []
var server: TCPServer = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(false)
	answers = []
	bus_answers = []
	refusals = []
	drops = []
	EventBus.assistant_answered.connect(_on_bus_answer)


func after_each() -> void:
	EventBus.assistant_answered.disconnect(_on_bus_answer)
	if server != null:
		server.stop()
		server = null
	lane = null
	client = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(false)


func _on_bus_answer(answer: Dictionary) -> void:
	bus_answers.append(answer)


func _on_answer(answer: Dictionary) -> void:
	answers.append(answer)


func _on_refused(_question: String, reason: String) -> void:
	refusals.append(reason)


func _on_dropped(_question: String, reason: String) -> void:
	drops.append(reason)


## A lane with an unconfirmed J1 (the CPU stopped, nothing inspected) and a client on it.
func _setup(url: String) -> void:
	lane = LaneController.new()
	add_child_autofree(lane)
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J1")
	assert_eq(lane.confirmed_root_cause(), {}, "the cause is not confirmed")
	client = AssistantClient.new()
	client.backend_url_override = url
	client.lane_controller = lane
	add_child_autofree(client)
	client.answered.connect(_on_answer)
	client.refused.connect(_on_refused)
	if client.has_signal(&"dropped"):
		client.connect(&"dropped", _on_dropped)


func _wait_answers(count: int, max_ms: int = WAIT_MS) -> void:
	var deadline: int = Time.get_ticks_msec() + max_ms
	while answers.size() < count and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _ask_and_wait(question: String, max_ms: int = WAIT_MS) -> Dictionary:
	var before: int = answers.size()
	client.ask(question)
	await _wait_answers(before + 1, max_ms)
	assert_eq(answers.size(), before + 1, "one answer for '%s'" % question)
	return answers[-1] if answers.size() > before else {}


## A local TCP server that answers one HTTP request with a canned reply ("" = never answers).
func _start_server() -> String:
	server = TCPServer.new()
	for port: int in range(38710, 38790):
		if server.listen(port, "127.0.0.1") == OK:
			return "http://127.0.0.1:%d" % port
	fail_test("no free local port for the stub server")
	return DEAD_URL


func _serve_once(reply: String) -> void:
	var deadline: int = Time.get_ticks_msec() + WAIT_MS
	while not server.is_connection_available() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not server.is_connection_available():
		return
	var peer: StreamPeerTCP = server.take_connection()
	var received: String = ""
	while Time.get_ticks_msec() < deadline and not received.contains("\r\n\r\n"):
		peer.poll()
		if peer.get_available_bytes() > 0:
			received += peer.get_utf8_string(peer.get_available_bytes())
		await get_tree().process_frame
	if reply.is_empty():
		# Hold the connection open without answering until the client gives up.
		while client != null and client.busy and Time.get_ticks_msec() < deadline:
			peer.poll()
			await get_tree().process_frame
		return
	peer.put_data(reply.to_utf8_buffer())
	for i: int in 30:
		peer.poll()
		await get_tree().process_frame
	peer.disconnect_from_host()


static func _http(status: String, body: String) -> String:
	return "HTTP/1.1 %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [status, body.to_utf8_buffer().size(), body]


static func _sorted(keys: Array) -> Array:
	var result: Array = []
	for key: Variant in keys:
		result.append(str(key))
	result.sort()
	return result


static func _all_keys(value: Variant, out: Array[String]) -> void:
	if value is Dictionary:
		for key: Variant in value:
			out.append(str(key))
			_all_keys((value as Dictionary)[key], out)
	elif value is Array:
		for item: Variant in value:
			_all_keys(item, out)


func test_backend_on_answers_through_the_backend() -> void:
	var url: String = OS.get_environment(TEST_BACKEND_ENV)
	if url.is_empty():
		pending("%s is not set (BOWLINGSIM_NO_BACKEND=1): the backend-on path was not run" % TEST_BACKEND_ENV)
		return
	_setup(url)
	var meaning: Dictionary = await _ask_and_wait("What does this code mean?")
	assert_eq(meaning.get("provider"), "offline_fallback", "the backend's offline provider answered")
	assert_eq(meaning.get("offline"), false, "not Godot's fallback")
	assert_eq(client.last_failure, "")
	assert_string_contains(str(meaning.get("message", "")), "J1")
	assert_false((meaning.get("citations", []) as Array).is_empty(), "the backend cites its sources")
	assert_eq(meaning.get("rejected"), [], "Godot accepts every command the backend validated")
	var inspect: Dictionary = await _ask_and_wait("What should I inspect first?")
	assert_eq(inspect.get("provider"), "offline_fallback")
	assert_eq(inspect.get("rejected"), [], "both validators agree on the level's commands")
	var types: Array = (inspect.get("commands", []) as Array).map(func(c: Dictionary) -> String: return str(c["type"]))
	assert_true(types.has("highlight"), "beginner: suspects highlighted (%s)" % JSON.stringify(inspect))
	assert_eq(bus_answers.size(), 2, "every answer also goes out on the EventBus")
	# Godot's second validation agrees with the backend's at every level (same gating rules).
	for level: StringName in Config.LEVELS:
		Config.set_assistance_level(level)
		for question: String in ["What should I inspect first?", "What's next?", "Where is the TS1 switch?", "How does this normally work?", "Highlight possible causes"]:
			var reply: Dictionary = await _ask_and_wait(question)
			assert_eq(reply.get("provider"), "offline_fallback", "%s / %s" % [level, question])
			assert_eq(reply.get("rejected"), [], "%s / %s: %s" % [level, question, JSON.stringify(reply.get("rejected"))])


func test_backend_off_godot_offline_answers() -> void:
	_setup(DEAD_URL)
	var answer: Dictionary = await _ask_and_wait("What does this code mean?")
	assert_eq(answer.get("provider"), OfflineAssistant.PROVIDER, "Godot's offline assistant answered")
	assert_eq(answer.get("offline"), true)
	assert_string_contains(client.last_failure, "unreachable")
	assert_string_contains(str(answer.get("message", "")), "Code J1")
	assert_false((answer.get("citations", []) as Array).is_empty())
	assert_eq(_sorted(answer.keys()), ["citations", "commands", "message", "offline", "provider", "rejected"])
	assert_eq(bus_answers, [answer], "EventBus.assistant_answered carries the same answer")
	assert_false(client.busy)


func test_no_backend_url_answers_offline_at_once() -> void:
	_setup("")
	var saved: String = Config.backend_url
	Config.backend_url = ""
	client.ask("Did I fix it?")
	Config.backend_url = saved
	assert_eq(answers.size(), 1, "answered synchronously")
	assert_eq(answers[0]["offline"], true)
	assert_eq(client.last_request_body, "", "nothing was sent")


func test_context_sent_has_no_hidden_data() -> void:
	_setup(DEAD_URL)
	await _ask_and_wait("What should I inspect first?")
	var json: JSON = JSON.new()
	assert_eq(json.parse(client.last_request_body), OK)
	var body: Dictionary = json.data
	assert_eq(_sorted(body.keys()), ["context", "question"], "exactly the AssistantQuery keys")
	var ctx: Dictionary = body["context"]
	assert_eq(_sorted(ctx.keys()), _sorted(Array(AssistanceFilter.KEYS)), "exactly the AssistanceFilter whitelist")
	assert_eq(ctx["confirmed_root_cause"], null)
	assert_eq(ctx["revealed_fault"], null, "no reveal without the beginner toggle")
	assert_eq(ctx["inspected_components"], [], "no component condition before an inspection")
	var keys: Array[String] = []
	_all_keys(body, keys)
	for hidden: String in HIDDEN_KEYS:
		assert_false(keys.has(hidden), "no hidden key '%s' anywhere in the request" % hidden)
	assert_eq(client.last_context, lane.context_snapshot(client.scene_info()), "the client adds nothing to the filter's snapshot")
	# Expert: no suspects are sent, so no cause id at all leaves Godot (repair_progress lists
	# every documented procedure of the code, whichever cause was drawn).
	Config.set_assistance_level(&"expert")
	await _ask_and_wait("What should I inspect first?")
	assert_eq(json.parse(client.last_request_body), OK)
	var expert_keys: Array[String] = []
	_all_keys(json.data, expert_keys)
	assert_false(expert_keys.has("cause_id"), "no cause is named in the request")
	assert_eq((json.data as Dictionary)["context"]["suspected_causes"], [])
	assert_eq(((json.data as Dictionary)["context"]["repair_progress"] as Array).size(), 3, "all three J1 procedures, not the drawn one")


func test_scene_info_comes_from_the_event_bus() -> void:
	_setup(DEAD_URL)
	EventBus.player_role_changed.emit(&"mechanic")
	EventBus.selection_changed.emit(&"table.switch_ts1")
	EventBus.tool_changed.emit(&"flashlight")
	await _ask_and_wait("Where is it?")
	assert_eq(client.last_context["camera_target"], "table.switch_ts1", "the selection stands in for the camera target")
	assert_eq(client.last_context["selected_tool"], "flashlight")
	assert_eq(client.last_context["player_location"], "mechanic_area")
	EventBus.camera_target_changed.emit(&"table.swing_shaft")
	EventBus.tool_changed.emit(&"")
	await _ask_and_wait("Where is it?")
	assert_eq(client.last_context["camera_target"], "table.swing_shaft")
	assert_eq(client.last_context["selected_tool"], null)


func test_one_request_at_a_time() -> void:
	_setup(DEAD_URL)
	client.ask("What does this code mean?")
	assert_true(client.busy)
	client.ask("What should I inspect first?")
	assert_eq(refusals.size(), 1, "the second question is refused while busy")
	await _wait_answers(1)
	assert_eq(answers.size(), 1)
	assert_eq(client.last_question, "What does this code mean?")
	client.ask("   ")
	assert_eq(refusals.size(), 2, "an empty question is refused")


func test_timeout_falls_back() -> void:
	var url: String = _start_server()
	_setup(url)
	client.timeout_s = 0.5
	_serve_once("")
	var answer: Dictionary = await _ask_and_wait("What does this code mean?", 10000)
	assert_eq(answer.get("offline"), true)
	assert_string_contains(client.last_failure, "did not answer")


func test_http_error_falls_back() -> void:
	var url: String = _start_server()
	_setup(url)
	_serve_once(_http("500 Internal Server Error", "{\"detail\": \"boom\"}"))
	var answer: Dictionary = await _ask_and_wait("What does this code mean?")
	assert_eq(answer.get("offline"), true)
	assert_string_contains(client.last_failure, "HTTP 500")


func test_invalid_json_falls_back() -> void:
	var url: String = _start_server()
	_setup(url)
	_serve_once(_http("200 OK", "this is not json"))
	var answer: Dictionary = await _ask_and_wait("What does this code mean?")
	assert_eq(answer.get("offline"), true)
	assert_string_contains(client.last_failure, "not valid JSON")


func test_response_failing_validation_falls_back() -> void:
	var url: String = _start_server()
	_setup(url)
	_serve_once(_http("200 OK", JSON.stringify({"message": "Fixed!", "citations": [], "commands": "highlight everything red", "provider": "rogue"})))
	var answer: Dictionary = await _ask_and_wait("Did I fix it?")
	assert_eq(answer.get("offline"), true)
	assert_eq(answer.get("provider"), OfflineAssistant.PROVIDER, "the rogue provider's answer is not shown")
	assert_string_contains(client.last_failure, "failed validation")


func test_bad_commands_dropped_from_a_valid_backend_answer() -> void:
	var url: String = _start_server()
	_setup(url)
	_serve_once(_http("200 OK", JSON.stringify({
		"message": "Look at the swing shafts.",
		"citations": [{"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12}],
		"commands": [
			{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "confirmed"},
			{"type": "set_component_state", "component_id": "table.swing_shaft", "obstruction": "none"},
			{"type": "clear_highlights"},
		],
		"provider": "stub_provider",
	})))
	var answer: Dictionary = await _ask_and_wait("What should I inspect first?")
	assert_eq(answer.get("offline"), false)
	assert_eq(answer.get("provider"), "stub_provider", "the answering provider is shown")
	assert_eq(answer.get("commands"), [{"type": "clear_highlights"}])
	assert_eq((answer.get("rejected", []) as Array).size(), 2)
	assert_eq(answer.get("citations"), [{"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12}])


func test_no_lane_refuses() -> void:
	client = AssistantClient.new()
	add_child_autofree(client)
	client.refused.connect(_on_refused)
	client.ask("What does this code mean?")
	assert_eq(refusals.size(), 1)
	assert_string_contains(refusals[0], "no lane")


## T3-HR-2 / F4: an answer validated for one level, session or lane never runs on another. A real
## level change, a reveal toggle change or a new lane drops the request in flight at once; a
## settings change that changes neither (mode, same level) does not.
func test_level_or_lane_change_drops_the_answer_in_flight() -> void:
	var url: String = _start_server()
	_setup(url)
	client.timeout_s = 3.0
	_serve_once("")
	client.ask("What should I inspect first?")
	assert_true(client.busy, "the request is out")
	await wait_seconds(0.3)
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.game_mode)
	assert_true(client.busy, "a settings change that keeps the level keeps the request")
	Config.set_assistance_level(&"expert")
	assert_false(client.busy, "the level changed: the request is dropped at once")
	assert_eq(drops.size(), 1, "the drop is reported")
	await wait_seconds(0.5)
	await _wait_answers(1, 4000)
	assert_eq(answers.size(), 0, "no answer for the old level arrives")
	assert_eq(bus_answers.size(), 0, "no commands reach the runner")
	# A new lane (session start, loaded save) drops a request the same way.
	_serve_once("")
	client.ask("What should I inspect first?")
	assert_true(client.busy)
	await wait_seconds(0.3)
	EventBus.lane_reset.emit()
	assert_false(client.busy, "a new lane drops the request")
	assert_eq(drops.size(), 2)
	await _wait_answers(1, 4000)
	assert_eq(answers.size(), 0)
