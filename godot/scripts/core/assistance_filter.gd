class_name AssistanceFilter
extends RefCounted
## Builds the assistant context snapshot (SPEC section 18: Godot removes hidden data before the
## request) by WHITELIST construction: every key is built explicitly from typed values; no
## dictionary is ever copied wholesale. The output is exactly the shared snapshot of the Track 1
## brief (the backend request body `context`, extra keys forbidden), JSON-serialisable only:
## String/bool/int/float/Array/Dictionary/null.
##
## Assistance levels change assistance only, never the simulation (SPEC section 19):
## - beginner: highlight_suspects, auto_camera, step_guidance; reveal_root_cause = reveal toggle.
## - intermediate: highlight_suspects; step_guidance only once a root cause is engine-confirmed.
## - expert: no assistance permissions; suspected_causes is [].
## revealed_fault (the actual fault) appears ONLY for beginner with the reveal toggle on.

const LEVEL_BEGINNER: StringName = &"beginner"
const LEVEL_INTERMEDIATE: StringName = &"intermediate"
const LEVEL_EXPERT: StringName = &"expert"
const LEVELS: Array[StringName] = [LEVEL_BEGINNER, LEVEL_INTERMEDIATE, LEVEL_EXPERT]
const DEFAULT_LANE_ID: String = "lane_01"
## The exact key set of the snapshot (tests compare against it).
const KEYS: PackedStringArray = [
	"lane_id", "assistance_level", "machine_state", "displayed_code", "trouble_light",
	"sensor_readings", "safety", "inspected_components", "suspected_causes",
	"confirmed_root_cause", "completed_steps", "repair_progress", "verification_status",
	"player_location", "camera_target", "selected_tool", "available_docs", "permissions",
	"revealed_fault",
]


## scene_info (all optional): lane_id: String, player_location: String,
## camera_target: String|null, selected_tool: String|null. Other keys are ignored. lane_id,
## player_location and selected_tool must be snake_ids and camera_target a registry component id;
## anything else falls back to the default / null (the backend forbids malformed values).
static func build(level: StringName, reveal_toggle: bool, machine_state: StringName, trouble_light: bool, store: ComponentStore, safety: SafetyState, diagnostics: DiagnosticEngine, validator: RepairValidator, available_docs: PackedStringArray, scene_info: Dictionary) -> Dictionary:
	var effective_level: StringName = level
	if not LEVELS.has(level):
		push_error("AssistanceFilter: unknown assistance level '%s'; using expert" % level)
		effective_level = LEVEL_EXPERT
	var confirmed: Variant = null
	if not diagnostics.confirmed_root_cause.is_empty():
		# Observations confirm a cause, not a variant: variant_id is null here (2026-12-11).
		confirmed = {
			"code": str(diagnostics.confirmed_root_cause["code"]),
			"cause_id": str(diagnostics.confirmed_root_cause["cause_id"]),
			"variant_id": null,
		}
	var beginner: bool = effective_level == LEVEL_BEGINNER
	var intermediate: bool = effective_level == LEVEL_INTERMEDIATE
	var reveal: bool = beginner and reveal_toggle
	var revealed: Variant = null
	if reveal and diagnostics.actual_fault != null:
		var fault: ActiveFault = diagnostics.actual_fault
		var ids: PackedStringArray = FaultEffects.variant_ids(fault.code, fault.cause_id)
		var variant_id: Variant = ids[fault.variant_index] if fault.variant_index >= 0 and fault.variant_index < ids.size() else null
		revealed = {"code": fault.code, "cause_id": fault.cause_id, "variant_id": variant_id}
	return {
		"lane_id": _snake(scene_info.get("lane_id"), DEFAULT_LANE_ID),
		"assistance_level": String(effective_level),
		"machine_state": String(machine_state),
		"displayed_code": diagnostics.displayed_code,
		"trouble_light": trouble_light,
		"sensor_readings": _sensor_readings(store),
		"safety": {
			"mechanic_stop_switch_off": safety.mechanic_stop_switch_off,
			"stop_run_at_stop": safety.stop_run_at_stop,
			# GS-X Safety Power Controller (2026-12-11): main power switch off, locked out, and the
			# Nexgen box without power (contactors off).
			"main_power_off": safety.main_power_off,
			"main_power_locked_out": safety.main_power_locked_out,
			"nexgen_power_off": safety.nexgen_power_off,
			# (Either stop flag set or the Nexgen without power) and not cycling in diagnostics
			# (SafetyState.is_isolated; the backend checks the same rule against machine_state).
			"isolated": safety.is_isolated(),
		},
		"inspected_components": _inspected(diagnostics),
		"suspected_causes": [] if effective_level == LEVEL_EXPERT else _suspects(diagnostics),
		"confirmed_root_cause": confirmed,
		"completed_steps": _steps(validator.completed_steps(diagnostics.case_code)),
		"repair_progress": _progress(validator.repair_progress(diagnostics.case_code)),
		"verification_status": String(diagnostics.verification_status),
		"player_location": _snake(scene_info.get("player_location"), ""),
		"camera_target": _component_or_null(scene_info.get("camera_target"), store),
		"selected_tool": _snake_or_null(scene_info.get("selected_tool")),
		"available_docs": Array(available_docs),
		"permissions": {
			"highlight_suspects": beginner or intermediate,
			"auto_camera": beginner,
			"step_guidance": beginner or (intermediate and confirmed != null),
			"reveal_root_cause": reveal,
		},
		"revealed_fault": revealed,
	}


