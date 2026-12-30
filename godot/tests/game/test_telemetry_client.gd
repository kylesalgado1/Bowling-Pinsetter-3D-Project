extends GutTest
## The telemetry client against a small web server inside the test: what it sends, what it does when
## the backend is slow, broken or missing, and that the game never waits for it.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const HIDDEN_KEYS: Array[String] = ["actual_fault", "fault_status", "hidden", "draw_log", "variant_index", "cause_id", "obstruction", "wear", "probability"]


## Answers POST requests with a fixed status and keeps the bodies.
class Collector extends Node:
	var server: TCPServer = TCPServer.new()
	var status: int = 200
	var silent: bool = false
	var bodies: Array[Dictionary] = []
	var paths: PackedStringArray = PackedStringArray()
	var _open: Array[StreamPeerTCP] = []
	var _texts: Array[String] = []

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		server.listen(0, "127.0.0.1")

	func url() -> String:
		return "http://127.0.0.1:%d" % server.get_local_port()

	func _process(_delta: float) -> void:
		while server.is_connection_available():
			_open.append(server.take_connection())
			_texts.append("")
		for i: int in range(_open.size() - 1, -1, -1):
			_open[i].poll()
			if _open[i].get_status() != StreamPeerTCP.STATUS_CONNECTED:
				_open.remove_at(i)
				_texts.remove_at(i)
				continue
			var ready: int = _open[i].get_available_bytes()
			if ready > 0:
				_texts[i] += _open[i].get_utf8_string(ready)
			if not silent:
				_answer(i)

	func _answer(i: int) -> void:
		var head: int = _texts[i].find("\r\n\r\n")
		if head < 0:
			return
		var length: int = 0
		for line: String in _texts[i].left(head).split("\r\n"):
			if line.to_lower().begins_with("content-length:"):
				length = int(line.get_slice(":", 1))
		if _texts[i].length() < head + 4 + length:
			return
		paths.append(_texts[i].get_slice(" ", 1))
		var batch: Dictionary = JSON.parse_string(_texts[i].substr(head + 4, length))
		_texts[i] = _texts[i].substr(head + 4 + length)
		if status == 200:
			bodies.append(batch)
		var reply: String = JSON.stringify({"accepted": (batch["events"] as Array).size(), "rejected": 0, "storage": "memory", "reasons": []})
		_open[i].put_data(("HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n%s" % [status, reply.length(), reply]).to_utf8_buffer())

	func entries() -> Array[Dictionary]:
		var all: Array[Dictionary] = []
		for body: Dictionary in bodies:
			for event: Dictionary in body["events"]:
				all.append(event)
		return all


var center: BowlingCenter = null
var web: Collector = null
var client: TelemetryClient = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	web = Collector.new()
	add_child_autofree(web)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	_close()
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")


## The way a scene closes it: leaving the tree ends the thread, then the node goes.
func _close() -> void:
	if client != null and is_instance_valid(client):
		remove_child(client)
		client.free()
	client = null


## A second client on the same recorder. The hall's own one is off in a headless run.
func _follow(url: String) -> void:
	client = TelemetryClient.new()
	client.forced = true
	client.url = url
	add_child(client)
	client.follow(center.telemetry, center.lane)


## Waits in real time: the thread's clock is not the engine's.
func _until(done: Callable, limit_ms: int = 8000) -> bool:
	var until: int = Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < until:
		if done.call():
			return true
		await get_tree().process_frame
	return bool(done.call())


func _start(seed_value: int) -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", seed_value), "")


func test_a_headless_run_sends_nothing_unless_it_is_asked() -> void:
	assert_eq(center.telemetry_client.report()["state"], TelemetryClient.OFF)
	assert_false(center.telemetry_client.is_processing())


func test_a_session_arrives_in_order_and_complete() -> void:
	_follow(web.url())
	var sent: Array[Dictionary] = []
	center.telemetry.event_added.connect(func(event: Dictionary) -> void: sent.append(event))
	_start(11)
	center.lane.cycle.run_cycle(1023, true, true)
	await wait_seconds(3.0)
	client.look()
	assert_true(await _until(func() -> bool: return web.entries().size() >= sent.size()), "everything arrived")
	var got: Array[Dictionary] = web.entries()
	assert_gt(got.size(), 10)
	for i: int in sent.size():
		assert_eq(int(got[i]["id"]), int(sent[i]["id"]))
		assert_eq(str(got[i]["kind"]), str(sent[i]["kind"]))
	assert_eq(got[0]["kind"], "session")
	assert_eq(got[1]["kind"], "snapshot")
	assert_true((got[1]["contacts"] as Dictionary).has("table.switch_a"))
	for body: Dictionary in web.bodies:
		for event: Dictionary in body["events"]:
			assert_eq(event["session_id"], (body["session"] as Dictionary)["id"], "a batch never mixes sessions")
	assert_eq(web.paths[0], "/api/v1/telemetry")
	assert_true(await _until(func() -> bool: return int(client.report()["sent"]) == got.size()), "and is counted as sent")
	assert_eq(client.report()["state"], TelemetryClient.CONNECTED)


