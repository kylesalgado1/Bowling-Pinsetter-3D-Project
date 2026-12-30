class_name AssistantCommandRunner
extends Node
## Runs the assistant's VALIDATED commands (SPEC sections 14 and 18) by asking the scene
## services for visualisations. It never changes machine state, never moves the player or a
## mechanical part and never performs a repair: the closed command set only reaches the camera,
## the highlight service and the EventBus visualisation requests.
##
## - focus_camera                 -> group "camera_rig":        focus_on(component_id)
## - highlight                    -> group "highlight_service": apply(component_ids, role, &"assistant")
## - clear_highlights             -> group "highlight_service": clear(&"assistant")
## - show_info                    -> EventBus.info_requested(component_id)
## - show_repair_step             -> EventBus.repair_step_requested(step_id)
## - show_doc_reference           -> EventBus.doc_reference_requested(doc_id, page)
## - demonstrate_normal_operation -> EventBus.demonstration_requested(component_id)
##
## A missing service (headless tests, a scene without a camera rig) skips the command with a
## logged reason; nothing crashes. So does a service that refuses (focus_on returns false,
## apply returns its refusal), an EventBus request nobody listens to, and a request its listener
## declines (decline(reason) during the emission: the panel had no data to show, or the level
## does not allow it). A command is reported as ran only when something showed it. Commands are expected to come from AssistantCommandValidator;
## the runner still re-checks each command's type and argument types and refuses anything else,
## including any highlight role the core reserves ("confirmed", "verified").
##
## With listen_to_bus (default) the runner runs the commands of every EventBus.assistant_answered.
##
## Its highlights were allowed for the assistance level they were drawn at: a real change of the
## level or of the reveal toggle (Config.settings_changed) clears the assistant's highlight source
## (SPEC section 19: no automatic highlighting at expert). gameplay_assumption: any real change,
## toward beginner too, withdraws them; the player asks again for the new level's highlights.

signal command_ran(command: Dictionary, ok: bool, reason: String)

const GROUP: StringName = &"assistant_command_runner"
const SOURCE: StringName = &"assistant"
const CAMERA_GROUP: StringName = &"camera_rig"
const HIGHLIGHT_GROUP: StringName = &"highlight_service"
const ASSISTANT_ROLES: PackedStringArray = ["suspected", "repair_step", "selected"]

## Run the commands of every answer on the EventBus.
@export var listen_to_bus: bool = true
## [{"type", "ok", "reason"}] of the last run.
var last_results: Array[Dictionary] = []

## True while an EventBus request is being emitted (listeners may decline it).
var _requesting: bool = false
var _declined: String = ""
## The level and reveal toggle the assistant's current highlights were drawn for.
var _level: StringName = &""
var _reveal: bool = false


func _enter_tree() -> void:
	add_to_group(GROUP)
	# Connected on every (re-)entry, so a reparented runner keeps running answers.
	if listen_to_bus and not EventBus.assistant_answered.is_connected(_on_assistant_answered):
		EventBus.assistant_answered.connect(_on_assistant_answered)
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	if not Config.settings_changed.is_connected(_on_settings_changed):
		Config.settings_changed.connect(_on_settings_changed)


func _exit_tree() -> void:
	if EventBus.assistant_answered.is_connected(_on_assistant_answered):
		EventBus.assistant_answered.disconnect(_on_assistant_answered)
	if Config.settings_changed.is_connected(_on_settings_changed):
		Config.settings_changed.disconnect(_on_settings_changed)


## Called by a listener of info_requested, repair_step_requested or doc_reference_requested,
## during that emission, when it cannot show the request: the command is then reported skipped
## with this reason. Outside an emission it does nothing.
func decline(reason: String) -> void:
	if _requesting and _declined.is_empty():
		_declined = reason if not reason.is_empty() else "the request was declined"


## Runs the commands in order. Returns [{"type", "ok", "reason"}] (reason says why one was skipped).
func run(commands: Array) -> Array[Dictionary]:
	last_results = []
	for raw: Variant in commands:
		var command: Dictionary = raw if raw is Dictionary else {}
		var reason: String = _run_one(command)
		var ok: bool = reason.is_empty()
		if not ok:
			print("AssistantCommandRunner: %s skipped: %s" % [command.get("type", "?"), reason])
		last_results.append({"type": str(command.get("type", "")), "ok": ok, "reason": reason})
		command_ran.emit(command, ok, reason)
	return last_results


func _on_assistant_answered(answer: Dictionary) -> void:
	var commands: Variant = answer.get("commands")
	if commands is Array:
		# The answer keeps its shape, so the lane of the question is asked from the client.
		var client: AssistantClient = get_tree().get_first_node_in_group(AssistantClient.GROUP) as AssistantClient
		run(on_lane(commands, client.lane_number if client != null else 1))


## The commands of an answer about another lane, pointed at the parts of that lane's machine. They
## were checked with the plain parts. A demonstration runs on the machine that can show it.
static func on_lane(commands: Array, lane: int) -> Array:
	if lane <= 1:
		return commands
	var result: Array = commands.duplicate(true)
	for raw: Variant in result:
		if not (raw is Dictionary) or (raw as Dictionary).get("type") == "demonstrate_normal_operation":
			continue
		var command: Dictionary = raw
		if command.has("component_id"):
			command["component_id"] = String(ComponentRegistry.mounted_id(StringName(str(command["component_id"])), lane))
		if command.get("component_ids") is Array:
			command["component_ids"] = (command["component_ids"] as Array).map(func(id: Variant) -> String: return String(ComponentRegistry.mounted_id(StringName(str(id)), lane)))
	return result


