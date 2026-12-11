class_name MechanicUiText
extends RefCounted
## Text the mechanic HUD and the Nexgen panel read from the repository data (never typed here):
## machine state names (data/machine_states.json), error code titles and cause descriptions
## (data/error_codes/error_codes.json through Config.core_data()), component names
## (ComponentRegistry.display_name) and citations as stored ({doc_id, page, section} or the
## provenance string a data file holds instead).


## The display name of a machine state (machine_states.json), else its id.
static func state_name(state: StringName) -> String:
	var states: Variant = Config.core_data().machine.get("states", [])
	if states is Array:
		for value: Variant in states:
			if value is Dictionary:
				var entry: Dictionary = value
				if str(entry.get("state_id", "")) == String(state):
					return str(entry.get("display_name", String(state)))
	return String(state)


## The title of an error code as error_codes.json states it ("" for an unknown or blank code).
static func code_title(code: String) -> String:
	if code.is_empty():
		return ""
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	return str((entry as Dictionary).get("title", "")) if entry is Dictionary else ""


## The description of a documented cause of a code ("" when the data has none).
static func cause_description(code: String, cause_id: String) -> String:
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if not entry is Dictionary:
		return ""
	var causes: Variant = (entry as Dictionary).get("causes", [])
	if causes is Array:
		for value: Variant in causes:
			if value is Dictionary and str((value as Dictionary).get("cause_id", "")) == cause_id:
				return str((value as Dictionary).get("description", ""))
	return ""


## Display names of component ids, joined.
static func component_names(ids: Variant) -> String:
	var names: PackedStringArray = PackedStringArray()
	if ids is Array or ids is PackedStringArray:
		for id: Variant in ids:
			names.append(ComponentRegistry.display_name(StringName(str(id))))
	return ", ".join(names)


## A citation as stored: "doc_id p.page, section"; a provenance string is shown as it is.
static func citation(source: Variant) -> String:
	if source is Dictionary:
		var cite: Dictionary = source
		var text: String = "%s p.%s" % [str(cite.get("doc_id", "")), str(cite.get("page", ""))]
		var section: String = str(cite.get("section", ""))
		if not section.is_empty():
			text += ", " + section
		return text
	return str(source)


## The first doc_ref of a registry component whose section names a figure ({} when none).
static func figure_reference(component_id: StringName) -> Dictionary:
	var refs: Variant = ComponentRegistry.entry(component_id).get("doc_refs", [])
	if refs is Array:
		for value: Variant in refs:
			if value is Dictionary and str((value as Dictionary).get("section", "")).contains("Figure"):
				return value
	return {}


## A value the core observed, as text.
static func value_text(value: Variant) -> String:
	if value is bool:
		return "yes" if value else "no"
	if value == null or (value is String and (value as String).is_empty()):
		return "-"
	return str(value)
