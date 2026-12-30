extends GutTest
## The assistant panel with the full assistant behind it, on the real main scene. A small web server in
## the test plays the backend, so every answer here is one the test has written: what the panel makes of
## it, which lane and part a question carries, how an answer is stopped, replaced and dropped, how
## conversations are kept and deleted, and that nothing typed here reaches the game.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const EC: String = "elevator.switch_ec"
const OM: String = "bb_om_47_902005_gbr"

var center: BowlingCenter = null
var web: FakeBackend = null
var panel: AssistantPanel = null
var ui: UiRoot = null
var station: Workstation = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	web = FakeBackend.new()
	add_child_autofree(web)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	center.chat.forced = true
	center.chat.url_override = web.url()
	center.assistant.backend_url_override = DEAD_URL
	ui = UiRoot.find(get_tree())
	ui.close_all()
	station = ui.panel("workstation") as Workstation
	panel = ui.panel("assistant_panel") as AssistantPanel
	panel.set_expanded(true)
	await wait_process_frames(2)


func after_each() -> void:
	get_tree().paused = false
	AssistantPanel.settings_path = AssistantPanel.SETTINGS
	center = null
	await wait_physics_frames(1)
	Config.set_assistance_level(&"beginner")
	ComponentRegistry.clear()


func _until(done: Callable, limit_ms: int = 6000) -> bool:
	var end: int = Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < end:
		if done.call():
			return true
		await get_tree().process_frame
	return bool(done.call())


## Asks in the panel and waits until the server has read the question.
func _ask(question: String) -> Dictionary:
	var before: int = web.asked.size()
	panel.ask(question)
	assert_true(await _until(func() -> bool: return web.asked.size() > before), "the question arrived: " + question)
	return web.asked.back() if web.asked.size() > before else {}


func _place(page: String, section: String = "") -> Dictionary:
	return {"document_id": OM, "title": "GS-X Operation Manual", "page": page, "pdf_page": int(page), "section": section}


func _statement(n: int, text: String, kind: String = "simulated", citations: Array = []) -> void:
	web.send("statement", {"n": n, "kind": kind, "text": text, "evidence": ["D1"] if not citations.is_empty() else [], "citations": citations})


## A whole answer: the conversation's id, one statement, what follows, and the end.
func _answer(chat_id: String, text: String, more: Array[Array] = []) -> void:
	web.start()
	web.send("plan", {"chat_id": chat_id, "kind": "explain", "sources": ["manuals"], "lanes": [1]})
	_statement(1, text)
	for event: Array in more:
		web.send(event[0], event[1])
	web.send("done", {"chat_id": chat_id, "ms": 1200.0, "refused": 0})
	assert_true(await _until(func() -> bool: return not panel.is_busy()), "the answer is complete")


func _logs() -> Array[AnswerLog]:
	var found: Array[AnswerLog] = []
	for entry: Node in panel.conversation.get_children():
		if entry is AnswerLog and not entry.is_queued_for_deletion():
			found.append(entry)
	return found


func _words(node: Node) -> String:
	var words: PackedStringArray = PackedStringArray()
	for child: Node in node.find_children("*", "Control", true, false):
		if not (child as Control).is_visible_in_tree():
			continue
		if child is Label:
			words.append((child as Label).text)
		elif child is AnswerStamp:
			words.append((child as AnswerStamp).word)
		elif child is Button:
			words.append((child as Button).text)
		elif child is RichTextLabel:
			words.append((child as RichTextLabel).get_parsed_text())
	return "\n".join(words)


func _press(words: String, node: Node = null) -> void:
	for button: Node in (panel if node == null else node).find_children("*", "Button", true, false):
		if (button as Button).text == words and (button as Button).is_visible_in_tree():
			(button as Button).pressed.emit()
			return
	fail_test("there is no button '%s'" % words)


## What the machines are at. Nothing the assistant shows may change it.
func _machines() -> Array:
	return range(1, 5).map(func(n: int) -> Array: return [
		station.lane.machine_state(n), station.lane.displayed_code(n), station.lane.is_case_open(n), station.lane.is_isolated(n), station.lane.completed_steps(n), station.lane.verification_status(n)])


func _kinds() -> Array:
	return panel.entries.map(func(entry: Dictionary) -> Variant: return entry["kind"])


func _type(letters: String) -> void:
	for letter: String in letters:
		await _key(OS.find_keycode_from_string(letter.to_upper()), letter)