func _on_settings_changed() -> void:
	if Config.assistance_level == _level and Config.reveal_root_cause == _reveal:
		return
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	_call_service(HIGHLIGHT_GROUP, &"clear", [SOURCE])


## "" when the command ran, else why it was skipped.
func _run_one(command: Dictionary) -> String:
	match str(command.get("type", "")):
		"focus_camera":
			var id: Variant = command.get("component_id")
			if not (id is String):
				return "component_id is not a string"
			return _call_service(CAMERA_GROUP, &"focus_on", [StringName(str(id))])
		"highlight":
			var ids: Variant = command.get("component_ids")
			var role: Variant = command.get("role")
			if not (ids is Array) or not (role is String) or not ASSISTANT_ROLES.has(str(role)):
				return "malformed highlight"
			var names: Array[StringName] = []
			for id: Variant in ids:
				if not (id is String):
					return "malformed highlight"
				names.append(StringName(str(id)))
			return _call_service(HIGHLIGHT_GROUP, &"apply", [names, StringName(str(role)), SOURCE])
		"clear_highlights":
			return _call_service(HIGHLIGHT_GROUP, &"clear", [SOURCE])
		"show_info":
			var info_id: Variant = command.get("component_id")
			if not (info_id is String):
				return "component_id is not a string"
			return _request(EventBus.info_requested, [StringName(str(info_id))], "info cards")
		"show_repair_step":
			var step: Variant = command.get("step_id")
			if not (step is String):
				return "step_id is not a string"
			return _request(EventBus.repair_step_requested, [StringName(str(step))], "repair steps")
		"show_doc_reference":
			var doc: Variant = command.get("doc_id")
			var page: Variant = command.get("page")
			if not (doc is String) or not (page is String):
				return "doc_id or page is not a string"
			return _request(EventBus.doc_reference_requested, [str(doc), str(page)], "document references")
		"demonstrate_normal_operation":
			var demo_id: Variant = command.get("component_id")
			if not (demo_id is String):
				return "component_id is not a string"
			return _request(EventBus.demonstration_requested, [StringName(str(demo_id))], "demonstrations")
	return "unknown command type"


## Emits a visualisation request. "" when a listener took it, else why it was not shown.
func _request(request: Signal, args: Array, what: String) -> String:
	if request.get_connections().is_empty():
		return "no service shows %s" % what
	_requesting = true
	_declined = ""
	match args.size():
		1:
			request.emit(args[0])
		2:
			request.emit(args[0], args[1])
	_requesting = false
	var reason: String = _declined
	_declined = ""
	return reason


## Calls method on the first node of a group, adapting list arguments to the parameter types the
## service declares (PackedStringArray, Array[String], Array[StringName] or Array).
func _call_service(group: StringName, method: StringName, args: Array) -> String:
	if not is_inside_tree():
		return "the runner is not in the scene tree"
	var service: Node = get_tree().get_first_node_in_group(group)
	if service == null:
		return "no '%s' service in the scene" % group
	if not service.has_method(method):
		return "the '%s' service has no %s()" % [group, method]
	var declared: Array = _declared_args(service, method)
	if not declared.is_empty() and declared.size() < args.size():
		return "%s.%s() takes %d argument(s), the command needs %d" % [group, method, declared.size(), args.size()]
	var call_args: Array = []
	for i: int in args.size():
		call_args.append(_adapt(args[i], declared[i] if i < declared.size() else {}))
	var outcome: Variant = service.callv(method, call_args)
	# focus_on returns false when the component has no geometry; HighlightService.apply returns
	# its refusal. Neither is reported as shown.
	if outcome is bool and not bool(outcome):
		return "%s.%s() did not apply it" % [group, method]
	if (outcome is String or outcome is StringName) and not str(outcome).is_empty():
		return str(outcome)
	return ""


static func _declared_args(service: Object, method: StringName) -> Array:
	for info: Dictionary in service.get_method_list():
		if StringName(str(info.get("name", ""))) == method:
			return info.get("args", [])
	return []


## A list argument converted to what the service declares; other values pass unchanged.
static func _adapt(value: Variant, declared: Dictionary) -> Variant:
	if not (value is Array):
		return value
	var items: Array = value
	var type: int = int(declared.get("type", TYPE_NIL))
	if type == TYPE_PACKED_STRING_ARRAY:
		var packed: PackedStringArray = PackedStringArray()
		for item: Variant in items:
			packed.append(str(item))
		return packed
	if type == TYPE_ARRAY and int(declared.get("hint", 0)) == PROPERTY_HINT_ARRAY_TYPE:
		var element: String = str(declared.get("hint_string", ""))
		if element == "String":
			var strings: Array[String] = []
			for item: Variant in items:
				strings.append(str(item))
			return strings
		if element == "StringName":
			var names: Array[StringName] = []
			for item: Variant in items:
				names.append(StringName(str(item)))
			return names
	if type == TYPE_ARRAY:
		var plain: Array = []
		plain.append_array(items)
		return plain
	return value
