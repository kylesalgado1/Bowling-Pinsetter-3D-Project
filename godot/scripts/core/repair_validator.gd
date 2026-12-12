class_name RepairValidator
extends RefCounted
## Validates every physical interaction against safety and the data-driven repair procedures
## (data/repair_procedures/*.json, SPEC section 12) and applies the interaction's physical effect.
##
## Checks, in order (each refusal carries a reason, cited where the rule is documented):
##   1. unknown component; 2. interaction not in the repair_procedure schema enum;
##   inspect/measure: 3. isolation for pinsetter components (p.6-3 step 1); 4. measure needs the
##   ohmmeter (p.6-7, continuity check). Then the observation goes to DiagnosticEngine.
##   Repairs: 3. isolation (p.6-3 step 1); 4. a derived code with procedures; 5. the target and
##   interaction match a documented step; 6. the procedure's safety prerequisites; 7. the step's
##   tool; 8. lower-order steps of the same procedure validated first; 9. the step precondition.
## Isolation is SafetyState.is_isolated(): a stop flag set and the pinsetter not cycling in
## Machine Cycling diagnostics.
## Steps of one procedure that share an "order" are alternatives (gameplay_assumption, e.g.
## j1_ts1_short: replace the switch OR repair its wiring, p.6-12 J1 item 3): one validated step
## completes that order level, for step order and for repair_progress.
## Then the generic physical effect is applied (root conditions only), sensors are recomputed and
## the step's validation predicate decides whether the step is validated.
## A controller reset never changes anything here.

signal repair_step_validated(procedure_id: StringName, step_id: StringName)
signal verification_changed(code: String, status: StringName)

const DOC_ID: String = "GS-TS-47-902739-000"
const TOOL_OHMMETER: StringName = &"ohmmeter"
const OBSERVE_INTERACTIONS: PackedStringArray = ["inspect", "measure"]
## gameplay_assumption: the Nexgen Controller panel, the rear controls, the power supply and the
## lane are reachable without stopping the pinsetter; everything else is inside the machine and
## needs it stopped first (p.6-3 step 1).
## The GS-X Safety Power Controller box (safety_controller) is outside the machine too.
const UNISOLATED_SUBSYSTEMS: PackedStringArray = ["nexgen", "controls", "power", "lane", "safety_controller"]
## Generic physical effects of an interaction (gameplay_assumption): field -> value.
const EFFECTS: Dictionary = {
	"clear_obstruction": {"obstruction": "none"},
	"adjust": {"mechanical_condition": "ok"},
	"replace": {"obstruction": "none", "mechanical_condition": "ok", "electrical_condition": "ok", "connection_status": "connected"},
	"connect": {"connection_status": "connected"},
	"attach": {"connection_status": "connected"},
	"reinstall": {"connection_status": "connected"},
	"disconnect": {"connection_status": "disconnected"},
	"detach": {"connection_status": "disconnected"},
	"remove": {"connection_status": "disconnected"},
}

var _data: CoreData
## procedure_id -> PackedStringArray of validated step ids.
var _validated: Dictionary = {}
## [{"procedure_id", "step_id"}] in validation order.
var _completed: Array = []
## code -> last verification status.
var _verification: Dictionary = {}


func _init(data: CoreData) -> void:
	_data = data


## One interaction attempt. `code` is the derived code under diagnosis (never the display, which a
## reset may blank). `sensors`, when given, is recomputed after the physical effect so validation
## sees the new readings.
func attempt(component_id: StringName, interaction: StringName, tool: StringName, code: String, store: ComponentStore, safety: SafetyState, diagnostics: DiagnosticEngine, sensors: SensorModel = null) -> InteractionResult:
	var result: InteractionResult = InteractionResult.new()
	result.component_id = component_id
	result.interaction = interaction
	if not store.has_component(component_id):
		return _block(result, &"unknown_component", "unknown component '%s'" % component_id)
	if not _data.interaction_types.has(String(interaction)):
		return _block(result, &"unknown_interaction", "'%s' is not a repair interaction (data/schemas/repair_procedure.schema.json)" % interaction)
	if OBSERVE_INTERACTIONS.has(String(interaction)):
		return _observe(result, tool, store, safety, diagnostics)
	return _repair(result, tool, code, store, safety, sensors)


## SPEC section 12 verification after a test cycle: the code's verification_conditions AND every
## verification predicate of that code's procedures. Emits verification_changed.
func verify(code: String, store: ComponentStore, safety: SafetyState) -> StringName:
	var status: StringName = DiagnosticEngine.STATUS_FAILED
	var entry: Dictionary = _data.error_codes.get(code, {})
	var conditions: Variant = entry.get("verification_conditions", [])
	var procedures: Array = _data.procedures.get(code, [])
	var has_checks: bool = (conditions is Array and not (conditions as Array).is_empty()) or not procedures.is_empty()
	if has_checks and Predicate.evaluate_all(conditions if conditions is Array else [], store, safety):
		status = DiagnosticEngine.STATUS_PASSED
		for procedure: Dictionary in procedures:
			if not Predicate.evaluate_all(procedure.get("verification", []), store, safety):
				status = DiagnosticEngine.STATUS_FAILED
	_verification[code] = status
	verification_changed.emit(code, status)
	return status


