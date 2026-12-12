extends GutTest
## AssistantCommandValidator: Godot validates every assistant response again (SPEC section 18).
## The closed command set comes from data/schemas/ai_response.schema.json; malformed commands are
## dropped one by one with a reason, a malformed response is refused as a whole, and the level's
## permissions gate commands exactly as the backend does (docs/adr/0002 point 6).

const GS_DOC: String = "GS-TS-47-902739-000"
const GOOD: Dictionary = {"type": "focus_camera", "component_id": "table.swing_shaft"}

var lane: LaneController = null
var validator: AssistantCommandValidator = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	lane = LaneController.new()
	add_child_autofree(lane)
	assert_true(lane.force_fault("J1", "foreign_object", 0), "J1 can be forced")
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J1", "the CPU shows J1")
	validator = AssistantCommandValidator.new(Config.core_data())


func after_each() -> void:
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")


func _context() -> Dictionary:
	return lane.context_snapshot({})


func _response(commands: Variant) -> Dictionary:
	return {"message": "m", "citations": [{"doc_id": GS_DOC, "page": "6-12", "section": "Section 6", "pdf_page": 12.0}], "commands": commands, "provider": "offline_fallback"}


## Validates [GOOD, bad] and returns the one rejection's reason (the good command must survive).
func _reject_reason(bad: Variant) -> String:
	var result: Dictionary = validator.validate_response(_response([GOOD, bad]), _context(), "")
	assert_true(result["ok"], "a bad command does not refuse the whole response: %s" % result["error"])
	assert_eq(result["commands"], [GOOD], "the valid command survives")
	var rejected: Array = result["rejected"]
	assert_eq(rejected.size(), 1, "exactly one command rejected")
	if rejected.size() != 1:
		return ""
	assert_eq(rejected[0]["index"], 1)
	return str(rejected[0]["reason"])


func test_schema_defines_the_closed_command_set() -> void:
	assert_true(validator.ok, validator.load_error)
	assert_eq(Array(validator.command_types()), ["clear_highlights", "demonstrate_normal_operation", "focus_camera", "highlight", "show_doc_reference", "show_info", "show_repair_step"])


func test_valid_response_accepted() -> void:
	var commands: Array = [
		{"type": "highlight", "component_ids": ["table.swing_shaft", "table.assembly", "table.swing_shaft"], "role": "suspected"},
		{"type": "focus_camera", "component_id": "table.swing_shaft"},
		{"type": "show_info", "component_id": "table.switch_ts1"},
		{"type": "show_repair_step", "step_id": "remove_stuck_object"},
		{"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"},
		{"type": "show_doc_reference", "doc_id": GS_DOC, "page": "6-12"},
		{"type": "clear_highlights"},
	]
	var result: Dictionary = validator.validate_response(_response(commands), _context(), "What should I inspect first?")
	assert_true(result["ok"], result["error"])
	assert_eq(result["rejected"], [])
	assert_eq((result["commands"] as Array).size(), 7)
	assert_eq(result["commands"][0]["component_ids"], ["table.swing_shaft", "table.assembly"], "duplicate ids removed")
	assert_eq(result["provider"], "offline_fallback")
	assert_eq(result["citations"], [{"doc_id": GS_DOC, "page": "6-12", "section": "Section 6", "pdf_page": 12}], "JSON's float pdf_page is an integer")


func test_unknown_type_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "run_gdscript", "code": "get_tree().quit()"}), "unknown command type")
	assert_string_contains(_reject_reason({"component_id": "table.swing_shaft"}), "unknown command type")


func test_extra_key_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "focus_camera", "component_id": "table.swing_shaft", "speed": 3}), "unexpected key 'speed'")
	assert_string_contains(_reject_reason({"type": "clear_highlights", "scope": "all"}), "unexpected key 'scope'")


func test_missing_key_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "focus_camera"}), "missing key 'component_id'")
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": ["table.swing_shaft"]}), "missing key 'role'")
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": GS_DOC}), "missing key 'page'")


func test_unknown_component_id_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "focus_camera", "component_id": "table.flux_capacitor"}), "unknown component id")
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": ["table.swing_shaft", "sweep.warp_core"], "role": "suspected"}), "unknown component id")


