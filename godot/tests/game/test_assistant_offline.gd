extends GutTest
## OfflineAssistant: Godot's own fallback answers only from the whitelisted context, cites the
## data files, respects the assistance level, never names an unconfirmed cause as the cause, and
## every command it emits passes AssistantCommandValidator.

const GS_DOC: String = "GS-TS-47-902739-000"
## SPEC section 13 example questions.
const QUESTIONS: Array[String] = [
	"What does this code mean?", "Why did the machine stop?", "Where is the component?",
	"Show me the switch", "Highlight possible causes", "What should I inspect first?",
	"Which tool?", "What's next?", "Why is the error still active?", "Did I fix it?",
	"How does this normally work?", "Show normal vs faulty.",
]

var lane: LaneController = null
var offline: OfflineAssistant = null
var validator: AssistantCommandValidator = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	lane = LaneController.new()
	add_child_autofree(lane)
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J1")
	offline = OfflineAssistant.new(Config.core_data())
	validator = AssistantCommandValidator.new(Config.core_data())


func after_each() -> void:
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")


func _ask(question: String, scene: Dictionary = {}) -> Dictionary:
	var ctx: Dictionary = lane.context_snapshot(scene)
	var raw: Dictionary = offline.answer(question, ctx)
	var checked: Dictionary = validator.validate_response(raw, ctx, question)
	assert_true(checked["ok"], "offline answer valid: %s" % checked["error"])
	assert_eq(checked["rejected"], [], "every offline command passes the validator (%s)" % question)
	assert_eq(raw["provider"], OfflineAssistant.PROVIDER)
	return checked