func _key(code: Key, letter: String = "") -> void:
	for down: bool in [true, false]:
		var event: InputEventKey = InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.unicode = letter.unicode_at(0) if down and not letter.is_empty() else 0
		event.pressed = down
		Input.parse_input_event(event)
		await wait_process_frames(2)


# --- an answer ----------------------------------------------------------------------------------

func test_an_answer_grows_in_the_log() -> void:
	assert_true((panel.conversation.get_parent().get_node("Intro") as Control).visible, "an empty conversation says what the stamps mean")
	var asked: Dictionary = await _ask("What does error code EJ mean?")
	assert_eq(asked["question"], "What does error code EJ mean?")
	assert_false(asked.has("chat_id"), "the first question begins a conversation")
	assert_eq(asked["context"]["lane_id"], "lane_01")
	assert_eq(asked["session_id"], center.telemetry.session["id"], "the readings of this game are the present")
	assert_false((panel.conversation.get_parent().get_node("Intro") as Control).visible)
	assert_eq(panel.send_button.text, "Stop")
	assert_true(panel.busy_label.visible)
	for tool: String in ["New", "Clear"]:
		assert_true((panel.find_child(tool, true, false) as Button).disabled, tool)
	web.start()
	web.send("plan", {"chat_id": "c-1", "kind": "explain", "sources": ["manuals", "history"], "lanes": [1]})
	assert_true(await _until(func() -> bool: return panel.busy_label.text.begins_with("Looking in the manuals and the records of lane 1  ·  ")), panel.busy_label.text)
	web.send("evidence", {"items": [{"id": "D1", "source": "document", "title": "Operation Manual, p. 46", "place": _place("46")}]})
	assert_true(await _until(func() -> bool: return panel.busy_label.text.begins_with("Reading 1 source  ·  ")), panel.busy_label.text)
	_statement(1, "The **elevator** has jammed.", "documented", [_place("46")])
	assert_true(await _until(func() -> bool: return _logs().size() == 1 and _logs()[0].statements.size() == 1), "it stands there before the answer is complete")
	assert_true(panel.is_busy())
	web.send("follow_up", {"text": "How often did it happen on lane 1?"})
	web.send("done", {"chat_id": "c-1", "ms": 2100.0, "refused": 0})
	assert_true(await _until(func() -> bool: return not panel.is_busy()))
	await wait_process_frames(2)
	assert_eq(panel.send_button.text, "Send")
	assert_false(panel.busy_label.visible)
	var shown: String = _words(panel.conversation)
	for words: String in ["What does error code EJ mean?", "The elevator has jammed.", "Operation Manual 46", "2.1 s", "Sources (1)", "Copy"]:
		assert_string_contains(shown, words)
	assert_eq(_kinds(), ["question", "answer"])
	assert_string_contains(str(panel.entries[1]["text"]), "The elevator has jammed. [Operation Manual, p. 46]")
	_press("How often did it happen on lane 1?", panel.proposals)
	assert_true(await _until(func() -> bool: return web.asked.size() == 2))
	assert_eq([web.asked[1]["question"], web.asked[1]["chat_id"]], ["How often did it happen on lane 1?", "c-1"], "the conversation goes on")


func test_stop_keeps_what_has_been_told() -> void:
	await _ask("How does a cycle run?")
	web.start()
	web.send("plan", {"chat_id": "c-1"})
	_statement(1, "The sweep comes down.")
	assert_true(await _until(func() -> bool: return _logs()[0].statements.size() == 1))
	_press("Stop")
	assert_true(await _until(func() -> bool: return web.is_gone()), "the backend sees that nobody listens")
	await wait_process_frames(3)
	assert_eq(_logs()[0].outcome, "stopped")
	var shown: String = _words(panel.conversation)
	for words: String in ["The sweep comes down.", "Stopped.", "Ask again"]:
		assert_string_contains(shown, words)
	assert_false(panel.is_busy())


## Before its first statement a failed answer is no answer. The basic assistant takes the question.
func test_the_basic_assistant_takes_over() -> void:
	await _ask("What does the display show?")
	web.refuse(500)
	assert_true(await _until(func() -> bool: return _kinds().has("answer")), "the basic assistant answered")
	await wait_process_frames(3)
	assert_eq(_logs().size(), 0, "the empty entry is gone")
	assert_eq(_kinds().count("question"), 1, "the question stands there once")
	assert_eq(panel.entries.filter(func(entry: Dictionary) -> bool: return entry["kind"] == "answer")[0]["provider"], OfflineAssistant.PROVIDER)
	var shown: String = _words(panel.conversation)
	assert_string_contains(shown, "The full assistant did not answer: the backend answered HTTP 500.")
	assert_string_contains(shown, "BASIC")


