class_name AssistantCommandValidator
extends RefCounted
## Godot's own validation of every assistant response (SPEC section 18: "backend validates ->
## Godot validates again -> allowed commands run"). It never trusts the backend.
##
## 1. Shape: the response and each command are checked against the contract files themselves,
##    data/schemas/ai_response.schema.json and common.schema.json, read at load time and
##    interpreted here (the subset of JSON Schema those files use: $ref, oneOf, const, enum, type,
##    required, properties, additionalProperties, items, minItems, minLength, pattern, minimum).
##    The closed command set is the schema's oneOf list; an unknown type is rejected.
## 2. Meaning: every component id exists in the registry (Config.core_data().components), every
##    step id belongs to a procedure of the codes in play, every cited or referenced document is
##    known and every cited or referenced page is a page of that document; a show_doc_reference
##    document must also be offered in this context (available_docs; the backend checks the same,
##    backend/assistant/validation.py). A bad citation is dropped on its own with a reason. No role can mark a part red
##    ("confirmed" / "verified" are reserved for the diagnostic engine and repair verification).
## 3. Level: the same permission gating as backend/assistant/validation.py (_check), from the
##    context snapshot that was sent (AssistantPolicy), so both sides agree.
##
## A malformed response as a whole (not an object, missing or extra keys, a wrong type, a
## malformed citation, commands not an array) is refused entirely: the caller falls back to the
## offline assistant. A bad command is dropped on its own with a reason; the others survive.

const RESPONSE_SCHEMA_FILE: String = "schemas/ai_response.schema.json"
const COMMON_SCHEMA_FILE: String = "schemas/common.schema.json"
const RESPONSE_DOC: String = "ai_response.schema.json"
const COMMON_DOC: String = "common.schema.json"
## gameplay_assumption (backend/assistant/validation.py MAX_COMMANDS): one answer cannot flood the scene.
const MAX_COMMANDS: int = 8
## gameplay_assumption (validation.py MAX_HIGHLIGHT_IDS): the largest suspect set (code 10) has 11.
const MAX_HIGHLIGHT_IDS: int = 12
## Highlight roles only the core may set (SPEC section 15): never accepted from the assistant.
const RESERVED_ROLES: PackedStringArray = ["confirmed", "verified"]

## False when the schemas could not be loaded: every response is then refused.
var ok: bool = false
var load_error: String = ""
var index: AssistantDataIndex = null
## command type -> its schema (from the oneOf list of $defs.command).
var command_schemas: Dictionary = {}

var _docs: Dictionary = {}
var _regex_cache: Dictionary = {}


func _init(core: CoreData = null) -> void:
	var data: CoreData = core if core != null else Config.core_data()
	index = AssistantDataIndex.for_data(data)
	if data == null:
		load_error = "no data"
		return
	var response: Variant = AssistantDataIndex._read_json(data.root.path_join(RESPONSE_SCHEMA_FILE))
	var common: Variant = AssistantDataIndex._read_json(data.root.path_join(COMMON_SCHEMA_FILE))
	if not (response is Dictionary) or not (common is Dictionary):
		load_error = "cannot read the assistant response schemas under %s" % data.root
		return
	_docs[RESPONSE_DOC] = response
	_docs[COMMON_DOC] = common
	var command_def: Variant = _pointer(response, "/$defs/command")
	var options: Variant = (command_def as Dictionary).get("oneOf") if command_def is Dictionary else null
	if not (options is Array):
		load_error = "ai_response.schema.json has no $defs.command.oneOf"
		return
	for option: Variant in options:
		var type_const: Variant = _pointer(option, "/properties/type/const")
		if type_const is String:
			command_schemas[type_const] = option
	if command_schemas.is_empty():
		load_error = "ai_response.schema.json defines no command types"
		return
	ok = true


## The closed set of command types, sorted.
func command_types() -> PackedStringArray:
	return AssistantDataIndex._sorted_keys(command_schemas)


