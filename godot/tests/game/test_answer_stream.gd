extends GutTest
## What arrives from the backend's assistant, from the bytes to the entry on the panel.

const LETTER: String = "Der Schalter schließt über 6.35 mm. ✓"


func _event(event: String, data: Dictionary, line_end: String = "\n") -> PackedByteArray:
	return ("event: %s%sdata: %s%s%s" % [event, line_end, JSON.stringify(data), line_end, line_end]).to_utf8_buffer()


## Every way to cut a stream in two gives the same events, also in the middle of a letter and of the empty line.
func test_a_stream_may_be_cut_anywhere() -> void:
	for line_end: String in ["\n", "\r\n"]:
		var whole: PackedByteArray = _event("plan", {"chat_id": "1"}, line_end) + _event("statement", {"n": 1, "text": LETTER}, line_end) + _event("done", {"ms": 12.5}, line_end)
		for cut: int in whole.size() + 1:
			var stream: EventStream = EventStream.new()
			var got: Array[Dictionary] = stream.feed(whole.slice(0, cut))
			got.append_array(stream.feed(whole.slice(cut)))
			if got.size() != 3 or got[1]["data"].get("text") != LETTER or got[0]["name"] != &"plan" or got[2]["name"] != &"done":
				fail_test("cut at %d with %s: %s" % [cut, line_end.c_escape(), got])
				return
	pass_test("every cut gives the same three events")


func test_a_stream_may_arrive_byte_by_byte() -> void:
	var stream: EventStream = EventStream.new()
	var got: Array[Dictionary] = []
	for byte: int in _event("statement", {"text": LETTER}) + _event("done", {}):
		got.append_array(stream.feed(PackedByteArray([byte])))
	assert_eq(got.map(func(event: Dictionary) -> StringName: return event["name"]), [&"statement", &"done"])
	assert_eq(got[0]["data"]["text"], LETTER)


func test_what_is_no_event() -> void:
	var stream: EventStream = EventStream.new()
	assert_eq(stream.feed(": keep-alive\n\n\n".to_utf8_buffer()), [] as Array[Dictionary])
	assert_eq(stream.problem, "")
	assert_eq(stream.feed("event: statement\ndata: not json\n\n".to_utf8_buffer()), [] as Array[Dictionary])
	assert_eq(stream.problem, "an event is not valid JSON")
	assert_eq(stream.feed(_event("done", {})), [] as Array[Dictionary], "nothing is read after that")
	var endless: EventStream = EventStream.new()
	var part: PackedByteArray = PackedByteArray()
	part.resize(EventStream.LIMIT + 1)
	part.fill(65)
	endless.feed(part)
	assert_eq(endless.problem, "an event is too large")


func test_markdown() -> void:
	var wanted: Dictionary[String, String] = {
		"A **bold** word and `TS1`.": "A [b]bold[/b] word and [b]TS1[/b].",
		"## Before you start": "[b]Before you start[/b]",
		"- one\n  - two": "    •  one\n        •  two",
		"1. Turn it off\n2) Lock it": "    [b]1[/b]  Turn it off\n    [b]2[/b]  Lock it",
		"See [the page](https://example.com/x).": "See the page.",
		"plain [url=x]trick[/url]": "plain [lb]url=x]trick[lb]/url]",
		"5 mm - 6 mm * 2": "5 mm - 6 mm * 2",
	}
	for text: String in wanted:
		assert_eq(Markdown.to_bbcode(text), wanted[text])
	assert_eq(Markdown.plain("## A **bold** `TS1` [page](https://x.y/z)"), "A bold TS1 page")


# --- one entry ----------------------------------------------------------------------------------

const MANUAL: String = "GS-X Pinsetter with Advanced (CE) Guarding Operation Manual"

var pages: Array[PackedStringArray] = []
var wishes: Array[Dictionary] = []


func _entry(asked: String = "Why did lane 1 stop?") -> AnswerLog:
	pages.clear()
	wishes.clear()
	var entry: AnswerLog = AnswerLog.begin(asked, "15:31  LANE 1", 1.0)
	entry.page_asked.connect(func(document: String, page: String, sections: PackedStringArray, about: String) -> void: pages.append(PackedStringArray([document, page, "|".join(sections), about])))
	entry.action_asked.connect(func(action: Dictionary) -> void: wishes.append(action))
	add_child_autofree(entry)
	entry.size = Vector2(400.0, 600.0)
	return entry


func _place(page: String) -> Dictionary:
	return {"document_id": "bb_om_47_902005_gbr", "title": MANUAL, "page": page, "pdf_page": 52, "section": "Error codes"}