## The basic assistant only knows the plain names of parts. Its marks still go to the lane in question.
func test_the_basic_assistant_marks_the_lane_in_question() -> void:
	panel.lanes.chosen.emit(2)
	var runner: AssistantCommandRunner = get_tree().get_first_node_in_group(AssistantCommandRunner.GROUP) as AssistantCommandRunner
	center.chat.forced = false
	panel.ask("What does the display show?")
	assert_true(await _until(func() -> bool: return _kinds().has("answer")))
	assert_eq(center.assistant.last_context["lane_id"], "lane_02")
	EventBus.assistant_answered.emit({"commands": [{"type": "highlight", "component_ids": ["sweep.motor"], "role": "selected"}]})
	assert_true(runner.last_results[0]["ok"], str(runner.last_results))
	assert_eq(HighlightService.find(get_tree()).ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED), PackedStringArray([String(ComponentRegistry.mounted_id(&"sweep.motor", 2))]))


## After its first statement it stays, and nobody else answers the same question.
func test_an_answer_that_breaks_off_stays() -> void:
	await _ask("How does a cycle run?")
	web.start()
	_statement(1, "The sweep comes down.")
	assert_true(await _until(func() -> bool: return _logs()[0].statements.size() == 1))
	web.hang_up()
	assert_true(await _until(func() -> bool: return not panel.is_busy()))
	await wait_process_frames(3)
	assert_string_contains(_words(panel.conversation), "The answer broke off: the answer ended early.")
	assert_eq(_kinds(), ["question", "answer"])


func test_a_crowded_backend_can_be_asked_again() -> void:
	await _ask("How does a cycle run?")
	web.refuse(503)
	assert_true(await _until(func() -> bool: return not panel.is_busy()))
	await wait_process_frames(3)
	assert_eq(_logs()[0].outcome, ChatClient.CROWDED[503])
	_press("Ask again")
	assert_true(await _until(func() -> bool: return web.asked.size() == 2), "it was asked again")
	assert_eq(web.asked[1]["question"], "How does a cycle run?")


## What was said for a beginner may tell what an expert has to find out.
func test_another_level_drops_the_answer_and_hides_the_rest() -> void:
	await _ask("First?")
	await _answer("c-1", "Told to a beginner.")
	await _ask("Second?")
	web.start()
	_statement(1, "Half an answer.")
	assert_true(await _until(func() -> bool: return _logs().size() == 2 and _logs()[1].statements.size() == 1))
	Config.set_assistance_level(&"expert")
	await wait_process_frames(3)
	assert_eq(_logs().size(), 1, "nothing of the half answer stays")
	assert_true(_kinds().has("dropped"))
	assert_false(_words(panel.conversation).contains("Told to a beginner."), "hidden from an expert")
	var asked: Dictionary = await _ask("Third?")
	assert_false(asked.has("chat_id"), "the assistant remembers nothing of it")
	await _answer("c-2", "Told to an expert.")
	await wait_process_frames(2)
	var shown: String = _words(panel.conversation)
	assert_string_contains(shown, "The assistant begins anew here.")
	assert_string_contains(shown, "Told to an expert.")
	assert_false(shown.contains("Told to a beginner."))


## The machines can be paused while the player reads.
func test_an_answer_grows_while_the_simulation_is_paused() -> void:
	get_tree().paused = true
	await _ask("How does a cycle run?")
	web.start()
	_statement(1, "The sweep comes down and the table picks up the pins that are left standing.")
	assert_true(await _until(func() -> bool: return _logs()[0].statements.size() == 1), "told")
	var text: RichTextLabel = _logs()[0].get_node("Statements").find_children("*", "RichTextLabel", true, false)[0]
	assert_true(await _until(func() -> bool: return text.visible_characters == -1), "every letter has appeared")
	web.send("done", {"ms": 1.0})
	assert_true(await _until(func() -> bool: return not panel.is_busy()))


# --- what a question is about --------------------------------------------------------------------

func test_the_lane_and_the_part_reach_the_question() -> void:
	panel.lanes.chosen.emit(3)
	panel.picker.picked.emit(StringName(EC))
	await wait_process_frames(2)
	assert_eq(panel.part_button.text, ComponentRegistry.display_name(StringName(EC)))
	assert_true(panel.part_clear.visible)
	var asked: Dictionary = await _ask("Is this sensor working?")
	assert_eq([asked["context"]["lane_id"], asked["context"]["camera_target"]], ["lane_03", EC])
	assert_string_contains(_words(_logs()[0]), "LANE 3")
	await _answer("c-1", "It reads open.")
	# The newest pointing counts.
	EventBus.selection_changed.emit(&"sweep.motor")
	panel.lanes.chosen.emit(0)
	await wait_process_frames(2)
	assert_false(panel.part_clear.visible, "a part clicked in the hall replaces the one from the list")
	asked = await _ask("And now?")
	assert_eq(asked["context"]["lane_id"], "lane_01", "the lane the mechanic stands at")
	assert_ne(asked["context"].get("camera_target"), EC)