## Validates a whole response against the context snapshot that was sent with the question.
## Returns {"ok": bool, "error": String, "message": String, "citations": Array,
## "commands": Array (valid, normalised), "rejected": Array of {"kind", "index", "reason", "raw"},
## "provider": String}.
func validate_response(raw: Variant, context: Dictionary, question: String = "") -> Dictionary:
	var result: Dictionary = {"ok": false, "error": "", "message": "", "citations": [], "commands": [], "rejected": [], "provider": ""}
	if not ok:
		result["error"] = "validator not loaded: " + load_error
		return result
	if not (raw is Dictionary):
		result["error"] = "the response is not a JSON object"
		return result
	var response: Dictionary = raw
	# The shell is checked with the commands emptied: commands are validated one by one below,
	# so one bad command never refuses the whole answer. A non-array "commands" still fails here.
	var shell: Dictionary = response.duplicate()
	if shell.get("commands") is Array:
		shell["commands"] = []
	var problem: String = schema_problem(shell, _docs[RESPONSE_DOC], RESPONSE_DOC, "response")
	if not problem.is_empty():
		result["error"] = problem
		return result
	result["message"] = str(response["message"])
	result["provider"] = str(response.get("provider", "unknown"))
	var citations: Array = []
	var rejected: Array = []
	var cited: Array = response["citations"]
	for i: int in cited.size():
		var citation: Dictionary = AssistantDataIndex.citation(cited[i])
		if not index.is_known_doc(str(citation.get("doc_id", ""))):
			rejected.append({"kind": "citation", "index": i, "reason": "unknown document '%s'" % citation.get("doc_id", ""), "raw": cited[i]})
			continue
		if not index.is_valid_doc_page(str(citation["doc_id"]), str(citation["page"])):
			rejected.append({"kind": "citation", "index": i, "reason": "page '%s' is not a page of %s" % [citation["page"], citation["doc_id"]], "raw": cited[i]})
			continue
		if not citations.has(citation):
			citations.append(citation)
	result["citations"] = citations
	var checked: Dictionary = validate_commands(response["commands"], context, question)
	result["commands"] = checked["commands"]
	rejected.append_array(checked["rejected"])
	result["rejected"] = rejected
	result["ok"] = true
	return result


## Validates commands one by one. Returns {"commands": Array, "rejected": Array}.
func validate_commands(raw_commands: Variant, context: Dictionary, question: String = "") -> Dictionary:
	var valid: Array = []
	var rejected: Array = []
	if not (raw_commands is Array):
		rejected.append({"kind": "commands", "index": -1, "reason": "commands is not an array", "raw": raw_commands})
		return {"commands": valid, "rejected": rejected}
	var policy: AssistantPolicy = AssistantPolicy.build(context, index, question)
	var list: Array = raw_commands
	for i: int in list.size():
		var raw: Variant = list[i]
		var reason: String = ""
		var command: Dictionary = {}
		if not ok:
			reason = "validator not loaded: " + load_error
		elif not (raw is Dictionary):
			reason = "not an object"
		else:
			var kind: Variant = (raw as Dictionary).get("type")
			if not (kind is String) or not command_schemas.has(kind):
				reason = "unknown command type %s" % JSON.stringify(kind)
			elif kind == "highlight" and RESERVED_ROLES.has(str((raw as Dictionary).get("role", ""))):
				reason = "highlight role '%s' is reserved for the diagnostic engine" % (raw as Dictionary)["role"]
			else:
				var shape: String = schema_problem(raw, command_schemas[kind], RESPONSE_DOC, str(kind))
				if not shape.is_empty():
					reason = "malformed %s: %s" % [kind, shape]
				else:
					command = _normalised(raw)
					reason = _check(command, policy)
		if reason.is_empty() and valid.size() >= MAX_COMMANDS:
			reason = "more than %d commands" % MAX_COMMANDS
		if reason.is_empty():
			valid.append(command)
		else:
			push_warning("Assistant command %d rejected: %s" % [i, reason])
			rejected.append({"kind": "command", "index": i, "reason": reason, "raw": raw})
	return {"commands": valid, "rejected": rejected}