func _tell_all(entry: AnswerLog) -> void:
	entry.tell(&"evidence", {"items": [{"id": "D1", "source": "document", "title": "page 52: Error code J1", "place": _place("52")}, {"id": "H1", "source": "history", "title": "Before the last stop"}, {"id": "L1", "source": "live", "title": "Lane 1, live readings"}]})
	entry.tell(&"statement", {"n": 1, "kind": "simulated", "text": "Lane 1 stopped with **J1**.", "evidence": ["L1"], "citations": []})
	entry.tell(&"statement", {"n": 2, "kind": "documented", "text": "The switch is made when the shaft cannot return.", "evidence": ["D1"], "citations": [_place("52")]})
	entry.tell(&"statement", {"n": 3, "kind": "unavailable", "text": "The manual does not say how old it is.", "evidence": [], "citations": []})
	entry.tell(&"action", {"name": "highlight_sensor", "arguments": {"sensor_id": "table.switch_ts1"}, "label": "Highlight the Jam switch TS1", "asked": false})
	entry.tell(&"done", {"ms": 3240.0, "refused": 1})


func test_a_sentence_that_was_put_right_goes_where_it_belongs() -> void:
	var entry: AnswerLog = AnswerLog.begin("Why did it stop?", "Lane 1", 1.0)
	add_child_autofree(entry)
	entry.note("The history is away.")
	entry.tell(&"statement", {"n": 1, "kind": "simulated", "text": "Second.", "evidence": [], "citations": []})
	entry.tell(&"statement", {"n": 2, "kind": "simulated", "text": "Third.", "evidence": [], "citations": []})
	entry.tell(&"statement", {"n": 1, "kind": "documented", "text": "First.", "evidence": [], "citations": []})
	assert_eq(entry.statements.map(func(told: Dictionary) -> String: return told["text"]), ["First.", "Second.", "Third."])
	assert_eq(_stamps(entry).map(func(stamp: AnswerStamp) -> String: return stamp.kind), ["documented", "simulated", "simulated"])


func _stamps(entry: AnswerLog) -> Array[AnswerStamp]:
	var found: Array[AnswerStamp] = []
	found.assign(entry.find_children("*", "AnswerStamp", true, false))
	return found


func _button(entry: AnswerLog, words: String) -> BaseButton:
	for button: Node in entry.find_children("*", "Button", true, false):
		if (button as Button).text == words:
			return button as Button
	for button: Node in entry.find_children("*", "LinkButton", true, false):
		if (button as LinkButton).text.contains(words):
			return button as LinkButton
	return null


func test_every_statement_shows_what_it_rests_on() -> void:
	var entry: AnswerLog = _entry()
	_tell_all(entry)
	await wait_process_frames(2)
	var stamps: Array[AnswerStamp] = _stamps(entry)
	assert_eq(stamps.map(func(stamp: AnswerStamp) -> String: return stamp.word), ["LIVE", "MANUAL", "NOT FOUND"])
	assert_eq(stamps.map(func(stamp: AnswerStamp) -> String: return stamp.page), ["", "52", ""])
	assert_eq(stamps.map(func(stamp: AnswerStamp) -> bool: return stamp.disabled), [true, false, true], "only a page can be opened")
	stamps[1].pressed.emit()
	assert_eq(pages, [PackedStringArray(["bb_om_47_902005_gbr", "52", "Error codes", "The switch is made when the shaft cannot return."])] as Array[PackedStringArray])
	var button: BaseButton = _button(entry, "Highlight the Jam switch TS1")
	button.pressed.emit()
	assert_eq(wishes.size(), 1)
	assert_eq(wishes[0]["name"], "highlight_sensor")
	assert_eq(entry.outcome, "done")


## The pages stand under a statement, by manual. Each opens; what has no room stands in the list of sources.
func test_the_pages_of_a_statement() -> void:
	var entry: AnswerLog = _entry()
	var cited: Array = ["52", "53", "54"].map(_place)
	cited.insert(1, {"document_id": "GS-TS-47-902739-000", "title": "Brunswick GS-Series Service Manual — Section 6: Troubleshooting", "page": "6-5", "pdf_page": 5, "section": ""})
	assert_eq(AnswerLog.pages_line(cited), "Operation Manual [url=0]52[/url], [url=2]53[/url], [url=3]54[/url]  ·  Troubleshooting [url=1]6-5[/url]")
	cited.append_array(["55", "52", "56", "57"].map(_place))
	assert_true(AnswerLog.pages_line(cited).ends_with("  ·  [url=more]2 more[/url]"))
	entry.tell(&"evidence", {"items": [{"id": "D1", "source": "document", "title": "page 52", "place": _place("52")}]})
	entry.tell(&"statement", {"n": 1, "kind": "documented", "text": "The switch is made.", "evidence": ["D1"], "citations": cited})
	entry.tell(&"done", {"ms": 1.0, "refused": 0})
	var links: RichTextLabel = entry.find_children("*", "RichTextLabel", true, false).back() as RichTextLabel
	links.meta_clicked.emit("1")
	assert_eq(pages.back(), PackedStringArray(["GS-TS-47-902739-000", "6-5", "", "The switch is made."]))
	links.meta_clicked.emit("more")
	assert_true((entry.get_node("Sources") as Control).visible)