func test_the_search_for_a_part_holds_the_game() -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	panel.part_button.pressed.emit()
	await wait_process_frames(2)
	assert_true(panel.picker.visible)
	assert_true(ui.has_modal(), "typing holds the game's keys")
	await _type("masking m")
	assert_eq(panel.picker.field.text, "masking m")
	assert_eq(player.role, PlayerController.ROLE_BOWLER, "M was typed, no change of role")
	await _key(KEY_BACKSPACE)
	await _key(KEY_ENTER)
	assert_false(panel.picker.visible, "Enter takes the first part")
	assert_false(ui.has_modal(), "the keys are the game's again")
	assert_string_contains(panel.part_in_question(), "masking")
	assert_eq(station.lane.displayed_code(), "", "nothing happened to the machine")


func test_what_the_search_finds() -> void:
	assert_eq(panel.picker.matches("ec")[0], EC, "the letter on the switch diagram")
	assert_true(panel.picker.matches("sweep motor").has("sweep.motor"))
	assert_eq(panel.picker.matches("flux capacitor").size(), 0)
	var holders: Array = Array(panel.picker.matches("pin holder switch")).filter(func(id: String) -> bool: return id.begins_with("table.pinholder_switch."))
	assert_eq(holders.map(func(id: String) -> int: return int(id.get_slice(".", 2))), range(1, 11), "2 comes before 10")


# --- pages ---------------------------------------------------------------------------------------

func test_a_citation_opens_its_page() -> void:
	web.pages["%s/46" % OM] = {
		"title": "GS-X Operation Manual", "revision": "August 2019", "page": "46", "pdf_page": 46, "before": "45", "after": "47",
		"passages": [{"heading": "Elevator", "section": "EJ", "body": "Elevator jam."}, {"heading": "Elevator", "section": "EL", "body": "Elevator [loose] motor."}],
	}
	await _ask("What is EJ?")
	await _answer("c-1", "A jam.", [["statement", {"n": 2, "kind": "documented", "text": "See there.", "evidence": [], "citations": [_place("46", "EL")]}]])
	(_logs()[0].find_children("*", "AnswerStamp", true, false)[1] as AnswerStamp).pressed.emit()
	assert_true(await _until(func() -> bool: return panel.page.outcome == "shown"), panel.page.outcome)
	assert_true(panel.page.visible)
	assert_false(panel.scroll.visible)
	var shown: String = _words(panel.page)
	for words: String in ["p. 46   Operation Manual", "August 2019", "page 46 of the PDF", "Elevator jam.", "Elevator [loose] motor."]:
		assert_string_contains(shown, words)
	_press(">", panel.page)
	assert_true(await _until(func() -> bool: return panel.page.outcome.begins_with("nothing could be read")), "a page without words says so")
	assert_eq(web.pages_asked, PackedStringArray(["%s/46" % OM, "%s/47" % OM]))
	assert_true(await _key_closes(panel.page))
	assert_true(panel.scroll.visible)
	assert_true(panel.is_expanded(), "Esc closed the page first")
	await _key(KEY_ESCAPE)
	assert_false(panel.is_expanded(), "then the panel")


## Without any manual the answers still cite the pages that the game's own list of codes was checked against.
func test_a_page_of_a_manual_that_is_not_loaded() -> void:
	web.manuals_loaded = false
	await _ask("What is EJ?")
	await _answer("c-1", "A jam.", [["statement", {"n": 2, "kind": "documented", "text": "See there.", "evidence": [], "citations": [_place("46", "EL")]}]])
	(_logs()[0].find_children("*", "AnswerStamp", true, false)[1] as AnswerStamp).pressed.emit()
	assert_true(await _until(func() -> bool: return panel.page.outcome == "this manual is not loaded, so its pages cannot be shown"), panel.page.outcome)
	assert_string_contains(_words(panel.page), "This manual is not loaded")


