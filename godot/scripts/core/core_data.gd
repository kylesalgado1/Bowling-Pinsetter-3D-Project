class_name CoreData
extends RefCounted
## Loads every JSON file the logic core needs from one data root.
##
## This is the ONLY place that knows the data/ layout. Every other core class receives a
## CoreData instance. Nothing in here interprets the data beyond indexing it.
##
## Layout (owned by Track 0 / Track 1, see CLAUDE.md):
##   components/components.json, error_codes/error_codes.json, machine_states.json,
##   probabilities/default.json, repair_procedures/*.json

## True when every file loaded and indexed without errors.
var ok: bool = false
## Human-readable load errors (empty when ok).
var errors: PackedStringArray = PackedStringArray()
## The data root this instance was loaded from.
var root: String = ""
## component id (String) -> registry entry (Dictionary).
var components: Dictionary = {}
## error code (String, e.g. "01", "J1") -> registry entry (Dictionary).
var error_codes: Dictionary = {}
## Error codes in the order data/error_codes/error_codes.json lists them.
var code_order: PackedStringArray = PackedStringArray()
## The parsed data/machine_states.json.
var machine: Dictionary = {}
## The parsed data/probabilities/default.json.
var probabilities: Dictionary = {}
## error code (String) -> Array of procedure Dictionaries from data/repair_procedures/*.json.
var procedures: Dictionary = {}
## The repair interaction types: data/schemas/repair_procedure.schema.json $defs.interaction_type.
var interaction_types: PackedStringArray = PackedStringArray()
## Document ids the data cites as available sources (error_codes.json "document" block and
## machine_states.json "source_documents").
var doc_ids: PackedStringArray = PackedStringArray()


## res://data when the project mirrors data/ inside res:// (the headless test project),
## otherwise the repository's data/ folder next to the Godot project (godot/../data).
static func default_root() -> String:
	if DirAccess.dir_exists_absolute("res://data"):
		return "res://data"
	return ProjectSettings.globalize_path("res://").path_join("../data").simplify_path()


static func load_from(data_root: String) -> CoreData:
	var data: CoreData = CoreData.new()
	data.root = data_root
	data._load_all()
	return data


func _load_all() -> void:
	var registry: Dictionary = _read_json_object("components/components.json")
	for entry_variant: Variant in _array_of(registry, "components", "components.json"):
		if entry_variant is Dictionary:
			var entry: Dictionary = entry_variant
			components[str(entry.get("id", ""))] = entry
		else:
			errors.append("components.json: a component entry is not an object")

	var codes_file: Dictionary = _read_json_object("error_codes/error_codes.json")
	for entry_variant: Variant in _array_of(codes_file, "codes", "error_codes.json"):
		if not (entry_variant is Dictionary):
			errors.append("error_codes.json: a code entry is not an object")
			continue
		var entry: Dictionary = entry_variant
		var code_value: Variant = entry.get("code")
		if not (code_value is String):
			errors.append("error_codes.json: code %s is not a String" % str(code_value))
			continue
		var code: String = code_value
		if error_codes.has(code):
			errors.append("error_codes.json: duplicate code %s" % code)
			continue
		error_codes[code] = entry
		code_order.append(code)
	var document: Variant = codes_file.get("document")
	if document is Dictionary:
		_add_doc_id(str((document as Dictionary).get("doc_id", "")))
	var other_documents: Variant = codes_file.get("other_documents")
	if other_documents is Array:
		for other: Variant in other_documents:
			if other is Dictionary:
				_add_doc_id(str((other as Dictionary).get("doc_id", "")))

	machine = _read_json_object("machine_states.json")
	var machine_docs: Variant = machine.get("source_documents")
	if machine_docs is Array:
		for doc: Variant in machine_docs:
			_add_doc_id(str(doc))

	probabilities = _read_json_object("probabilities/default.json")
	_load_procedures()
	_load_interaction_types()
	ok = errors.is_empty()


func _load_procedures() -> void:
	var dir_path: String = root.path_join("repair_procedures")
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		errors.append("cannot open %s" % dir_path)
		return
	var names: PackedStringArray = PackedStringArray()
	for file_name: String in dir.get_files():
		if file_name.ends_with(".json"):
			names.append(file_name)
	names.sort()
	for file_name: String in names:
		var file_data: Dictionary = _read_json_object("repair_procedures".path_join(file_name))
		var code_value: Variant = file_data.get("code")
		if not (code_value is String):
			errors.append("%s: code is not a String" % file_name)
			continue
		var code: String = code_value
		var list: Array = procedures.get(code, [])
		for procedure: Variant in _array_of(file_data, "procedures", file_name):
			if procedure is Dictionary:
				list.append(procedure)
			else:
				errors.append("%s: a procedure is not an object" % file_name)
		procedures[code] = list


func _load_interaction_types() -> void:
	var schema: Dictionary = _read_json_object("schemas/repair_procedure.schema.json")
	var defs: Dictionary = schema.get("$defs", {})
	var interaction: Dictionary = defs.get("interaction_type", {})
	var values: Variant = interaction.get("enum")
	if not (values is Array):
		errors.append("repair_procedure.schema.json: $defs.interaction_type.enum is missing")
		return
	for value: Variant in values:
		interaction_types.append(str(value))


func _add_doc_id(doc_id: String) -> void:
	if not doc_id.is_empty() and not doc_ids.has(doc_id):
		doc_ids.append(doc_id)


func _read_json_object(relative_path: String) -> Dictionary:
	var path: String = root.path_join(relative_path)
	if not FileAccess.file_exists(path):
		errors.append("missing data file %s" % path)
		return {}
	var text: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		errors.append("%s is not a JSON object" % path)
		return {}
	return parsed


func _array_of(source: Dictionary, key: String, label: String) -> Array:
	var value: Variant = source.get(key)
	if value is Array:
		return value
	if not source.is_empty():
		errors.append("%s: '%s' is not an array" % [label, key])
	return []
