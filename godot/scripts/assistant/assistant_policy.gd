class_name AssistantPolicy
extends RefCounted
## What the assistant may talk about and request, derived ONLY from the AssistanceFilter context
## snapshot (a port of backend/assistant/policy.py, so Godot's second validation and Godot's
## offline assistant apply the same rules as the backend; docs/adr/0002 point 6).
##
## The snapshot is already filtered by the core's AssistanceFilter; this narrows commands
## further. It never decides machine state and never validates repairs.
##
## gameplay_assumption: the scoping rules (which causes and steps count as allowed for each
## level) are game design choices of the backend's policy, not Brunswick facts.

var context: Dictionary = {}
var index: AssistantDataIndex = null
var permissions: Dictionary = {}
## {code: true}: the displayed code, the codes of the repair in progress, suspected, confirmed
## and revealed causes.
var active_codes: Dictionary = {}
## {"code|cause_id": true} for the causes in play.
var allowed_causes: Dictionary = {}
## {component id: true} of suspected / confirmed / revealed causes; empty without
## highlight_suspects.
var suspect_component_ids: Dictionary = {}
## Procedures the level lets the assistant guide through, sorted by procedure_id.
var allowed_procedures: Array[Dictionary] = []
var allowed_step_ids: Dictionary = {}
## Every step of the active codes' procedures (not a permission: tells unknown steps apart).
var known_step_ids: Dictionary = {}
var repair_target_ids: Dictionary = {}
## True when any registry component may get the neutral "selected" outline (highlight_suspects).
var any_selectable: bool = false
## Otherwise only these (the camera target and inspected components).
var selectable_component_ids: Dictionary = {}
## Components the player pointed at: named in the question, the camera target, inspected ones and
## the sensor components of the active codes. Without auto_camera the assistant may move the
## camera, show info or demonstrate only for these.
var player_focus_ids: Dictionary = {}
## No fault is active: an operating machine state and a blank display (no open case).
var case_closed: bool = false


static func build(ctx: Dictionary, data_index: AssistantDataIndex, question: String = "") -> AssistantPolicy:
	var policy: AssistantPolicy = AssistantPolicy.new()
	policy._build(ctx, data_index, question)
	return policy


func perm(name: String) -> bool:
	return bool(permissions.get(name, false))


func may_point_at(component_id: String) -> bool:
	return perm("auto_camera") or player_focus_ids.has(component_id)


func displayed_code() -> String:
	return str(context.get("displayed_code", ""))


## {"code", "cause_id"} or {} for a nullable context reference (confirmed_root_cause, revealed_fault).
func ref(key: String) -> Dictionary:
	var value: Variant = context.get(key)
	if value is Dictionary and (value as Dictionary).has("code") and (value as Dictionary).has("cause_id"):
		return value
	return {}


func list(key: String) -> Array:
	var value: Variant = context.get(key)
	return value if value is Array else []


func inspected_ids() -> Dictionary:
	var result: Dictionary = {}
	for entry: Variant in list("inspected_components"):
		if entry is Dictionary:
			result[str((entry as Dictionary).get("component_id", ""))] = true
	return result


func camera_target() -> String:
	var value: Variant = context.get("camera_target")
	return str(value) if value is String and not str(value).is_empty() else ""


func _build(ctx: Dictionary, data_index: AssistantDataIndex, question: String) -> void:
	context = ctx
	index = data_index
	var perms: Variant = ctx.get("permissions")
	permissions = perms if perms is Dictionary else {}
	var shown: String = displayed_code()
	if not shown.is_empty():
		active_codes[shown] = true
	# After a controller reset the display can be blank while a repair is in progress; the
	# repair's procedures still identify the case's code.
	for key: String in ["completed_steps", "repair_progress"]:
		for entry: Variant in list(key):
			if entry is Dictionary:
				var proc: Dictionary = index.procedure_by_id.get(str((entry as Dictionary).get("procedure_id", "")), {})
				if not proc.is_empty():
					active_codes[str(proc["code"])] = true
	var suspects: Dictionary = {}
	for suspect: Variant in list("suspected_causes"):
		if not (suspect is Dictionary):
			continue
		var s: Dictionary = suspect
		active_codes[str(s.get("code", ""))] = true
		allowed_causes["%s|%s" % [s.get("code", ""), s.get("cause_id", "")]] = true
		for id: Variant in s.get("component_ids", []):
			suspects[str(id)] = true
	for key: String in ["confirmed_root_cause", "revealed_fault"]:
		var r: Dictionary = ref(key)
		if r.is_empty():
			continue
		active_codes[str(r["code"])] = true
		allowed_causes["%s|%s" % [r["code"], r["cause_id"]]] = true
		for id: Variant in index.cause(str(r["code"]), str(r["cause_id"])).get("component_ids", []):
			suspects[str(id)] = true

	case_closed = index.state_kind(str(ctx.get("machine_state", ""))) == "operating" and shown.is_empty()

	if perm("step_guidance") and not case_closed:
		var guided: PackedStringArray = PackedStringArray()
		var confirmed: Dictionary = ref("confirmed_root_cause")
		if not confirmed.is_empty():
			guided.append("%s|%s" % [confirmed["code"], confirmed["cause_id"]])
		else:
			for key: Variant in allowed_causes:
				guided.append(str(key))
			guided.sort()
		for pair: String in guided:
			var parts: PackedStringArray = pair.split("|")
			allowed_procedures.append_array(index.procedures_for_cause(parts[0], parts[1]))
	for proc: Dictionary in allowed_procedures:
		for step: Variant in proc.get("steps", []):
			if step is Dictionary:
				allowed_step_ids[str((step as Dictionary).get("step_id", ""))] = true
				repair_target_ids[str((step as Dictionary).get("target_component_id", ""))] = true
	for code: Variant in active_codes:
		known_step_ids.merge(index.step_ids_for_code(str(code)))

	if perm("highlight_suspects"):
		suspect_component_ids = suspects
		any_selectable = true
	else:
		selectable_component_ids = inspected_ids()
		if not camera_target().is_empty():
			selectable_component_ids[camera_target()] = true

	if not question.is_empty():
		for id: String in index.components_in_text(question):
			player_focus_ids[id] = true
	if not camera_target().is_empty():
		player_focus_ids[camera_target()] = true
	player_focus_ids.merge(inspected_ids())
	for code: Variant in active_codes:
		for pred: Variant in index.error_code(str(code)).get("sensor_conditions", []):
			if pred is Dictionary and (pred as Dictionary).has("component_id"):
				player_focus_ids[str((pred as Dictionary)["component_id"])] = true