## Six error codes on one page. The headings are the library's own for page 52, where the manual has no
## section and the whole path is the heading; the words under them are the test's.
func _page_of_codes() -> void:
	var passages: Array[Dictionary] = []
	for title: String in ["Error codes 90 to 95: Invalid machine states 0-5", "Error code EL: Pin count switch closed continuously", "Error code EJ: Elevator jam", "Error code J1: Jam switch TS1", "Error code J2: Jam switch TS2 (tower)"]:
		passages.append({"heading": "Error codes, description and causes › " + title, "section": "", "body": title + "\n" + "The machine stops.\n".repeat(30)})
	web.pages["%s/52" % OM] = {"title": "GS-X Operation Manual", "revision": "August 2019", "page": "52", "pdf_page": 52, "before": null, "after": null, "passages": passages}


func _is_at(entry: int, cited: bool) -> void:
	assert_true(await _until(func() -> bool: return panel.page.outcome == "shown"), panel.page.outcome)
	assert_eq(panel.page.at_entry, entry)
	assert_eq(panel.page.is_cited, cited)
	await wait_process_frames(6)
	var view: ScrollContainer = panel.page.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	# Each entry is a heading and a text.
	var row: Control = view.get_child(0).get_child(entry * 2) as Control
	assert_gt(row.position.y, 100.0)
	assert_almost_eq(float(view.scroll_vertical), row.position.y, 2.0, "the entry is at the top")
	var marked: int = view.get_child(0).get_children().filter(func(line: Node) -> bool: return (line.get_child(0) as ColorRect).color.a > 0.0).size()
	assert_eq(marked, 1 if cited else 0, "only the cited entry has a mark")


## The question orders the page, so the action comes before the first statement.
func test_a_page_the_player_asked_for_opens_at_the_entry() -> void:
	_page_of_codes()
	await _ask("Show me the relevant manual section.")
	web.start()
	web.send("plan", {"chat_id": "c-1", "kind": "lookup", "sources": ["manuals"], "lanes": [1]})
	web.send("evidence", {"items": [
		{"id": "S1", "source": "simulator", "title": "Note on code EJ", "place": _place("52", "Troubleshooting, Error Codes Description and Causes")},
		{"id": "D1", "source": "document", "title": "page 52", "place": _place("52", "Error codes, description and causes › Error code J1: Jam switch TS1")},
		{"id": "D2", "source": "document", "title": "page 52", "place": _place("52", "Error codes, description and causes › Error code EJ: Elevator jam")},
	]})
	web.send("action", {"name": "open_manual_reference", "arguments": {"document_id": OM, "page": "52"}, "label": "Open page 52", "asked": true})
	await _is_at(3, true)


## The game's own data cites the same page in other words. Then the sentence finds the entry.
func test_a_page_cited_in_other_words_opens_at_the_entry_too() -> void:
	_page_of_codes()
	await _ask("What is EJ?")
	await _answer("c-1", "A jam.", [["statement", {"n": 2, "kind": "documented", "text": "Error code EJ means that the elevator does not turn.", "evidence": [], "citations": [_place("52", "Troubleshooting, Error Codes Description and Causes")]}]])
	(_logs()[0].find_children("*", "AnswerStamp", true, false)[1] as AnswerStamp).pressed.emit()
	await _is_at(2, false)


func test_the_closest_entry_of_a_page() -> void:
	var passages: Array = [{"section": "Section 2", "heading": "Switch A", "body": "The switch closes at the top."}, {"section": "Section 2", "heading": "Switch EC", "body": "The switch pulses."}]
	assert_eq(ManualPage.path_of(passages[1]), "Section 2 › Switch EC")
	assert_eq(ManualPage.path_of({"heading": "Codes", "section": ""}), "Codes")
	assert_eq(ManualPage.closest(passages, "What does the EC switch do?"), 1)
	assert_eq(ManualPage.closest(passages, "The switch is in section 2."), -1, "words that all of them have decide nothing")
	assert_eq(ManualPage.closest(passages, ""), -1)
	assert_eq(ManualPage.closest([], "EC"), -1)


func _key_closes(part: Control) -> bool:
	await _key(KEY_ESCAPE)
	return not part.visible


func test_only_known_manuals_are_opened() -> void:
	for place: Array in [["my_manual", "3"], [OM, "../../health"], [OM, ""]]:
		panel.open_page(place[0], place[1])
		await wait_process_frames(2)
		assert_false(panel.page.visible, str(place))
	assert_eq(web.pages_asked.size(), 0, "nothing was asked for")


# --- conversations -------------------------------------------------------------------------------

