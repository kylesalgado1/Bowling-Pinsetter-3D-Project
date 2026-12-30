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
## Gameplay exception only. Either lane stop satisfies positive STOP/RUN,
## main power off and lockout predicates in service prerequisites and step
## preconditions. The original procedures, readings and verification stay intact.
## Steps of one procedure that share an "order" are alternatives (gameplay_assumption, e.g.
## j1_ts1_short: replace the switch OR repair its wiring, p.6-12 J1 item 3): one validated step
## completes that order level, for step order and for repair_progress.
## Then the generic physical effect is applied (root conditions only), sensors are recomputed and
## the step's validation predicate decides whether the step is validated.
## A controller reset never changes anything here.
## In assisted play the controller may test elevator motion with the cover
## set aside. A pulse confirms motion without recording a guard reinstall.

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
	# The spare replaces the part's internals. A separate plug or physical
	# obstruction stays where the player left it.
	"replace": {"mechanical_condition": "ok", "electrical_condition": "ok"},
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
func attempt(component_id: StringName, interaction: StringName, tool: StringName, code: String, store: ComponentStore, safety: SafetyState, diagnostics: DiagnosticEngine, sensors: SensorModel = null, partial_shark_clear: bool = false, practice_safety: bool = false, elevator_grip: bool = false) -> InteractionResult:
	var result: InteractionResult = InteractionResult.new()
	result.component_id = component_id
	result.interaction = interaction
	if not store.has_component(component_id):
		return _block(result, &"unknown_component", "unknown component '%s'" % component_id)
	if not _data.interaction_types.has(String(interaction)):
		return _block(result, &"unknown_interaction", "'%s' is not a repair interaction (data/schemas/repair_procedure.schema.json)" % interaction)
	var observing := OBSERVE_INTERACTIONS.has(String(interaction))
	var external := observing and UNISOLATED_SUBSYSTEMS.has(store.subsystem_of(component_id))
	if not external and not safety.is_isolated():
		if not practice_safety:
			return _block(result, &"not_isolated", _isolation_reason(safety))
		result.safety_note = "Skipped STOP before service."
	if observing:
		return _observe(result, tool, store, diagnostics)
	return _repair(result, tool, code, store, safety, sensors, partial_shark_clear, practice_safety, elevator_grip)


## SPEC section 12 verification after a test cycle: the code's verification_conditions AND every
## verification predicate of that code's procedures. Emits verification_changed.
func verify(code: String, store: ComponentStore, safety: SafetyState, sample_ok: bool = true, ec_pulsed: bool = false) -> StringName:
	var status := DiagnosticEngine.STATUS_PASSED if sample_ok and checks_pass(code, store, safety, ec_pulsed) else DiagnosticEngine.STATUS_FAILED
	_verification[code] = status
	verification_changed.emit(code, status)
	return status


## A running watchdog needs a live reading without publishing a failed
## verification on every clock tick.
func checks_pass(code: String, store: ComponentStore, safety: SafetyState, ec_pulsed: bool = false) -> bool:
	var entry: Dictionary = _data.error_codes.get(code, {})
	var conditions: Variant = entry.get("verification_conditions", [])
	var procedures: Array = _data.procedures.get(code, [])
	var has_checks: bool = (conditions is Array and not (conditions as Array).is_empty()) or not procedures.is_empty()
	if not has_checks or not Predicate.evaluate_all(conditions if conditions is Array else [], store, safety):
		return false
	# The registry requires the elevator to be running. A real pulse while
	# this gate holds verifies the drive independently of the service audit.
	if code == "EJ" and ec_pulsed:
		return true
	for procedure: Dictionary in procedures:
		if not Predicate.evaluate_all(procedure.get("verification", []), store, safety):
			return false
	return true


## The player can return a detached cover after the EJ case has closed.
## Apply its usual isolation and tool checks with independent progress so
## another open repair never gains an elevator procedure step.
func refit_elevator_guard(store: ComponentStore, safety: SafetyState, practice: bool) -> InteractionResult:
	var result := InteractionResult.new()
	result.component_id = &"elevator.rear_guard"
	result.interaction = &"reinstall"
	if not practice and not safety.is_isolated():
		return _block(result, &"not_isolated", _isolation_reason(safety))
	var service := RepairValidator.new(_data)
	return service._repair(result, &"", "EJ", store, safety, null, false, practice, false)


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


func _observe(result: InteractionResult, tool: StringName, store: ComponentStore, diagnostics: DiagnosticEngine) -> InteractionResult:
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


func _repair(result: InteractionResult, tool: StringName, code: String, store: ComponentStore, safety: SafetyState, sensors: SensorModel, partial_shark_clear: bool, practice_safety: bool, elevator_grip: bool) -> InteractionResult:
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
		var refusal: Dictionary = _check_step(candidate["procedure"], candidate["step"], tool, store, safety, practice_safety, elevator_grip)
		if refusal.is_empty():
			if result.interaction == &"replace":
				if sensors != null and sensors.service != null and sensors.service.visual(result.component_id) == "removed":
					return _block(result, &"empty_mount", "The mount is empty. Fit a part in Field service first.")
				# The AS spare step validates the entire connected lead. A
				# withdrawn lead has a separate service action and seating step.
				if result.component_id == &"ball_accelerator.as_cable" and store.get_field(result.component_id, ComponentStore.FIELD_CONNECTION) == "disconnected":
					return _block(result, &"plug_withdrawn", "Use Field service to replace the withdrawn lead, then seat the plug.")
			if practice_safety:
				result.safety_note = _practice_note(candidate, store, safety)
			# Same isolation and procedure checks on each grab. Only the last
			# pin releases the switch and completes the documented repair.
			if partial_shark_clear:
				result.allowed = true
				result.reason_id = &"pin_remaining"
				result.reason = "One pin removed. Another pin still blocks the shark."
				return result
			_perform(result, candidate["procedure"], candidate["step"], store, safety, sensors)
			_mark_shared_steps(candidates, candidate, tool, store, safety, practice_safety)
			return result
		if first_refusal.is_empty():
			first_refusal = refusal
	return _block(result, StringName(str(first_refusal["id"])), str(first_refusal["reason"]))