static func _sensor_readings(store: ComponentStore) -> Dictionary:
	var result: Dictionary = {}
	for id: String in store.switch_ids():
		result[id] = str(store.get_field(id, ComponentStore.FIELD_SENSOR_STATE))
	return result


## One entry per inspected component (first-inspection order); later observations of a field win.
static func _inspected(diagnostics: DiagnosticEngine) -> Array:
	var order: PackedStringArray = PackedStringArray()
	var merged: Dictionary = {}
	for inspection: Dictionary in diagnostics.completed_inspections:
		var id: String = str(inspection["component_id"])
		if not merged.has(id):
			order.append(id)
			merged[id] = {}
		var fields: Dictionary = merged[id]
		var observed: Dictionary = inspection["observed"]
		for field: Variant in observed:
			fields[str(field)] = _json_value(observed[field])
	var result: Array = []
	for id: String in order:
		result.append({"component_id": id, "observed": merged[id]})
	return result


static func _suspects(diagnostics: DiagnosticEngine) -> Array:
	var result: Array = []
	for suspect: Dictionary in diagnostics.suspected_causes:
		var ids: Array = []
		for id: Variant in suspect.get("component_ids", []):
			ids.append(str(id))
		result.append({"code": str(suspect["code"]), "cause_id": str(suspect["cause_id"]), "component_ids": ids})
	return result


static func _steps(steps: Array) -> Array:
	var result: Array = []
	for step: Dictionary in steps:
		result.append({"procedure_id": str(step["procedure_id"]), "step_id": str(step["step_id"])})
	return result


static func _progress(progress: Array) -> Array:
	var result: Array = []
	for entry: Dictionary in progress:
		result.append({
			"procedure_id": str(entry["procedure_id"]),
			"completed": int(entry["completed"]),
			"total": int(entry["total"]),
		})
	return result


## A snake_id (common.schema.json) or the fallback.
static func _snake(value: Variant, fallback: String) -> String:
	if value is String or value is StringName:
		var text: String = str(value)
		if _is_snake_id(text):
			return text
	return fallback


static func _snake_or_null(value: Variant) -> Variant:
	var text: String = _snake(value, "")
	return null if text.is_empty() else text


static func _component_or_null(value: Variant, store: ComponentStore) -> Variant:
	if value is String or value is StringName:
		var text: String = str(value)
		if not text.is_empty() and store.has_component(text):
			return text
	return null


static func _is_snake_id(text: String) -> bool:
	if text.is_empty() or not (text[0] >= "a" and text[0] <= "z"):
		return false
	for character: String in text:
		var ok: bool = (character >= "a" and character <= "z") or (character >= "0" and character <= "9") or character == "_"
		if not ok:
			return false
	return true


static func _json_value(value: Variant) -> Variant:
	if value is StringName:
		return String(value)
	if value is String or value is bool or value is int or value is float:
		return value
	return str(value)