func test_a_new_conversation_and_an_earlier_one() -> void:
	await _ask("First?")
	await _answer("c-1", "Of the first.")
	_press("New")
	await wait_process_frames(2)
	assert_false(_words(panel.conversation).contains("Of the first."))
	var asked: Dictionary = await _ask("Second?")
	assert_false(asked.has("chat_id"))
	await _answer("c-2", "Of the second.")
	panel._refresh_surroundings()
	_press("Earlier")
	assert_eq(panel.earlier_menu.item_count, 1)
	assert_string_contains(panel.earlier_menu.get_item_text(0), "First?")
	panel.earlier_menu.id_pressed.emit(panel.earlier_menu.get_item_id(0))
	panel.earlier_menu.hide()
	await wait_process_frames(2)
	assert_string_contains(_words(panel.conversation), "Of the first.")
	asked = await _ask("Third?")
	assert_eq(asked["chat_id"], "c-1", "the assistant goes on where it left off")
	await _answer("c-1", "Of the third.")
	# On another level it stays out of reach.
	Config.set_assistance_level(&"expert")
	panel._refresh_surroundings()
	assert_false((panel.find_child("Earlier", true, false) as Button).visible)
	Config.set_assistance_level(&"beginner")
	panel._refresh_surroundings()
	assert_true((panel.find_child("Earlier", true, false) as Button).visible)
	# In another session the machines are others: it can be read, but the assistant begins anew.
	_press("New")
	center.telemetry.session["id"] = "another"
	panel._open_earlier()
	panel.earlier_menu.hide()
	panel.earlier_menu.id_pressed.emit(panel.earlier_menu.get_item_id(0))
	asked = await _ask("Fourth?")
	assert_false(asked.has("chat_id"))


func test_clear_asks_first_and_deletes_everywhere() -> void:
	await _ask("First?")
	await _answer("c-1", "Of the first.")
	_press("Clear")
	await wait_process_frames(2)
	assert_string_contains(_words(panel.conversation), "Of the first.", "the first press only asks")
	assert_eq(web.deleted.size(), 0)
	_press("Sure?")
	await wait_process_frames(2)
	assert_false(_words(panel.conversation).contains("Of the first."))
	assert_eq(panel.entries.size(), 0)
	assert_true(await _until(func() -> bool: return web.deleted == PackedStringArray(["c-1"])), "deleted in the database too")
	var asked: Dictionary = await _ask("Second?")
	assert_false(asked.has("chat_id"))
	await _answer("c-2", "Of the second.")
	web.delete_status = 503
	panel.clear_talk()
	assert_true(await _until(func() -> bool: return _words(panel.conversation).contains("could not be deleted")), "a copy that stays is told")


# --- the panel itself ----------------------------------------------------------------------------

func test_the_view_stays_with_the_question() -> void:
	await _ask("How does a cycle run?")
	web.start()
	for n: int in 30:
		_statement(n + 1, "Statement %d with enough words to fill more than one line of the panel, so the answer becomes long." % n)
	web.send("done", {"ms": 1.0})
	assert_true(await _until(func() -> bool: return not panel.is_busy()))
	await wait_process_frames(6)
	var bar: VScrollBar = panel.scroll.get_v_scroll_bar()
	assert_gt(bar.max_value, bar.page * 2.0, "the answer is longer than the panel")
	assert_lt(panel.scroll.scroll_vertical, 40, "it is read from its beginning")
	_press("Latest")
	await wait_process_frames(4)
	assert_almost_eq(float(panel.scroll.scroll_vertical), bar.max_value - bar.page, 2.0, "down to its end")
	# Scrolled by hand, it stays where the player reads.
	panel.scroll.scroll_vertical = 300
	await wait_process_frames(3)
	panel._add_line(panel._new_entry(), "Something new", UiTheme.TEXT_COLOR, 16)
	await wait_process_frames(4)
	assert_eq(panel.scroll.scroll_vertical, 300)
	# A new question comes to the top.
	await _ask("Second?")
	await _answer("c-2", "Short.")
	await wait_process_frames(6)
	assert_almost_eq(float(panel.scroll.scroll_vertical), minf(bar.max_value - bar.page, panel.conversation.position.y + _logs()[1].position.y), 2.0)