func test_component_id_regex_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "show_info", "component_id": "Table.Swing-Shaft"}), "does not match")
	assert_string_contains(_reject_reason({"type": "focus_camera", "component_id": "table.swing_shaft.1"}), "does not match")
	assert_string_contains(_reject_reason({"type": "focus_camera", "component_id": 12}), "expected")
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": [], "role": "suspected"}), "fewer than 1")


func test_red_and_reserved_roles_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "confirmed"}), "reserved")
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "verified"}), "reserved")
	assert_string_contains(_reject_reason({"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "red"}), "is not one of")


func test_unknown_step_rejected() -> void:
	assert_string_contains(_reject_reason({"type": "show_repair_step", "step_id": "press_fix_button"}), "unknown step id")
	assert_string_contains(_reject_reason({"type": "show_repair_step", "step_id": "Remove Stuck Object"}), "does not match")


func test_bad_page_label_and_unknown_doc_rejected() -> void:
	# A bare "12" is a valid page label shape since the contract allows the GS-X manuals' plain
	# page numbers ("38"); it is still not a page of the GS manual, whose pages are "6-N".
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": GS_DOC, "page": "12"}), "is not a page of %s" % GS_DOC)
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": GS_DOC, "page": "6-1-2"}), "does not match")
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": GS_DOC, "page": 12}), "expected")
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": GS_DOC, "page": "6-99"}), "is not a page")
	assert_string_contains(_reject_reason({"type": "show_doc_reference", "doc_id": "made_up_manual", "page": "6-12"}), "unknown document")


func test_non_object_command_rejected() -> void:
	assert_string_contains(_reject_reason("focus_camera table.swing_shaft"), "not an object")
	assert_string_contains(_reject_reason(null), "not an object")


func test_whole_response_refused() -> void:
	var ctx: Dictionary = _context()
	var cases: Array = [
		["not an object", "message"],
		[{"citations": [], "commands": []}, "missing key 'message'"],
		[{"message": "m", "citations": [], "commands": {"type": "clear_highlights"}}, "response.commands: expected"],
		[{"message": "m", "citations": [], "commands": "clear_highlights"}, "response.commands: expected"],
		[{"message": "m", "commands": []}, "missing key 'citations'"],
		[{"message": 3, "citations": [], "commands": []}, "response.message: expected"],
		[{"message": "m", "citations": [], "commands": [], "actual_fault": "J1"}, "unexpected key 'actual_fault'"],
		[{"message": "m", "citations": [{"doc_id": GS_DOC, "page": 12, "section": "s"}], "commands": []}, "citations[0].page"],
		[{"message": "m", "citations": [{"doc_id": GS_DOC, "page": "6-12"}], "commands": []}, "missing key 'section'"],
		[{"message": "m", "citations": [], "commands": [], "provider": ""}, "response.provider"],
	]
	for case: Array in cases:
		var result: Dictionary = validator.validate_response(case[0], ctx, "")
		assert_false(result["ok"], "refused: %s" % JSON.stringify(case[0]))
		if case[0] is Dictionary:
			assert_string_contains(str(result["error"]), str(case[1]))
		assert_eq(result["commands"], [], "no command survives a refused response")


func test_unknown_citation_document_dropped() -> void:
	var raw: Dictionary = _response([])
	(raw["citations"] as Array).append({"doc_id": "invented_doc", "page": "1-1", "section": "x"})
	var result: Dictionary = validator.validate_response(raw, _context(), "")
	assert_true(result["ok"])
	assert_eq((result["citations"] as Array).size(), 1)
	assert_eq(result["rejected"][0]["kind"], "citation")


func test_expert_level_gates_commands() -> void:
	Config.set_assistance_level(&"expert")
	var ctx: Dictionary = _context()
	var result: Dictionary = validator.validate_response(_response([
		{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected"},
		{"type": "focus_camera", "component_id": "table.swing_shaft"},
		{"type": "show_repair_step", "step_id": "remove_stuck_object"},
		{"type": "focus_camera", "component_id": "table.switch_ts1"},
		{"type": "show_info", "component_id": "table.swing_shaft"},
	]), ctx, "")
	assert_true(result["ok"])
	var reasons: PackedStringArray = PackedStringArray()
	for entry: Dictionary in result["rejected"]:
		reasons.append(str(entry["reason"]))
	assert_eq(reasons.size(), 4)
	assert_string_contains(reasons[0], "highlight_suspects is not permitted")
	assert_string_contains(reasons[1], "auto_camera is not permitted")
	assert_string_contains(reasons[2], "step_guidance is not permitted")
	assert_string_contains(reasons[3], "auto_camera is not permitted")
	# The displayed code's own switch (TS1 for J1) and a component the question names stay allowed.
	assert_eq(result["commands"], [{"type": "focus_camera", "component_id": "table.switch_ts1"}])
	var named: Dictionary = validator.validate_commands([{"type": "show_info", "component_id": "table.swing_shaft"}], ctx, "Where are the pin holder swing shafts?")
	assert_eq((named["commands"] as Array).size(), 1, JSON.stringify(named["rejected"]))


func test_intermediate_unconfirmed_has_no_step_guidance() -> void:
	Config.set_assistance_level(&"intermediate")
	var checked: Dictionary = validator.validate_commands([
		{"type": "show_repair_step", "step_id": "remove_stuck_object"},
		{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"},
		{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected"},
	], _context(), "")
	assert_eq(checked["commands"], [{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected"}])
	assert_eq((checked["rejected"] as Array).size(), 2)


func test_suspect_highlight_only_for_causes_in_play() -> void:
	var checked: Dictionary = validator.validate_commands([{"type": "highlight", "component_ids": ["sweep.assembly"], "role": "suspected"}], _context(), "")
	assert_eq(checked["commands"], [])
	assert_string_contains(str(checked["rejected"][0]["reason"]), "not part of a suspected or confirmed cause")


func test_command_count_capped() -> void:
	var many: Array = []
	for i: int in 10:
		many.append({"type": "clear_highlights"})
	var checked: Dictionary = validator.validate_commands(many, _context(), "")
	assert_eq((checked["commands"] as Array).size(), AssistantCommandValidator.MAX_COMMANDS)
	assert_eq((checked["rejected"] as Array).size(), 2)


func test_non_array_commands_rejected() -> void:
	var checked: Dictionary = validator.validate_commands({"type": "clear_highlights"}, _context(), "")
	assert_eq(checked["commands"], [])
	assert_string_contains(str(checked["rejected"][0]["reason"]), "not an array")


## T3-HR-3 / F9: an answer's citation must name a page of the cited document, as a
## show_doc_reference command must. The GS manual's pages 6-1..6-21 all count; the OSM only on
## the pages the data cites.
func test_citation_of_a_page_the_document_does_not_have_dropped() -> void:
	var raw: Dictionary = _response([])
	(raw["citations"] as Array).append({"doc_id": GS_DOC, "page": "6-99", "section": "Section 6"})
	(raw["citations"] as Array).append({"doc_id": GS_DOC, "page": "9-1", "section": "Section 9"})
	(raw["citations"] as Array).append({"doc_id": GS_DOC, "page": "6-21", "section": "Section 6"})
	(raw["citations"] as Array).append({"doc_id": "bb_osm_47_902735_000", "page": "5-39", "section": "Figure 5-45"})
	var result: Dictionary = validator.validate_response(raw, _context(), "")
	assert_true(result["ok"], "a bad citation does not refuse the whole response")
	var pages: PackedStringArray = PackedStringArray()
	for citation: Dictionary in result["citations"]:
		pages.append("%s %s" % [citation["doc_id"], citation["page"]])
	assert_eq(pages, PackedStringArray(["%s 6-12" % GS_DOC, "%s 6-21" % GS_DOC, "bb_osm_47_902735_000 5-39"]))
	var rejected: Array = result["rejected"]
	assert_eq(rejected.size(), 2, "the two invented pages are dropped")
	for item: Variant in rejected:
		assert_eq((item as Dictionary)["kind"], "citation")
		assert_string_contains(str((item as Dictionary)["reason"]), "is not a page of")