## An action names only a page. The entry knows what it said of it, and before it has said anything the
## manual that was found counts, not the game's own data on the same page.
func test_what_an_entry_means_on_a_page() -> void:
	var om: String = "bb_om_47_902005_gbr"
	var entry: AnswerLog = _entry("Show me the page.")
	var place: Callable = func(section: String) -> Dictionary: return {"document_id": om, "title": MANUAL, "page": "52", "pdf_page": 52, "section": section}
	entry.tell(&"evidence", {"items": [
		{"id": "S1", "source": "simulator", "title": "Note on code EJ", "place": place.call("Error Codes, Table 1")},
		{"id": "S2", "source": "simulator", "title": "Without a page", "place": null},
		{"id": "D1", "source": "document", "title": "page 52", "place": place.call("Codes › Error code J1")},
		{"id": "D2", "source": "document", "title": "page 52", "place": place.call("Codes › Error code EJ")},
	]})
	assert_true(entry.ask_for(om, "52"))
	assert_eq(pages.back(), PackedStringArray([om, "52", "Codes › Error code J1", "Show me the page."]))
	entry.tell(&"statement", {"n": 1, "kind": "documented", "text": "EJ is a jam.", "evidence": ["S1", "D2"], "citations": [place.call("Error Codes, Table 1"), place.call("Codes › Error code EJ")]})
	assert_true(entry.ask_for(om, "52"))
	assert_eq(pages.back(), PackedStringArray([om, "52", "Error Codes, Table 1|Codes › Error code EJ", "EJ is a jam."]))
	assert_false(entry.ask_for(om, "53"))
	assert_eq(pages.size(), 2)


func test_the_words_run_in_and_then_stand() -> void:
	var entry: AnswerLog = _entry()
	entry.tell(&"statement", {"n": 1, "kind": "simulated", "text": "Lane 1 stopped with J1. ".repeat(12), "evidence": [], "citations": []})
	var text: RichTextLabel = (entry.find_children("*", "RichTextLabel", true, false).back() as RichTextLabel)
	assert_eq(text.visible_characters, 0)
	await wait_process_frames(3)
	assert_between(text.visible_characters, 1, text.get_total_character_count())
	assert_true(await wait_until(func() -> bool: return text.visible_characters == -1, 4.0), "all of it is shown in the end")
	await wait_process_frames(2)
	assert_false(entry.is_processing(), "a finished entry costs nothing")


func test_an_entry_as_plain_text() -> void:
	var entry: AnswerLog = _entry()
	_tell_all(entry)
	assert_eq(entry.as_text(), "Why did lane 1 stop?\n\nLane 1 stopped with J1. [live]\nThe switch is made when the shaft cannot return. [Operation Manual, p. 52]\nThe manual does not say how old it is. [not found]")


func test_the_sources_can_be_opened() -> void:
	var entry: AnswerLog = _entry()
	_tell_all(entry)
	var button: BaseButton = _button(entry, "Sources (3)")
	button.pressed.emit()
	assert_true((entry.get_node("Sources") as Control).visible)
	(_button(entry, "page 52") as LinkButton).pressed.emit()
	assert_eq(pages.size(), 1)
	button.pressed.emit()
	assert_false((entry.get_node("Sources") as Control).visible)


func test_an_answer_that_breaks_off_can_be_asked_again() -> void:
	var entry: AnswerLog = _entry("What does J1 mean?")
	var again: PackedStringArray = PackedStringArray()
	entry.retry_asked.connect(func(question: String) -> void: again.append(question))
	entry.tell(&"statement", {"n": 1, "kind": "documented", "text": "The switch is made.", "evidence": ["D1"], "citations": [_place("52")]})
	entry.break_off("the answer ended early")
	assert_eq(entry.outcome, "the answer ended early")
	assert_eq(entry.notices, PackedStringArray(["The answer broke off: the answer ended early."]))
	_button(entry, "Ask again").pressed.emit()
	assert_eq(again, PackedStringArray(["What does J1 mean?"]))
	assert_eq(entry.statements.size(), 1, "what was told stays")


func test_a_page_cannot_bring_marks_of_its_own() -> void:
	var entry: AnswerLog = _entry("[img]res://icon.png[/img] [b]?")
	entry.tell(&"statement", {"n": 1, "kind": "simulated", "text": "[url=0]trick[/url]", "evidence": [], "citations": []})
	for node: Node in entry.find_children("*", "RichTextLabel", true, false):
		var text: String = (node as RichTextLabel).get_parsed_text()
		assert_true(text.contains("[img]res://icon.png[/img] [b]?") or text.contains("[url=0]trick[/url]"), text)


func test_the_size_of_the_letters() -> void:
	var entry: AnswerLog = _entry()
	_tell_all(entry)
	var text: RichTextLabel = entry.find_children("*", "RichTextLabel", true, false)[0] as RichTextLabel
	assert_eq(text.get_theme_font_size(&"normal_font_size"), AnswerLog.TEXT_SIZE)
	entry.set_text_scale(1.5)
	assert_eq(text.get_theme_font_size(&"normal_font_size"), roundi(AnswerLog.TEXT_SIZE * 1.5))
	assert_eq(text.get_theme_font_size(&"bold_font_size"), roundi(AnswerLog.TEXT_SIZE * 1.5))