func test_letters_and_width_are_kept() -> void:
	AssistantPanel.settings_path = "user://test_assistant_%d.cfg" % OS.get_process_id()
	await _ask("How does a cycle run?")
	await _answer("c-1", "The sweep comes down.")
	(panel.find_child("Larger", true, false) as Button).pressed.emit()
	(panel.find_child("Larger", true, false) as Button).pressed.emit()
	panel.set_body_width(520.0)
	(panel.find_child("Grip", true, false) as PanelGrip).let_go.emit()
	await wait_process_frames(2)
	assert_eq(panel.text_scale, 1.3)
	assert_eq(_logs()[0].text_scale, 1.3)
	assert_almost_eq(panel.body.size.x, 520.0, 1.0)
	var again: AssistantPanel = AssistantPanel.new()
	ui.root.add_child(again)
	assert_eq([again.text_scale, again.body_width], [1.3, 520.0], "the next start has them again")
	again.set_body_width(5000.0)
	assert_lte(again.body_width, AssistantPanel.MAX_WIDTH)
	again.set_body_width(10.0)
	assert_eq(again.body_width, AssistantPanel.MIN_WIDTH)
	again.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(AssistantPanel.settings_path))


func test_an_instrument_stands_beside_the_open_panel() -> void:
	await _key(KEY_2)
	var lane_panel: StationPanel = station.panels[2]
	assert_eq(lane_panel.shown, StationPanel.PANEL, "opened during the conversation")
	await wait_process_frames(20)
	assert_eq(lane_panel.shown, StationPanel.PANEL, "and it stays")
	for width: float in [AssistantPanel.BODY_WIDTH, AssistantPanel.MAX_WIDTH]:
		panel.set_body_width(width)
		station._place()
		await wait_process_frames(2)
		var beside: Rect2 = lane_panel.get_global_rect()
		assert_false(beside.intersects(panel.body.get_global_rect()), "%s at %d" % [beside, width])
		assert_gte(beside.position.x, 0.0, "nothing leaves the screen")


## A mechanic who looks around with the mouse has no cursor. The key gives one, then puts the panel away.
func test_the_key_while_the_mouse_looks_around() -> void:
	panel.set_expanded(false)
	panel.looks_around = func() -> bool: return true
	await _key(KEY_F1)
	assert_true(panel.is_typing(), "it opens with the keyboard in the field")
	assert_true(ui.has_modal(), "and the cursor")
	await _key(KEY_ESCAPE)
	assert_eq([panel.is_typing(), panel.is_expanded(), ui.has_modal()], [false, true, false], "walking on, the answer still in sight")
	await _key(KEY_F1)
	assert_true(panel.is_typing(), "back to the field")
	await _key(KEY_F1)
	assert_eq([panel.is_typing(), panel.is_expanded(), ui.has_modal()], [false, false, false])


func test_the_key_of_the_assistant_can_be_changed() -> void:
	var saved: String = Config.controls_path
	var events: Array[InputEvent] = InputMap.action_get_events(Config.TOGGLE_ASSISTANT)
	Config.controls_path = "user://test_assistant_key_%d.cfg" % OS.get_process_id()
	panel.set_expanded(false)
	station.toggle(0)
	await wait_process_frames(2)
	var key: KeyButton = station.find_children("*", "KeyButton", true, false)[0]
	assert_eq(key.text, "F1")
	key.pressed.emit()
	await _key(KEY_M, "m")
	assert_true(key.listening, "M changes the role, so it stays with the game")
	assert_eq(PlayerController.find(get_tree()).role, PlayerController.ROLE_BOWLER, "and the press did nothing else")
	await _key(KEY_ESCAPE)
	assert_eq([key.listening, key.text], [false, "F1"], "Esc keeps the old key")
	assert_not_null(station.sheet(), "and closes nothing")
	key.pressed.emit()
	await _key(KEY_O, "o")
	assert_eq([key.listening, key.text], [false, "O"])
	station.close()
	await wait_process_frames(2)
	await _key(KEY_O, "o")
	assert_true(panel.is_expanded(), "the new key opens the panel")
	await _key(KEY_O, "o")
	assert_false(panel.is_expanded())
	await _key(KEY_F1)
	assert_false(panel.is_expanded(), "the old key is free")
	assert_eq(AssistantPanel.tab_text(), "O", "the rail shows the new key")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Config.controls_path))
	Config.controls_path = saved
	InputMap.action_erase_events(Config.TOGGLE_ASSISTANT)
	for event: InputEvent in events:
		InputMap.action_add_event(Config.TOGGLE_ASSISTANT, event)


# --- actions -------------------------------------------------------------------------------------