## [{"procedure_id", "completed", "total"}] for `code`'s procedures, in data order. Counted in
## order levels: total = distinct step orders, completed = levels with a validated step.
func repair_progress(code: String) -> Array:
	var result: Array = []
	for procedure: Dictionary in _data.procedures.get(code, []):
		var procedure_id: String = str(procedure["procedure_id"])
		var levels: Array[int] = []
		var done_levels: Array[int] = []
		for step: Dictionary in procedure.get("steps", []):
			var order: int = int(step["order"])
			if not levels.has(order):
				levels.append(order)
			if is_step_validated(procedure_id, str(step["step_id"])) and not done_levels.has(order):
				done_levels.append(order)
		result.append({"procedure_id": procedure_id, "completed": done_levels.size(), "total": levels.size()})
	return result


## The root-condition fields an interaction's generic physical effect writes.
static func effect_fields(interaction: StringName) -> PackedStringArray:
	var effect: Dictionary = EFFECTS.get(String(interaction), {})
	var result: PackedStringArray = PackedStringArray()
	for field: Variant in effect:
		result.append(str(field))
	return result


## [{"procedure_id", "step_id"}] validated for `code`, in validation order.
func completed_steps(code: String) -> Array:
	var ids: PackedStringArray = PackedStringArray()
	for procedure: Dictionary in _data.procedures.get(code, []):
		ids.append(str(procedure["procedure_id"]))
	var result: Array = []
	for step: Dictionary in _completed:
		if ids.has(str(step["procedure_id"])):
			result.append(step.duplicate())
	return result


func is_step_validated(procedure_id: StringName, step_id: StringName) -> bool:
	var done: PackedStringArray = _validated.get(String(procedure_id), PackedStringArray())
	return done.has(String(step_id))


## A new diagnosis case starts: forget the previous case's progress.
func reset_progress() -> void:
	_validated = {}
	_completed = []
	_verification = {}


func snapshot() -> Dictionary:
	var validated: Dictionary = {}
	var keys: Array = _validated.keys()
	keys.sort()
	for key: Variant in keys:
		validated[str(key)] = Array(_validated[key] as PackedStringArray)
	var verification: Dictionary = {}
	var codes: Array = _verification.keys()
	codes.sort()
	for code: Variant in codes:
		verification[str(code)] = String(_verification[code] as StringName)
	return {"completed": _completed.duplicate(true), "validated": validated, "verification": verification}


func _observe(result: InteractionResult, tool: StringName, store: ComponentStore, safety: SafetyState, diagnostics: DiagnosticEngine) -> InteractionResult:
	if not UNISOLATED_SUBSYSTEMS.has(store.subsystem_of(result.component_id)) and not safety.is_isolated():
		return _block(result, &"not_isolated", _isolation_reason(safety))
	var fields: PackedStringArray = DiagnosticEngine.INSPECT_FIELDS
	if result.interaction == &"measure":
		if tool != TOOL_OHMMETER:
			return _block(result, &"tool_required", "measuring needs the ohmmeter: check continuity with an ohmmeter (%s p.6-7, Cable Repair)" % DOC_ID)
		fields = DiagnosticEngine.MEASURE_FIELDS
	for field: String in fields:
		result.observed[field] = store.get_field(result.component_id, StringName(field))
	diagnostics.record_inspection(result.component_id, result.interaction, result.observed)
	result.allowed = true
	result.reason_id = &"ok"
	result.reason = "inspected" if result.interaction == &"inspect" else "measured"
	return result


func _repair(result: InteractionResult, tool: StringName, code: String, store: ComponentStore, safety: SafetyState, sensors: SensorModel) -> InteractionResult:
	if not safety.is_isolated():
		return _block(result, &"not_isolated", _isolation_reason(safety))
	var procedures: Array = _data.procedures.get(code, []) if not code.is_empty() else []
	if procedures.is_empty():
		return _block(result, &"no_procedure", "no documented repair procedure for the current code '%s'" % code)
	var candidates: Array = []
	for procedure: Dictionary in procedures:
		for step: Dictionary in procedure.get("steps", []):
			if str(step["target_component_id"]) == String(result.component_id) and str(step["interaction_type"]) == String(result.interaction):
				candidates.append({"procedure": procedure, "step": step})
	if candidates.is_empty():
		return _block(result, &"not_documented_step", "'%s' on %s is not a documented step for code %s" % [result.interaction, result.component_id, code])
	var first_refusal: Dictionary = {}
	for candidate: Dictionary in candidates:
		var refusal: Dictionary = _check_step(candidate["procedure"], candidate["step"], tool, store, safety)
		if refusal.is_empty():
			_perform(result, candidate["procedure"], candidate["step"], store, safety, sensors)
			_mark_shared_steps(candidates, candidate, tool, store, safety)
			return result
		if first_refusal.is_empty():
			first_refusal = refusal
	return _block(result, StringName(str(first_refusal["id"])), str(first_refusal["reason"]))