## The first problem of a value against a schema node ("" when it conforms).
func schema_problem(value: Variant, schema: Variant, doc: String, path: String) -> String:
	if not (schema is Dictionary):
		return "%s: schema node is not an object" % path
	var node: Dictionary = schema
	if node.has("$ref"):
		var target: Array = _resolve(str(node["$ref"]), doc)
		if target.is_empty():
			return "%s: unresolvable $ref %s" % [path, node["$ref"]]
		return schema_problem(value, target[0], str(target[1]), path)
	if node.has("oneOf"):
		var matches: int = 0
		for option: Variant in node["oneOf"]:
			if schema_problem(value, option, doc, path).is_empty():
				matches += 1
		if matches != 1:
			return "%s: matches %d of the allowed shapes (exactly one required)" % [path, matches]
	if node.has("const") and not _same(value, node["const"]):
		return "%s: must be %s" % [path, JSON.stringify(node["const"])]
	if node.has("enum"):
		var found: bool = false
		for allowed: Variant in node["enum"]:
			if _same(value, allowed):
				found = true
		if not found:
			return "%s: %s is not one of %s" % [path, JSON.stringify(value), JSON.stringify(node["enum"])]
	if node.has("type") and not _type_ok(value, node["type"]):
		return "%s: expected %s" % [path, JSON.stringify(node["type"])]
	if value is String or value is StringName:
		var text: String = str(value)
		if node.has("minLength") and text.length() < int(node["minLength"]):
			return "%s: shorter than %d" % [path, int(node["minLength"])]
		if node.has("pattern") and not _matches(text, str(node["pattern"])):
			return "%s: %s does not match %s" % [path, JSON.stringify(text), node["pattern"]]
	if value is int or value is float:
		if node.has("minimum") and float(value) < float(node["minimum"]):
			return "%s: below %s" % [path, node["minimum"]]
	if value is Array:
		var items: Array = value
		if node.has("minItems") and items.size() < int(node["minItems"]):
			return "%s: fewer than %d items" % [path, int(node["minItems"])]
		if node.has("items"):
			for i: int in items.size():
				var item_problem: String = schema_problem(items[i], node["items"], doc, "%s[%d]" % [path, i])
				if not item_problem.is_empty():
					return item_problem
	if value is Dictionary:
		var object: Dictionary = value
		var properties: Dictionary = node.get("properties", {})
		for key: Variant in node.get("required", []):
			if not object.has(str(key)):
				return "%s: missing key '%s'" % [path, key]
		for key: Variant in object:
			if not (key is String):
				return "%s: non-string key %s" % [path, str(key)]
			if properties.has(key):
				var property_problem: String = schema_problem(object[key], properties[key], doc, "%s.%s" % [path, key])
				if not property_problem.is_empty():
					return property_problem
			elif node.get("additionalProperties", true) is bool and not bool(node.get("additionalProperties", true)):
				return "%s: unexpected key '%s'" % [path, key]
	return ""


# --- Level gating (port of backend/assistant/validation.py _check) -----------------------------

func _check(command: Dictionary, policy: AssistantPolicy) -> String:
	var kind: String = command["type"]
	match kind:
		"focus_camera", "show_info", "demonstrate_normal_operation":
			var cid: String = command["component_id"]
			if not index.has_component(cid):
				return "unknown component id '%s'" % cid
			# Only Beginner has auto camera (SPEC section 19). Without it, the assistant may move
			# the scene's focus only to a component the player named, targeted or inspected, or to
			# the displayed code's own switch.
			if not policy.may_point_at(cid):
				return "auto_camera is not permitted at this level; %s only for a component the player named, targeted or inspected" % kind
			return ""
		"highlight":
			var ids: Array = command["component_ids"]
			var role: String = command["role"]
			if ids.size() > MAX_HIGHLIGHT_IDS:
				return "highlight of %d components exceeds %d" % [ids.size(), MAX_HIGHLIGHT_IDS]
			var unknown: PackedStringArray = PackedStringArray()
			for id: Variant in ids:
				if not index.has_component(str(id)):
					unknown.append(str(id))
			if not unknown.is_empty():
				return "unknown component id(s) %s" % ", ".join(unknown)
			if role == "suspected":
				if not policy.perm("highlight_suspects"):
					return "highlight_suspects is not permitted at this level"
				var outside: PackedStringArray = _outside(ids, policy.suspect_component_ids)
				if not outside.is_empty():
					return "component(s) %s are not part of a suspected or confirmed cause" % ", ".join(outside)
				return ""
			if role == "repair_step":
				if not policy.perm("step_guidance"):
					return "step_guidance is not permitted at this level"
				var off_target: PackedStringArray = _outside(ids, policy.repair_target_ids)
				if not off_target.is_empty():
					return "component(s) %s are not targets of an allowed repair step" % ", ".join(off_target)
				return ""
			if role == "selected":
				if not policy.any_selectable:
					var unselectable: PackedStringArray = _outside(ids, policy.selectable_component_ids)
					if not unselectable.is_empty():
						return "component(s) %s are not the camera target or inspected at this level" % ", ".join(unselectable)
				return ""
			return "highlight role '%s' is not allowed" % role
		"show_repair_step":
			var step_id: String = command["step_id"]
			if not policy.known_step_ids.has(step_id):
				return "unknown step id '%s' for the active code(s)" % step_id
			if not policy.perm("step_guidance"):
				return "step_guidance is not permitted at this level"
			if not policy.allowed_step_ids.has(step_id):
				return "step '%s' belongs to a cause this level does not allow" % step_id
			return ""
		"show_doc_reference":
			var doc_id: String = command["doc_id"]
			var page: String = command["page"]
			if not index.is_known_doc(doc_id):
				return "unknown document '%s'" % doc_id
			if not policy.list("available_docs").has(doc_id):
				return "document '%s' is not available in this scenario" % doc_id
			if not index.is_valid_doc_page(doc_id, page):
				return "page '%s' is not a page of %s" % [page, doc_id]
			return ""
		"clear_highlights":
			return ""
	return "unhandled command type '%s'" % kind