func test_an_approved_action_is_shown_and_taken_back() -> void:
	await _ask("Which switch counts the pins in the elevator?")
	var before: Array = _machines()
	var mark: Dictionary = {"name": "highlight_sensor", "arguments": {"sensor_id": EC}, "label": "Mark the EC switch", "asked": false}
	await _answer("c-1", "The EC switch.", [["action", mark], ["action", {"name": "reset_machine", "arguments": {"lane_id": 1}, "label": "Reset lane 1", "asked": true}]])
	await wait_process_frames(2)
	var service: HighlightService = HighlightService.find(get_tree())
	assert_eq(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).size(), 0, "nothing is marked before the player asks for it")
	assert_string_contains(_words(_logs()[0]), "Not shown: 'reset_machine' is not an approved action.")
	_press("Mark the EC switch")
	await wait_process_frames(2)
	assert_true(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).has(EC), "marked")
	_press("Mark the EC switch")
	await wait_process_frames(2)
	assert_eq(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).size(), 0, "taken back")
	assert_eq(_machines(), before, "the machines know nothing of it")


## "Highlight switch EC" asked twice shows it twice. Only the button takes a mark back.
func test_an_order_only_ever_shows() -> void:
	var order: Dictionary = {"name": "highlight_sensor", "arguments": {"sensor_id": EC, "lane_id": 1}, "label": "Highlight the switch EC", "asked": true}
	var service: HighlightService = HighlightService.find(get_tree())
	for turn: int in 2:
		await _ask("Highlight switch EC")
		web.start()
		web.send("plan", {"chat_id": "c-1", "kind": "explain", "sources": ["manuals"], "lanes": [1]})
		web.send("action", order)
		assert_true(await _until(func() -> bool: return service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).has(EC)), "marked before the first word, time %d" % (turn + 1))
		_statement(1, "Switch EC counts the shovels.")
		web.send("done", {"chat_id": "c-1", "ms": 900.0, "refused": 0})
		assert_true(await _until(func() -> bool: return not panel.is_busy()))
		await wait_process_frames(2)
		assert_true(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).has(EC), "and still marked after time %d" % (turn + 1))
	_press("Highlight the switch EC", _logs()[1])
	assert_false(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).has(EC), "the button takes it back")


func test_ten_marks_have_one_button() -> void:
	await _ask("Show me the pin holders on lane 2 and switch EC")
	var orders: Array[Array] = []
	for n: int in range(1, 11):
		orders.append(["action", {"name": "highlight_component", "arguments": {"component_id": "table.pinholder.%02d" % n, "lane_id": 2}, "label": "Highlight the Pin holder %d on lane 2" % n, "asked": true}])
	orders.append(["action", {"name": "highlight_sensor", "arguments": {"sensor_id": EC, "lane_id": 2}, "label": "Highlight the switch EC on lane 2", "asked": true}])
	await _answer("c-1", "The table holds ten pin holders.", orders)
	await wait_process_frames(2)
	var service: HighlightService = HighlightService.find(get_tree())
	var words: String = _words(_logs()[0])
	assert_string_contains(words, "Highlight 10 × Pin holder")
	assert_false(words.contains("Pin holder 7"), "none has a button of its own")
	assert_eq(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).size(), 11)
	_press("Highlight 10 × Pin holder")
	assert_eq(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED), PackedStringArray([EC + "@2"]), "the ten go together")
	_press("Highlight 10 × Pin holder")
	assert_eq(service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED).size(), 11, "and come back together")


## The rail of the instruments stands at the right edge. A long proposal once pushed the panel over it.
func test_a_long_proposal_keeps_the_panel_in_its_place() -> void:
	await _ask("What caused this error?")
	var long: String = "Has the swing shaft of the setting table been found out of its horizontal position on any of the other lanes before?"
	await _answer("c-1", "The switch was made.", [["follow_up", {"text": long}]])
	for width: float in [AssistantPanel.MIN_WIDTH, AssistantPanel.BODY_WIDTH, 520.0]:
		panel.set_body_width(width)
		await wait_process_frames(3)
		assert_almost_eq(panel.body.size.x, width, 1.0, "as wide as it was set")
		var rail: Rect2 = station.get_global_rect()
		var cell: Rect2 = Rect2(rail.end.x - Workstation.EDGE - Workstation.CELL, rail.position.y, Workstation.CELL, rail.size.y)
		assert_false(panel.body.get_global_rect().intersects(cell), "the rail stays free at %d" % width)
	var button: Button = panel.proposals.get_child(0) as Button
	assert_eq(button.text, long, "the whole question can be read")
	assert_eq(button.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART)
	assert_lte(button.get_global_rect().end.x, panel.body.get_global_rect().end.x)
	assert_gt(button.get_minimum_size().y, 2.0 * button.get_theme_font(&"font").get_height(UiTheme.SMALL_FONT_SIZE), "on two lines")