## One note per accepted interaction, even when multiple procedures share it.
func _practice_note(candidate: Dictionary, store: ComponentStore, safety: SafetyState) -> String:
	var prerequisites: Array = candidate.procedure.get("safety_prerequisites", [])
	if safety.is_isolated() and Predicate.evaluate_all(prerequisites, store, safety, false, true) and Predicate.evaluate(candidate.step.precondition, store, safety, false, true):
		return ""
	return "Skipped STOP before service."


## {} when the step may run, else {"id", "reason"}.
func _check_step(procedure: Dictionary, step: Dictionary, tool: StringName, store: ComponentStore, safety: SafetyState, practice_safety: bool, elevator_grip: bool = false) -> Dictionary:
	var procedure_id: String = str(procedure["procedure_id"])
	if not Predicate.evaluate_all(procedure.get("safety_prerequisites", []), store, safety, practice_safety, true):
		if not safety.stopped_for_service():
			return {"id": "safety_prerequisite", "reason": "Use the lane's STOP/RUN or rear stop switch before service in the simulator (%s p.6-3, step 1)." % DOC_ID}
		return {"id": "safety_prerequisite", "reason": "the safety prerequisites of %s do not hold (%s p.6-3, step 1)" % [procedure_id, DOC_ID]}
	var step_tool: Variant = step.get("tool")
	if step_tool is String and StringName(step_tool) != tool:
		return {"id": "wrong_tool", "reason": "step %s needs the tool '%s'" % [step["step_id"], step_tool]}
	var order: int = int(step["order"])
	# A new EC timeout starts a new procedure log. A guard already on
	# the floor cannot be removed again. A pin can also escape on impact.
	var guard_off: bool = procedure_id in ["ej_pin_caught", "ej_shovel_wedged"] and store.get_field(&"elevator.rear_guard", ComponentStore.FIELD_CONNECTION) == "disconnected"
	var lower_levels: Array[int] = []
	var done_levels: Array[int] = []
	var first_open: Dictionary = {}
	for other: Dictionary in procedure.get("steps", []):
		var other_order: int = int(other["order"])
		if other_order >= order:
			continue
		if not lower_levels.has(other_order):
			lower_levels.append(other_order)
		var already_off: bool = guard_off and other.step_id == "remove_rear_elevator_guard"
		var pin_clear: bool = guard_off and procedure_id == "ej_pin_caught" and other_order == 2 \
			and store.get_field(&"elevator.assembly", &"obstruction") == "none" \
			and store.get_field(&"elevator.top_bracket", &"obstruction") == "none" \
			and store.get_field(&"elevator.shovel", &"mechanical_condition") == "ok"
		if already_off or pin_clear or is_step_validated(procedure_id, str(other["step_id"])):
			done_levels.append(other_order)
	for other: Dictionary in procedure.get("steps", []):
		var other_order: int = int(other["order"])
		if lower_levels.has(other_order) and not done_levels.has(other_order):
			first_open = other
			break
	# A visible pin is directly grabbable in assisted simulator modes.
	# Do not claim an unperformed guard step in the audit. Expert still
	# requires the full procedure and the guard remains physically solid.
	var assisted_pull: bool = elevator_grip and practice_safety and procedure_id == "ej_pin_caught" \
		and step.interaction_type == "clear_obstruction" and first_open.get("step_id") == "remove_rear_elevator_guard"
	if not first_open.is_empty() and not assisted_pull:
		return {"id": "step_order", "reason": "step %s must be done first" % first_open["step_id"]}
	if not Predicate.evaluate(step.get("precondition", {}), store, safety, practice_safety, true):
		return {"id": "precondition", "reason": "the precondition of step %s does not hold" % step["step_id"]}
	return {}


func _perform(result: InteractionResult, procedure: Dictionary, step: Dictionary, store: ComponentStore, safety: SafetyState, sensors: SensorModel) -> InteractionResult:
	var effect: Dictionary = EFFECTS.get(String(result.interaction), {})
	for field: String in effect:
		store.set_field(result.component_id, StringName(field), effect[field])
	if sensors != null:
		if sensors.service != null and result.interaction == &"replace" and result.component_id == &"ball_accelerator.as_cable":
			sensors.service.renew_wire(result.component_id)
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
func _mark_shared_steps(candidates: Array, performed: Dictionary, tool: StringName, store: ComponentStore, safety: SafetyState, practice_safety: bool) -> void:
	for candidate: Dictionary in candidates:
		if is_same(candidate, performed):
			continue
		var procedure: Dictionary = candidate["procedure"]
		var step: Dictionary = candidate["step"]
		if not _check_step(procedure, step, tool, store, safety, practice_safety).is_empty():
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
	result.safety_note = ""
	result.reason_id = reason_id
	result.reason = reason
	return result