## {} when the step may run, else {"id", "reason"}.
func _check_step(procedure: Dictionary, step: Dictionary, tool: StringName, store: ComponentStore, safety: SafetyState) -> Dictionary:
	var procedure_id: String = str(procedure["procedure_id"])
	if not Predicate.evaluate_all(procedure.get("safety_prerequisites", []), store, safety):
		if JSON.stringify(procedure.get("safety_prerequisites", [])).contains(String(SafetyState.FLAG_MAIN_POWER_LOCKED_OUT)):
			return {"id": "safety_prerequisite", "reason": "the safety prerequisites of %s do not hold: turn STOP/RUN to STOP, turn off the main power switch on the Power Safety Controller and lock it off (bb_om_47_902005_gbr p.38, step 1)" % procedure_id}
		return {"id": "safety_prerequisite", "reason": "the safety prerequisites of %s do not hold (%s p.6-3, step 1)" % [procedure_id, DOC_ID]}
	var step_tool: Variant = step.get("tool")
	if step_tool is String and StringName(step_tool) != tool:
		return {"id": "wrong_tool", "reason": "step %s needs the tool '%s'" % [step["step_id"], step_tool]}
	var order: int = int(step["order"])
	var lower_levels: Array[int] = []
	var done_levels: Array[int] = []
	var first_open: Dictionary = {}
	for other: Dictionary in procedure.get("steps", []):
		var other_order: int = int(other["order"])
		if other_order >= order:
			continue
		if not lower_levels.has(other_order):
			lower_levels.append(other_order)
		if is_step_validated(procedure_id, str(other["step_id"])):
			done_levels.append(other_order)
	for other: Dictionary in procedure.get("steps", []):
		var other_order: int = int(other["order"])
		if lower_levels.has(other_order) and not done_levels.has(other_order):
			first_open = other
			break
	if not first_open.is_empty():
		return {"id": "step_order", "reason": "step %s must be done first" % first_open["step_id"]}
	if not Predicate.evaluate(step.get("precondition", {}), store, safety):
		return {"id": "precondition", "reason": "the precondition of step %s does not hold" % step["step_id"]}
	return {}


func _perform(result: InteractionResult, procedure: Dictionary, step: Dictionary, store: ComponentStore, safety: SafetyState, sensors: SensorModel) -> InteractionResult:
	var effect: Dictionary = EFFECTS.get(String(result.interaction), {})
	for field: String in effect:
		store.set_field(result.component_id, StringName(field), effect[field])
	if sensors != null:
		sensors.recompute()
	result.allowed = true
	result.procedure_id = StringName(str(procedure["procedure_id"]))
	result.step_id = StringName(str(step["step_id"]))
	result.validated = Predicate.evaluate(step.get("validation", {}), store, safety)
	if result.validated:
		result.reason_id = &"ok"
		result.reason = "step %s validated" % result.step_id
		_mark_validated(result.procedure_id, result.step_id)
	else:
		result.reason_id = &"not_validated"
		result.reason = "step %s performed, but its validation did not pass" % result.step_id
	return result


## One physical action can be a step of several procedures of the code (e.g. removing the rear
## elevator guard, GS-X OM p.38 step 2, in ej_shovel_wedged and ej_pin_caught): after the action,
## every other candidate step whose checks pass and whose validation holds is validated too
## (gameplay_assumption: the guard is off for every procedure, not only the first listed).
func _mark_shared_steps(candidates: Array, performed: Dictionary, tool: StringName, store: ComponentStore, safety: SafetyState) -> void:
	for candidate: Dictionary in candidates:
		if is_same(candidate, performed):
			continue
		var procedure: Dictionary = candidate["procedure"]
		var step: Dictionary = candidate["step"]
		if not _check_step(procedure, step, tool, store, safety).is_empty():
			continue
		if Predicate.evaluate(step.get("validation", {}), store, safety):
			_mark_validated(StringName(str(procedure["procedure_id"])), StringName(str(step["step_id"])))


func _mark_validated(procedure_id: StringName, step_id: StringName) -> void:
	if is_step_validated(procedure_id, step_id):
		return
	var done: PackedStringArray = _validated.get(String(procedure_id), PackedStringArray())
	done.append(String(step_id))
	_validated[String(procedure_id)] = done
	_completed.append({"procedure_id": String(procedure_id), "step_id": String(step_id)})
	repair_step_validated.emit(procedure_id, step_id)


func _isolation_reason(safety: SafetyState) -> String:
	if safety.diagnostic_mode:
		return "the pinsetter is cycling in Machine Cycling diagnostics: leave diagnostics and stop the pinsetter first (%s p.6-3, step 1)" % DOC_ID
	return "stop the pinsetter first: turn off the rear mechanic's stop switch or set STOP/RUN to STOP (%s p.6-3, step 1), or cut the Nexgen power (bb_om_47_902005_gbr p.36, step 1)" % DOC_ID


func _block(result: InteractionResult, reason_id: StringName, reason: String) -> InteractionResult:
	result.allowed = false
	result.reason_id = reason_id
	result.reason = reason
	return result
