extends GutTest
## The streaming chat client against a small web server inside the test: a growing answer, every way it
## can fail, and what makes it drop an answer.

const CONTEXT: Dictionary = {"lane_id": "lane_01"}


var web: FakeBackend = null
var client: ChatClient = null
var log_: Array[String] = []


func before_each() -> void:
	Config.set_assistance_level(&"beginner")
	log_.clear()
	web = FakeBackend.new()
	add_child_autofree(web)
	client = ChatClient.new()
	client.forced = true
	client.url_override = web.url()
	client.began.connect(func(_question: String) -> void: log_.append("began"))
	client.told.connect(func(event: StringName, data: Dictionary) -> void: log_.append("%s %s" % [event, data.get("text", "")]))
	client.ended.connect(func(_question: String, problem: String) -> void: log_.append("ended: " + problem))
	client.dropped.connect(func(_question: String, reason: String) -> void: log_.append("dropped: " + reason.get_slice(" ", 1)))
	add_child_autofree(client)


func after_each() -> void:
	Config.set_assistance_level(&"beginner")


func _until(done: Callable, limit_ms: int = 5000) -> bool:
	var until: int = Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < until:
		if done.call():
			return true
		await get_tree().process_frame
	return bool(done.call())


## Asks and waits until the server has read the question.
func _ask(question: String, context: Dictionary = CONTEXT) -> void:
	var before: int = web.asked.size()
	assert_true(client.ask(question, context), "the question was taken")
	assert_true(await _until(func() -> bool: return web.asked.size() > before), "the question arrived")


func _logged(line: String) -> bool:
	return await _until(func() -> bool: return log_.has(line))


func test_an_answer_grows() -> void:
	await _ask("Why did lane 1 stop?")
	assert_eq(web.asked[0], {"question": "Why did lane 1 stop?", "context": CONTEXT})
	assert_true(web.heads[0].begins_with("POST /api/v1/chat/stream HTTP/1.1"), web.heads[0])
	assert_true(client.busy)
	web.start()
	web.send("plan", {"chat_id": "c-1", "kind": "troubleshoot"})
	web.send("statement", {"n": 1, "text": "Lane 1 stopped."})
	assert_true(await _logged("statement Lane 1 stopped."), "it is told before the answer is complete")
	assert_true(client.busy)
	web.send("statement", {"n": 2, "text": "Second."})
	web.send("done", {"ms": 3.0})
	assert_true(await _logged("ended: "))
	assert_eq(log_, ["began", "plan ", "statement Lane 1 stopped.", "statement Second.", "done ", "ended: "] as Array[String])
	assert_false(client.busy)
	assert_eq(client.chat_id, "c-1")


func test_a_conversation_goes_on_until_a_new_one_begins() -> void:
	for turn: int in 3:
		await _ask("Question %d?" % turn)
		web.start()
		web.send("plan", {"chat_id": "c-7"})
		web.send("done", {})
		assert_true(await _until(func() -> bool: return not client.busy))
		if turn == 1:
			client.begin_new()
	assert_eq(web.asked.map(func(body: Dictionary) -> Variant: return body.get("chat_id")), [null, "c-7", null])


func test_one_question_at_a_time() -> void:
	await _ask("First?")
	assert_false(client.ask("Second?", CONTEXT))
	client.stop()
	assert_eq(log_, ["ended: stopped"] as Array[String])
	assert_false(client.busy)
	assert_true(await _until(func() -> bool: return web.is_gone()), "the backend sees that nobody listens any more")
	assert_false(client.ask("   ", CONTEXT), "an empty question")


func test_the_backend_says_no() -> void:
	for status: int in {429: "", 503: "", 500: ""}:
		log_.clear()
		await _ask("Why?")
		web.refuse(status)
		assert_true(await _until(func() -> bool: return not client.busy))
		assert_eq(log_, [{429: "ended: too many questions in one minute", 503: "ended: too many questions are being answered at the moment", 500: "ended: the backend answered HTTP 500"}[status]] as Array[String])


func test_an_answer_that_breaks_off() -> void:
	await _ask("Why?")
	web.start()
	web.send("statement", {"text": "One."})
	assert_true(await _logged("statement One."))
	web.hang_up()
	assert_true(await _logged("ended: the answer ended early"))
	assert_eq(log_.count("ended: the answer ended early"), 1)


func test_an_answer_that_nobody_can_read() -> void:
	await _ask("Why?")
	web.start()
	web.send_raw("event: statement\ndata: {broken\n\n")
	assert_true(await _logged("ended: an event is not valid JSON"))


func test_the_backend_reports_an_error() -> void:
	await _ask("Why?")
	web.start()
	web.send("error", {"text": "The assistant ran into an error."})
	assert_true(await _logged("ended: The assistant ran into an error."))


func test_nobody_is_there() -> void:
	web.server.stop()
	var taken: bool = client.ask("Why?", CONTEXT)
	assert_true(taken)
	assert_true(await _until(func() -> bool: return not client.busy, 4000))
	assert_eq(log_, ["ended: the backend is not reachable"] as Array[String])


func test_it_goes_away_before_it_answers() -> void:
	await _ask("Why?")
	web.hang_up()
	assert_true(await _logged("ended: the backend is not reachable"))


## What was said at one level, in one session or before the lane was rebuilt does not reach the next one.
func test_what_drops_an_answer() -> void:
	var changes: Dictionary[String, Callable] = {
		"dropped: assistance": func() -> void: Config.set_assistance_level(&"expert"),
		"dropped: new": func() -> void: EventBus.session_started.emit(&"sandbox", &"beginner", "x"),
		"dropped: lane": func() -> void: EventBus.lane_reset.emit(),
	}
	for line: String in changes:
		log_.clear()
		await _ask("Why?")
		web.start()
		web.send("plan", {"chat_id": "c-2"})
		assert_true(await _logged("plan "))
		changes[line].call()
		assert_eq(log_.back(), line)
		assert_eq([client.busy, client.chat_id], [false, ""])
		web.send("statement", {"text": "Too late."})
		await wait_process_frames(5)
		assert_false(log_.has("statement Too late."), "nothing of the old answer is told")
	log_.clear()
	client.chat_id = "c-3"
	Config.set_assistance_level(&"beginner")
	assert_eq([log_, client.chat_id], [[] as Array[String], ""], "without an answer on the way only the conversation ends")


func test_who_answers() -> void:
	assert_true(await _until(func() -> bool: return client.model_name() == "qwen3:30b"))
	assert_gt(web.health_calls, 0)
	client.service = {"provider": "records", "model": null}
	assert_eq(client.model_name(), "", "without a language model nobody is named")


func test_without_the_link_nothing_is_asked() -> void:
	client.forced = false
	assert_false(client.is_ready_to_ask())
	assert_false(client.ask("Why?", CONTEXT))
	assert_eq(log_, [] as Array[String])
