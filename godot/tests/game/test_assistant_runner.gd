extends GutTest
## AssistantCommandRunner: validated commands reach the services found by group and the
## EventBus visualisation requests; a missing service is skipped with a reason; nothing changes
## machine state.

const GS_DOC: String = "GS-TS-47-902739-000"


class StubCamera:
	extends Node
	var focused: Array[StringName] = []

	func focus_on(component_id: StringName) -> void:
		focused.append(component_id)


## apply() declares a PackedStringArray: the runner converts its list.
class StubHighlightPacked:
	extends Node
	var applied: Array[Array] = []
	var cleared: Array[StringName] = []

	func apply(ids: PackedStringArray, role: StringName, source: StringName) -> void:
		applied.append([ids, role, source])

	func clear(source: StringName) -> void:
		cleared.append(source)


## focus_on() reports that it could not frame the component (CameraRig.focus_on returns false).
class StubCameraNoGeometry:
	extends Node

	func focus_on(_component_id: StringName) -> bool:
		return false


## apply() refuses (HighlightService.apply returns the refusal reason).
class StubHighlightRefusing:
	extends Node

	func apply(_ids: PackedStringArray, _role: StringName, _source: StringName) -> String:
		return "unknown component 'table.no_such_part'"

	func clear(_source: StringName) -> void:
		pass


## apply() declares a typed Array[StringName]: the runner converts its list.
class StubHighlightTyped:
	extends Node
	var applied: Array[Array] = []

	func apply(ids: Array[StringName], role: StringName, source: StringName) -> void:
		applied.append([ids, role, source])

	func clear(_source: StringName) -> void:
		pass


var runner: AssistantCommandRunner = null
var requests: Array[Array] = []


func before_each() -> void:
	ComponentRegistry.clear()
	requests = []
	EventBus.info_requested.connect(_on_info)
	EventBus.repair_step_requested.connect(_on_step)
	EventBus.doc_reference_requested.connect(_on_doc)
	EventBus.demonstration_requested.connect(_on_demo)
	runner = AssistantCommandRunner.new()
	add_child_autofree(runner)


func after_each() -> void:
	for pair: Array in _request_listeners():
		var sig: Signal = pair[0]
		if sig.is_connected(pair[1] as Callable):
			sig.disconnect(pair[1] as Callable)
	runner = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _request_listeners() -> Array[Array]:
	return [
		[EventBus.info_requested, _on_info],
		[EventBus.repair_step_requested, _on_step],
		[EventBus.doc_reference_requested, _on_doc],
		[EventBus.demonstration_requested, _on_demo],
	]


func _on_info(id: StringName) -> void:
	requests.append(["show_info", id])


func _on_step(step_id: StringName) -> void:
	requests.append(["show_repair_step", step_id])


func _on_doc(doc_id: String, page: String) -> void:
	requests.append(["show_doc_reference", doc_id, page])


func _on_demo(id: StringName) -> void:
	requests.append(["demonstrate_normal_operation", id])


func _service(node: Node, group: StringName) -> Node:
	node.add_to_group(group)
	add_child_autofree(node)
	return node


const ALL_COMMANDS: Array = [
	{"type": "focus_camera", "component_id": "table.swing_shaft"},
	{"type": "highlight", "component_ids": ["table.swing_shaft", "table.assembly"], "role": "suspected"},
	{"type": "show_info", "component_id": "table.switch_ts1"},
	{"type": "show_repair_step", "step_id": "remove_stuck_object"},
	{"type": "show_doc_reference", "doc_id": GS_DOC, "page": "6-12"},
	{"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"},
	{"type": "clear_highlights"},
]


func test_commands_reach_the_services_by_group() -> void:
	var camera: StubCamera = _service(StubCamera.new(), &"camera_rig") as StubCamera
	var highlight: StubHighlightPacked = _service(StubHighlightPacked.new(), &"highlight_service") as StubHighlightPacked
	var results: Array[Dictionary] = runner.run(ALL_COMMANDS)
	for result: Dictionary in results:
		assert_true(result["ok"], "%s ran: %s" % [result["type"], result["reason"]])
	assert_eq(camera.focused, [&"table.swing_shaft"] as Array[StringName])
	assert_eq(highlight.applied.size(), 1)
	assert_eq(highlight.applied[0][0], PackedStringArray(["table.swing_shaft", "table.assembly"]))
	assert_eq(highlight.applied[0][1], &"suspected")
	assert_eq(highlight.applied[0][2], &"assistant", "assistant highlights are tagged with their source")
	assert_eq(highlight.cleared, [&"assistant"] as Array[StringName], "clear_highlights clears only the assistant's highlights")
	assert_eq(requests, [
		["show_info", &"table.switch_ts1"],
		["show_repair_step", &"remove_stuck_object"],
		["show_doc_reference", GS_DOC, "6-12"],
		["demonstrate_normal_operation", &"table.switch_ts1"],
	])