func _types(answer: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for command: Dictionary in answer["commands"]:
		result.append(str(command["type"]))
	return result


func _has_citation(answer: Dictionary, doc_id: String, page: String) -> bool:
	for citation: Dictionary in answer["citations"]:
		if citation["doc_id"] == doc_id and citation["page"] == page:
			return true
	return false


func test_meaning_cites_the_code_page() -> void:
	var answer: Dictionary = _ask("What does this code mean?")
	assert_string_contains(answer["message"], "Code J1 (TS1 Jam)")
	assert_string_contains(answer["message"], "table.switch_ts1")
	assert_true(_has_citation(answer, GS_DOC, "6-12"), "cites p.6-12")
	assert_true(answer["commands"].has({"type": "show_doc_reference", "doc_id": GS_DOC, "page": "6-12"}))


func test_pin_timeout_answers_explain_the_game_interval() -> void:
	for code: String in ["09", "50", "59"]:
		var answer := _ask("What does code %s mean?" % code)
		assert_string_contains(answer["message"], "40 seconds")


func test_stopped_cites_the_state() -> void:
	var answer: Dictionary = _ask("Why did the machine stop?")
	assert_string_contains(answer["message"], "trouble light")
	assert_true(_has_citation(answer, GS_DOC, "6-3"))


## The example of Milestone 11, also while the camera is on another switch.
func test_the_affected_sensor_is_that_of_the_code() -> void:
	for question: String in ["Can you show me where the affected sensor is?", "Show me the affected switch", "Where is the sensor that failed?"]:
		for scene: Dictionary in [{}, {"camera_target": "table.switch_a"}]:
			var marks: Array = (_ask(question, scene)["commands"] as Array).filter(func(command: Dictionary) -> bool: return command["type"] == "highlight")
			assert_eq(marks, [{"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "selected"}], "%s %s" % [question, scene])


func test_beginner_inspect_highlights_all_suspects_without_naming_the_cause() -> void:
	var answer: Dictionary = _ask("What should I inspect first?")
	var message: String = answer["message"]
	assert_string_contains(message, "The pinsetter is not isolated yet.")
	assert_string_contains(message, "Suspected cause for J1")
	for word: String in ["root cause", "confirmed", "Revealed"]:
		assert_false(message.contains(word), "no cause is named as the cause: %s" % word)
	var highlight: Dictionary = answer["commands"][0]
	assert_eq(highlight["role"], "suspected")
	assert_eq(highlight["component_ids"], ["table.assembly", "table.swing_shaft", "table.switch_ts1", "table.ts1_mechanism", "wiring.switch_ts1"], "every J1 suspect, not just the drawn cause")
	assert_eq(_types(answer), PackedStringArray(["highlight", "focus_camera"]))


func test_expert_gets_no_causes_and_no_highlights() -> void:
	Config.set_assistance_level(&"expert")
	var answer: Dictionary = _ask("What should I inspect first?")
	var message: String = answer["message"]
	var drawn: Dictionary = AssistantDataIndex.for_data(Config.core_data()).cause("J1", "foreign_object")
	assert_false(message.contains(str(drawn["description"])), "the hidden cause is never described")
	assert_false(message.contains("Suspected cause"))
	assert_string_contains(message, "possible causes of code J1 on page 6-12")
	assert_false(_types(answer).has("highlight"))
	assert_false(_types(answer).has("focus_camera"))


func test_reveal_toggle_names_the_revealed_cause() -> void:
	Config.set_reveal_root_cause(true)
	var answer: Dictionary = _ask("What should I inspect first?")
	assert_string_contains(answer["message"], "Revealed root cause for J1: A pin, broken part or tool is stuck in the table")
	Config.set_reveal_root_cause(false)


func test_next_offers_alternatives_until_confirmed() -> void:
	var before: Dictionary = _ask("What's next?")
	assert_string_contains(before["message"], "If the cause is")
	assert_false(_types(before).has("show_repair_step"), "no single step while several causes are open")
	# The mechanic isolates the machine and inspects: the engine confirms the cause.
	EventBus.mechanic_stop_switch_changed.emit(false)
	var seen: InteractionResult = lane.interact(&"table.swing_shaft", &"inspect")
	assert_true(seen.allowed, seen.reason)
	assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": "foreign_object"})
	var after: Dictionary = _ask("What's next?")
	assert_string_contains(after["message"], "Next step: Remove the pin, broken part or tool")
	assert_false(after["message"].contains("not isolated"), "isolated: no stop instruction")
	assert_true(after["commands"].has({"type": "show_repair_step", "step_id": "remove_stuck_object"}))
	assert_true(after["commands"].has({"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"}))
	var inspect: Dictionary = _ask("What should I inspect first?")
	assert_string_contains(inspect["message"], "The diagnostic engine confirmed this cause")
	assert_string_contains(inspect["message"], "You have already inspected: Pin holder swing shafts.")


func test_verify_reports_the_simulator_status_only() -> void:
	var answer: Dictionary = _ask("Did I fix it?")
	assert_string_contains(answer["message"], "No verification has run yet.")
	assert_string_contains(answer["message"], "The display still shows code J1")
	assert_string_contains(answer["message"], "reads closed")


func test_where_and_normal_use_the_switch_entry() -> void:
	var where: Dictionary = _ask("Where is the TS1 switch?")
	assert_string_contains(where["message"], "Switch TS1")
	assert_true(where["commands"].has({"type": "focus_camera", "component_id": "table.switch_ts1"}))
	var normal: Dictionary = _ask("How does this normally work?")
	assert_true(normal["commands"].has({"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"}))


func test_unknown_code_and_unrelated_question_are_not_answered() -> void:
	assert_eq(_ask("What does code 99 mean?")["message"], OfflineAssistant.NOT_SUPPORTED)
	var unrelated: Dictionary = _ask("Tell me a joke")
	assert_eq(unrelated["message"], OfflineAssistant.NOT_SUPPORTED)
	assert_eq(unrelated["citations"], [])
	assert_eq(unrelated["commands"], [])


func test_every_example_question_answers_validly_at_every_level() -> void:
	for level: StringName in Config.LEVELS:
		Config.set_assistance_level(level)
		for question: String in QUESTIONS:
			var answer: Dictionary = _ask(question, {"camera_target": "table.swing_shaft", "selected_tool": "flashlight"})
			assert_false(str(answer["message"]).is_empty(), "%s / %s" % [level, question])
			for citation: Dictionary in answer["citations"]:
				assert_true(Config.core_data().doc_ids.has(str(citation["doc_id"])), "cites a known document")


## F5: the panel's quick question "Is the machine safe to work on?" gets the simulator's safety
## flags (game state, uncited) and, while a case is open and the machine is not isolated, the
## documented first step of the clearing procedure (p.6-3 step 1). It never gives a verdict.
func test_safety_question_states_the_flags_and_the_cited_first_step() -> void:
	var question: String = "Is the machine safe to work on?"
	assert_true(offline.classify(question).has("safety"), "the quick question has its own intent")
	assert_false(offline.classify("Where is the TS1 safety switch?").has("safety"), "the TS1 'safety switch' is not a safety question")
	var answer: Dictionary = _ask(question)
	var message: String = answer["message"]
	assert_ne(message, OfflineAssistant.NOT_SUPPORTED)
	assert_string_contains(message, "not isolated")
	assert_string_contains(message, "mechanic stop switch")
	assert_string_contains(message, "STOP/RUN")
	assert_true(_has_citation(answer, GS_DOC, "6-3"), "cites the clearing procedure's first step")
	assert_string_contains(message, "turn off the rear mechanic's stop switch")
	for verdict: String in ["is safe", "safe to work"]:
		assert_false(message.to_lower().contains(verdict), "no safety verdict: %s" % verdict)
	# Isolated at the rear: the flags say so; the stop step is not repeated.
	EventBus.mechanic_stop_switch_changed.emit(false)
	var isolated: Dictionary = _ask(question)
	assert_string_contains(isolated["message"], "isolated")
	assert_false(str(isolated["message"]).contains("not isolated"))
	assert_false(str(isolated["message"]).contains("turn off the rear mechanic's stop switch"))
	# Every level answers it (the flags are in every snapshot).
	for level: StringName in Config.LEVELS:
		Config.set_assistance_level(level)
		assert_ne(_ask(question)["message"], OfflineAssistant.NOT_SUPPORTED, str(level))


## EL, EJ and BA answer from data/documentation/fault_facts.json: each sentence says its source
## tag (manual with a page, field experience, inferred, simulator assumption), a fact whose source
## is {source_tag, note} with no doc_id is never cited as a page, and what the manual leaves open
## is said as "unspecified in manual".
func test_ba_meaning_shows_each_source_tag_and_the_manual_gaps() -> void:
	lane.start_lane(11, Config.MODE_SANDBOX)
	lane.clock_running = false
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"), lane.sim.last_event_error)
	assert_eq(lane.displayed_code(), "BA")
	var answer: Dictionary = _ask("What does BA mean?")
	var message: String = answer["message"]
	assert_string_contains(message, "Code BA")
	assert_string_contains(message, "The manual (GS-TS-47-902739-000 p.6-12) says:")
	assert_string_contains(message, "Inferred, not stated in the manual:")
	assert_string_contains(message, "Simulator assumption (not a Brunswick fact):")
	assert_string_contains(message, "unspecified in manual")
	assert_true(_has_citation(answer, GS_DOC, "6-12"))
	for citation: Dictionary in answer["citations"]:
		assert_true(citation.has("doc_id") and citation.has("page"), "only page citations: %s" % citation)


func test_cause_specific_facts_follow_the_assistance_level() -> void:
	lane.start_lane(11, Config.MODE_SANDBOX)
	lane.clock_running = false
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"), lane.sim.last_event_error)
	Config.set_assistance_level(&"expert")
	var expert: String = _ask("What does BA mean?")["message"]
	assert_false(expert.contains("From field experience"), "the field cause (stuck object) is a cause the expert level hides")
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(true)
	var revealed: String = _ask("What does BA mean?")["message"]
	Config.set_reveal_root_cause(false)
	assert_string_contains(revealed, "From field experience (not in the manual):")
	assert_string_contains(revealed, "motor overheats")
	assert_string_contains(revealed, "ball jam with no error code")


func test_panel_source_lines_tell_the_tags_apart() -> void:
	assert_eq(AssistantPanel.source_text({"doc_id": GS_DOC, "page": "6-12", "section": "S6", "pdf_page": 12}), "Source [manual]: %s, p. 6-12, S6 (PDF p. 12)" % GS_DOC)
	assert_eq(AssistantPanel.source_text({"source_tag": "field_experience", "note": "Kyle"}), "Source [field experience (not in the manual)]: Kyle")
	assert_eq(AssistantPanel.source_text({"source_tag": "inferred", "note": "from OM p.40"}), "Source [inferred (not stated in the manual)]: from OM p.40")
	assert_eq(AssistantPanel.source_text({"source_tag": "generic"}), "Source [generic clear flow (no code-specific procedure in the manual)]")
	assert_eq(AssistantPanel.source_text(null), "Source: unspecified in manual")
	assert_eq(AssistantPanel.source_text("gameplay_assumption"), "Provenance: gameplay_assumption")
	assert_eq(AssistantDataIndex.citation({"source_tag": "inferred", "note": "x"}), {}, "never a citation")