func test_the_live_view_shows_four_machines_and_nothing_hidden() -> void:
	_follow(web.url())
	_start(12)
	assert_true(center.lane.controller.inject_variant("J1", "ts1_switch_shorted"))
	assert_true(await wait_until(func() -> bool: return center.lane.controller.displayed_code(1) == "J1", 5.0))
	client.look()
	var j1 := func() -> bool: return not web.bodies.is_empty() and not (web.bodies[-1]["lanes"] as Array).is_empty() and web.bodies[-1]["lanes"][0]["display"] == "J1"
	assert_true(await _until(j1), "the stop is on its way at once")
	var lanes: Array = web.bodies[-1]["lanes"]
	assert_eq(lanes.size(), 4)
	assert_eq(lanes[0]["status"], "fault")
	assert_true(lanes[0]["contacts"]["table.switch_ts1"])
	assert_eq((lanes[0]["contacts"] as Dictionary).size(), 27)
	var all: String = JSON.stringify(web.bodies)
	for hidden: String in HIDDEN_KEYS:
		assert_false(all.contains("\"%s\"" % hidden), "no %s leaves the game" % hidden)
	assert_false(all.contains("ts1_switch_shorted"), "and not the cause")


func test_an_empty_session_is_not_sent() -> void:
	web.silent = true
	_follow(web.url())
	_start(13)
	var first: String = center.telemetry.session["id"]
	_start(14)
	_start(15)
	var last: String = center.telemetry.session["id"]
	client._on_event({"id": 90001, "session_id": last, "ms": 5, "at": 1.0, "lane": 1, "kind": "drive", "drive": "table", "running": true})
	web.silent = false
	client.look()
	assert_true(await _until(func() -> bool: return web.entries().any(func(e: Dictionary) -> bool: return int(e["id"]) == 90001)))
	var sessions: Dictionary[String, bool] = {}
	for body: Dictionary in web.bodies:
		sessions[body["session"]["id"]] = true
	assert_true(sessions.has(last))
	assert_lt(sessions.size(), 3, "the sessions that were replaced at once are left out")
	assert_ne(first, last)


func test_a_broken_backend_gets_the_same_entries_again() -> void:
	web.status = 500
	_follow(web.url())
	_start(16)
	client.look()
	assert_true(await _until(func() -> bool: return client.report()["state"] == TelemetryClient.AWAY))
	assert_string_contains(client.report()["error"], "500")
	assert_eq(int(client.report()["sent"]), 0)
	web.status = 200
	var beat := func() -> bool:
		client.look()
		return client.report()["state"] == TelemetryClient.CONNECTED and int(client.report()["waiting"]) == 0
	assert_true(await _until(beat), "it comes back by itself")
	assert_eq(str(web.entries()[0]["kind"]), "session", "and nothing was lost")
	assert_eq(int(client.report()["dropped"]), 0)


func test_no_backend_fills_a_queue_that_ends() -> void:
	_follow("http://127.0.0.1:9")
	_start(17)
	var id: String = center.telemetry.session["id"]
	for i: int in TelemetryClient.MAX_QUEUE + 500:
		client._on_event({"id": 100000 + i, "session_id": id, "ms": i, "at": 1.0, "lane": 1, "kind": "drive", "drive": "table", "running": i % 2 == 0})
	assert_lte(int(client.report()["waiting"]), TelemetryClient.MAX_QUEUE)
	assert_gt(int(client.report()["dropped"]), 90, "the oldest go, and they are counted")
	assert_true(await _until(func() -> bool: return client.report()["state"] == TelemetryClient.AWAY))
	assert_true(center.lane.bowler != null and is_inside_tree(), "the game goes on")


func test_a_silent_backend_costs_no_frame_and_closing_is_quick() -> void:
	web.silent = true
	_follow(web.url())
	_start(18)
	client.look()
	assert_true(await _until(func() -> bool: return not web._open.is_empty()), "it is connected and waits for an answer")
	var slowest: int = 0
	for i: int in 200:
		var before: int = Time.get_ticks_usec()
		client._on_event({"id": 200000 + i, "session_id": center.telemetry.session["id"], "ms": i, "at": 1.0, "lane": 1, "kind": "state", "from": "running", "to": "running"})
		client.look()
		slowest = maxi(slowest, Time.get_ticks_usec() - before)
	assert_lt(slowest, 20000, "the main thread never waits for the answer (20 ms would be a missed frame)")
	var began: int = Time.get_ticks_msec()
	_close()
	assert_lt(Time.get_ticks_msec() - began, 1000, "closing the game does not wait for it either")


func test_a_wrong_address_switches_it_off() -> void:
	_follow("127.0.0.1:8765")
	assert_eq(client.report()["state"], TelemetryClient.OFF)
	assert_false(client.is_processing())