func test_typed_array_service_signature_is_adapted() -> void:
	var highlight: StubHighlightTyped = _service(StubHighlightTyped.new(), &"highlight_service") as StubHighlightTyped
	runner.run([{"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "selected"}])
	assert_eq(highlight.applied.size(), 1)
	assert_eq(highlight.applied[0][0], [&"table.switch_ts1"] as Array[StringName])


func test_missing_services_are_skipped_with_a_reason() -> void:
	var results: Array[Dictionary] = runner.run(ALL_COMMANDS)
	assert_eq(results.size(), ALL_COMMANDS.size())
	assert_false(results[0]["ok"])
	assert_string_contains(str(results[0]["reason"]), "no 'camera_rig' service")
	assert_false(results[1]["ok"])
	assert_string_contains(str(results[1]["reason"]), "no 'highlight_service' service")
	assert_false(results[6]["ok"])
	assert_eq(requests.size(), 4, "the EventBus requests still go out")


func test_service_without_the_method_is_skipped() -> void:
	_service(Node.new(), &"camera_rig")
	var results: Array[Dictionary] = runner.run([ALL_COMMANDS[0]])
	assert_false(results[0]["ok"])
	assert_string_contains(str(results[0]["reason"]), "has no focus_on()")


func test_reserved_roles_and_unknown_types_never_run() -> void:
	var highlight: StubHighlightPacked = _service(StubHighlightPacked.new(), &"highlight_service") as StubHighlightPacked
	var results: Array[Dictionary] = runner.run([
		{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "confirmed"},
		{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "verified"},
		{"type": "repair", "component_id": "table.swing_shaft"},
		"clear_highlights",
	])
	assert_eq(results.size(), 4, "every command gets a result")
	for result: Dictionary in results:
		assert_false(result["ok"])
	assert_eq(highlight.applied, [] as Array[Array], "no red or green from the assistant")
	assert_eq(highlight.cleared, [] as Array[StringName])


func test_runs_the_answers_on_the_event_bus() -> void:
	var camera: StubCamera = _service(StubCamera.new(), &"camera_rig") as StubCamera
	EventBus.assistant_answered.emit({"message": "m", "citations": [], "commands": [{"type": "focus_camera", "component_id": "table.switch_ts1"}], "rejected": [], "provider": "godot_offline", "offline": true})
	assert_eq(camera.focused, [&"table.switch_ts1"] as Array[StringName])


func test_running_commands_never_changes_the_machine() -> void:
	Config.set_assistance_level(&"beginner")
	var lane: LaneController = LaneController.new()
	add_child_autofree(lane)
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	EventBus.ball_detected.emit()
	_service(StubCamera.new(), &"camera_rig")
	_service(StubHighlightPacked.new(), &"highlight_service")
	var before: Array = [lane.machine_state(), lane.displayed_code(), lane.trouble_light(), lane.verification_status(), lane.sensor_readings(), lane.diagnosis(), lane.completed_steps()]
	runner.run(ALL_COMMANDS)
	var after: Array = [lane.machine_state(), lane.displayed_code(), lane.trouble_light(), lane.verification_status(), lane.sensor_readings(), lane.diagnosis(), lane.completed_steps()]
	assert_eq(after, before, "visualisation commands change nothing in the core")
	assert_eq(lane.displayed_code(), "J1")


## T3-HR-1 / F1: a request nobody shows is a skip, never a success.
func test_requests_without_a_listener_are_skipped() -> void:
	for pair: Array in _request_listeners():
		(pair[0] as Signal).disconnect(pair[1] as Callable)
	for sig: Signal in [EventBus.info_requested, EventBus.repair_step_requested, EventBus.doc_reference_requested]:
		assert_eq(sig.get_connections().size(), 0, "precondition: nothing listens to %s" % sig.get_name())
	var results: Array[Dictionary] = runner.run([ALL_COMMANDS[2], ALL_COMMANDS[3], ALL_COMMANDS[4]])
	for result: Dictionary in results:
		assert_false(result["ok"], "%s is not reported as shown" % result["type"])
		assert_string_contains(str(result["reason"]), "no service shows")


## A listener that cannot show the request (unknown step, not allowed at this level) declines it.
func test_a_declined_request_is_skipped_with_the_reason() -> void:
	var decline: Callable = func(_id: StringName) -> void: runner.decline("step guidance is not permitted at this level")
	EventBus.repair_step_requested.connect(decline)
	var results: Array[Dictionary] = runner.run([ALL_COMMANDS[3], ALL_COMMANDS[2]])
	EventBus.repair_step_requested.disconnect(decline)
	assert_false(results[0]["ok"], "the declined step is not reported as shown")
	assert_eq(results[0]["reason"], "step guidance is not permitted at this level")
	assert_true(results[1]["ok"], "a decline applies only to the request it answered")
	runner.decline("outside a request")
	assert_true(runner.run([ALL_COMMANDS[2]])[0]["ok"], "a decline outside a request changes nothing")


## F1: the service's own refusal (false, or a refusal string) is a skip.
func test_service_refusals_are_skipped() -> void:
	_service(StubCameraNoGeometry.new(), &"camera_rig")
	_service(StubHighlightRefusing.new(), &"highlight_service")
	var results: Array[Dictionary] = runner.run([ALL_COMMANDS[0], ALL_COMMANDS[1]])
	assert_false(results[0]["ok"], "focus_on returned false: the camera did not move")
	assert_string_contains(str(results[0]["reason"]), "focus_on")
	assert_false(results[1]["ok"], "apply refused")
	assert_string_contains(str(results[1]["reason"]), "unknown component")


## T3-HR-2 / F4: the assistant's highlights were allowed for the level they were drawn at; a real
## level change (or reveal toggle change) withdraws them, a no-op settings change does not.
func test_level_change_clears_the_assistant_highlights() -> void:
	Config.set_assistance_level(&"beginner")
	var highlight: StubHighlightPacked = _service(StubHighlightPacked.new(), &"highlight_service") as StubHighlightPacked
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.game_mode)
	assert_eq(highlight.cleared, [] as Array[StringName], "nothing changed: the highlights stay")
	Config.set_assistance_level(&"expert")
	assert_eq(highlight.cleared, [&"assistant"] as Array[StringName], "expert: the assistant's highlights go")
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(true)
	assert_eq(highlight.cleared.size(), 3, "back to beginner and the reveal toggle each withdraw them")
	Config.set_reveal_root_cause(false)
	Config.set_assistance_level(&"beginner")