static func _outside(ids: Array, allowed: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for id: Variant in ids:
		if not allowed.has(str(id)):
			result.append(str(id))
	return result


## A clean copy with String values (StringName keys/values become String); highlight ids deduplicated.
static func _normalised(raw: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in raw:
		var value: Variant = raw[key]
		if value is StringName:
			value = String(value)
		if str(key) == "component_ids" and value is Array:
			var unique: Array = []
			for id: Variant in value:
				var text: String = str(id)
				if not unique.has(text):
					unique.append(text)
			value = unique
		result[str(key)] = value
	return result


# --- Schema helpers -----------------------------------------------------------------------------

## [schema node, doc name] for a $ref ("#/$defs/x" in the same file, "common.schema.json#/..."),
## [] when it cannot be resolved.
func _resolve(reference: String, doc: String) -> Array:
	var hash_at: int = reference.find("#")
	var file: String = reference.substr(0, hash_at) if hash_at >= 0 else reference
	var pointer: String = reference.substr(hash_at + 1) if hash_at >= 0 else ""
	var target_doc: String = doc if file.is_empty() else file
	if not _docs.has(target_doc):
		return []
	var node: Variant = _pointer(_docs[target_doc], pointer)
	if node == null:
		return []
	return [node, target_doc]


static func _pointer(root: Variant, pointer: String) -> Variant:
	var node: Variant = root
	for part: String in pointer.split("/", false):
		if not (node is Dictionary) or not (node as Dictionary).has(part):
			return null
		node = (node as Dictionary)[part]
	return node


func _matches(text: String, pattern: String) -> bool:
	if not _regex_cache.has(pattern):
		_regex_cache[pattern] = AssistantDataIndex._compile(pattern)
	var regex: RegEx = _regex_cache[pattern]
	return regex != null and regex.search(text) != null


static func _type_ok(value: Variant, expected: Variant) -> bool:
	if expected is Array:
		for one: Variant in expected:
			if _type_ok(value, one):
				return true
		return false
	match str(expected):
		"string":
			return value is String or value is StringName
		"integer":
			# Godot's JSON parser returns every number as a float: an integral float is an integer.
			return value is int or (value is float and is_finite(float(value)) and float(value) == floorf(float(value)))
		"number":
			return value is int or value is float
		"boolean":
			return value is bool
		"array":
			return value is Array
		"object":
			return value is Dictionary
		"null":
			return typeof(value) == TYPE_NIL
	return false


## JSON equality without mixing Variant types (String/StringName and int/float compare as JSON does).
static func _same(a: Variant, b: Variant) -> bool:
	if (a is String or a is StringName) and (b is String or b is StringName):
		return str(a) == str(b)
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		return false
	return a == b
