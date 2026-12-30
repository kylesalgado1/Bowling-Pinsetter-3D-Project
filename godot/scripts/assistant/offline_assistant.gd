class_name OfflineAssistant
extends RefCounted
## Godot's own deterministic assistant, used when the backend is down, times out or answers
## something that fails validation (SPEC section 18: the core game works offline).
##
## It is a port of backend/providers/offline.py, so the answers stay consistent with the
## backend's offline provider. Differences: it reads the verified data files (error_codes,
## repair_procedures, machine_states, components) instead of the backend's chunk index, so each
## statement cites the data entry's own `source` / `doc_refs`; sentences the backend takes from
## the verification log's standard operating procedure chunks are used only where data/ carries
## the same cited fact (p.6-3 steps 1 and 2 via each code's diagnostic_procedure), otherwise left
## out. Statements about the player's own game state cite nothing (they come from the snapshot).
##
## Input is ONLY (question, AssistanceFilter context, CoreData): it never sees the simulation, so
## it cannot leak hidden data. Causes are named only as the context allows (suspected,
## engine-confirmed, or revealed at beginner with the reveal toggle). Its commands go through the
## same AssistantCommandValidator as the backend's (the caller does that).
##
## gameplay_assumption: the keyword intent matching and the answer templates are game design;
## the facts inside the answers come from the cited data entries.

const PROVIDER: String = "godot_offline"
const NOT_SUPPORTED: String = "not supported by available documentation."
const SOP_PAGE: String = "6-3"

## Ordered: the first matching intents answer first (backend/providers/offline.py INTENT_PATTERNS).
## "safety" is Godot's own addition (the backend's list does not have it yet): it answers the
## panel's quick question "Is the machine safe to work on?". It matches "safe", not "safety", so a
## question about the TS1 "safety switch" keeps its old intents.
const INTENT_PATTERNS: Array[Array] = [
	["safety", "\\b(safe|safely|isolat\\w*|lock(ed)? ?out)\\b"],
	["verify", "\\b(did i fix|fixed|still (active|there|showing|on)|resolved|verif\\w*|why is .* still|is it fixed)\\b"],
	["next", "\\b(next|what now|step|how do i (fix|repair)|what should i do)\\b"],
	["tool", "\\b(tool|ohmmeter|meter|measure|continuity)\\b"],
	["inspect", "\\b(inspect|check first|look at first|causes?|suspects?|highlight|possible|culprit)\\b"],
	["where", "\\b(where|show me|locate|find)\\b"],
	["normal", "\\b(normal\\w*|how does .* work|supposed to)\\b"],
	["stopped", "\\b(why .*stop\\w*|stopped|trouble light|shut ?down)\\b"],
	["meaning", "\\b(mean\\w*|code|what is|what does|explain)\\b"],
]
const VERIFY_TEXT: Dictionary = {
	"none": "No verification has run yet.",
	"pending": "Verification is pending: the simulator has not confirmed the repair yet.",
	"passed": "The simulator's verification passed.",
	"failed": "The simulator's verification failed: the fault condition is still present.",
}

var index: AssistantDataIndex = null

var _intents: Array[Dictionary] = []
var _switch_word: RegEx = null
var _affected_word: RegEx = null
## Statements of the answer being built: [{"text", "citations"}].
var _statements: Array[Dictionary] = []
var _commands: Array[Dictionary] = []


func _init(core: CoreData = null) -> void:
	index = AssistantDataIndex.for_data(core if core != null else Config.core_data())
	for pair: Array in INTENT_PATTERNS:
		var regex: RegEx = AssistantDataIndex._compile(str(pair[1]))
		if regex != null:
			_intents.append({"name": str(pair[0]), "regex": regex})
	# "The switch", and the one behind the error: "Show me the affected sensor".
	_switch_word = AssistantDataIndex._compile("\\b(?:switch|sensor|contact)\\b")
	_affected_word = AssistantDataIndex._compile("\\b(?:affected|faulty|failed|tripped|triggered|responsible|involved)\\b")


## Matched intents in answer order; empty when nothing matched.
func classify(question: String) -> PackedStringArray:
	var lowered: String = question.to_lower()
	var result: PackedStringArray = PackedStringArray()
	for intent: Dictionary in _intents:
		var regex: RegEx = intent["regex"]
		if regex.search(lowered) != null:
			result.append(str(intent["name"]))
	return result


## The raw response {"message", "citations", "commands", "provider"} in the shape of
## ai_response.schema.json. The caller validates it like any backend response.
func answer(question: String, context: Dictionary) -> Dictionary:
	_statements = []
	_commands = []
	var policy: AssistantPolicy = AssistantPolicy.build(context, index, question)
	var intents: PackedStringArray = classify(question)
	if intents.is_empty():
		intents = PackedStringArray(["meaning"]) if not index.codes_in_text(question).is_empty() else PackedStringArray(["problem"])
	var target: String = _target_component(question, policy, intents)
	for intent: String in intents:
		match intent:
			"safety":
				_safety(policy)
			"verify":
				_verify(policy)
			"next":
				_next(policy)
			"tool":
				_tool(policy)
			"inspect":
				_inspect(policy)
			"where":
				_where(policy, target)
			"normal":
				_normal(policy, target)
			"problem":
				# The backend matches the manual's Problem/Cause/Corrective Action rows from the
				# verification log; data/ does not carry them, so only a part the question refers
				# to is described.
				var refers: bool = not index.components_in_text(question).is_empty() or _switch_word.search(question.to_lower()) != null
				_about(policy, target if refers else "")
			"stopped":
				_stopped(policy)
			_:
				_meaning(policy, question)
	if _statements.is_empty():
		_say(NOT_SUPPORTED, [])
	var texts: PackedStringArray = PackedStringArray()
	var citations: Array = []
	for statement: Dictionary in _statements:
		texts.append(str(statement["text"]))
		for citation: Dictionary in statement["citations"]:
			if not citations.has(citation):
				citations.append(citation)
	return {"message": " ".join(texts), "citations": citations, "commands": _commands.duplicate(true), "provider": PROVIDER}


# --- Building blocks ----------------------------------------------------------------------------

func _say(text: String, citations: Array) -> void:
	for statement: Dictionary in _statements:
		if statement["text"] == text:
			return
	var clean: Array = []
	for raw: Variant in citations:
		var citation: Dictionary = AssistantDataIndex.citation(raw)
		if not citation.is_empty() and not clean.has(citation):
			clean.append(citation)
	_statements.append({"text": text, "citations": clean})


func _command(command: Dictionary) -> void:
	if not _commands.has(command):
		_commands.append(command)


func _primary_code(policy: AssistantPolicy) -> String:
	if not policy.displayed_code().is_empty():
		return policy.displayed_code()
	for key: String in ["confirmed_root_cause", "revealed_fault"]:
		var r: Dictionary = policy.ref(key)
		if not r.is_empty():
			return str(r["code"])
	var codes: PackedStringArray = AssistantDataIndex._sorted_keys(policy.active_codes)
	return codes[0] if not codes.is_empty() else ""


## The switch whose reading drives the displayed code (TS1 for J1), else the one its title names
## (EC for EJ).
func _code_switch(policy: AssistantPolicy) -> String:
	var code: String = _primary_code(policy)
	if code.is_empty():
		return ""
	var info: Dictionary = index.error_code(code)
	var conditions: Array = info.get("sensor_conditions", [])
	if not conditions.is_empty() and conditions[0] is Dictionary:
		return str((conditions[0] as Dictionary).get("component_id", ""))
	for part: String in index.components_in_text(str(info.get("title", ""))):
		if not index.switch_id_for(part).is_empty():
			return part
	return ""


func _target_component(question: String, policy: AssistantPolicy, intents: PackedStringArray) -> String:
	var mentioned: PackedStringArray = index.components_in_text(question)
	if not mentioned.is_empty():
		return mentioned[0]
	var camera: String = policy.camera_target()
	if _switch_word.search(question.to_lower()) != null:
		# "the switch": the camera's switch if it is on one, else the displayed code's switch.
		# "the affected switch" is always that of the code.
		var code_switch: String = _code_switch(policy)
		if not code_switch.is_empty() and _affected_word.search(question.to_lower()) != null:
			return code_switch
		if not camera.is_empty() and not index.switch_id_for(camera).is_empty():
			return camera
		if not code_switch.is_empty():
			return code_switch
	if not camera.is_empty():
		return camera
	if intents.has("normal"):
		var normal_switch: String = _code_switch(policy)
		if not normal_switch.is_empty():
			return normal_switch
	var suspects: PackedStringArray = AssistantDataIndex._sorted_keys(policy.suspect_component_ids)
	return suspects[0] if not suspects.is_empty() else ""


## A p.6-3 clearing-procedure step (GS-TS-47-902739-000 p.6-3, "Bowling in Progress / Pinsetter
## Clearing Procedure After Stop") as the data carries it: the primary code's own
## diagnostic_procedure entry first, else the first code that cites it.
func _sop_step(policy: AssistantPolicy, step: int) -> Dictionary:
	var codes: PackedStringArray = PackedStringArray()
	var primary: String = _primary_code(policy)
	if not primary.is_empty():
		codes.append(primary)
	codes.append_array(index.data.code_order)
	for code: String in codes:
		for entry: Variant in index.error_code(code).get("diagnostic_procedure", []):
			if not (entry is Dictionary):
				continue
			var e: Dictionary = entry
			var src: Dictionary = AssistantDataIndex.citation(e.get("source"))
			if int(e.get("step", 0)) == step and str(src.get("page", "")) == SOP_PAGE:
				return e
	return {}


func _doc_reference(policy: AssistantPolicy, source: Variant) -> void:
	var citation: Dictionary = AssistantDataIndex.citation(source)
	if not citation.is_empty() and policy.list("available_docs").has(citation["doc_id"]):
		_command({"type": "show_doc_reference", "doc_id": citation["doc_id"], "page": citation["page"]})


func _isolation_first(policy: AssistantPolicy) -> void:
	# A running machine with no code has no open case: never tell the player to stop it.
	var safety: Variant = policy.context.get("safety")
	var isolated: bool = safety is Dictionary and bool((safety as Dictionary).get("isolated", false))
	if isolated or policy.case_closed:
		return
	# GS-TS-47-902739-000 p.6-3, step 1: stop the pinsetter (rear stop switch or STOP/RUN at STOP).
	var step: Dictionary = _sop_step(policy, 1)
	if not step.is_empty():
		_say("The pinsetter is not isolated yet. " + str(step.get("description", "")), [step.get("source")])


func _describe_component(target: String) -> void:
	var sw: Dictionary = index.switch_by_component.get(target, {})
	if not sw.is_empty():
		_say("Switch %s (%s, %s): %s" % [str(sw.get("switch_id", "")).to_upper(), index.display_name(target), target, sw.get("detects", "")], [sw.get("source")])
	var entry: Dictionary = index.component(target)
	var refs: Array = entry.get("doc_refs", [])
	if entry.is_empty() or refs.is_empty():
		return
	# Only the registry name and id, cited to where the manual documents the component. The data's
	# parent_id hierarchy carries no citation of its own, so it is never stated as a machine fact.
	_say("%s (%s)." % [index.display_name(target), target], [refs[0]])


# --- Intents ------------------------------------------------------------------------------------

func _meaning(policy: AssistantPolicy, question: String) -> void:
	var named: PackedStringArray = index.codes_in_text(question)
	if named.is_empty() and not index.unknown_codes_in_text(question).is_empty():
		# The question names a code the manual's table does not have ("code 99"): never answer
		# about the displayed code instead.
		return
	var code: String = named[0] if not named.is_empty() else _primary_code(policy)
	if code.is_empty():
		_say("No error code is displayed right now.", [])
		return
	var info: Dictionary = index.error_code(code)
	if info.is_empty() or AssistantDataIndex.citation(info.get("source")).is_empty():
		return
	_say("Code %s (%s): %s." % [code, info.get("extended_code", ""), str(info.get("title", "")).trim_suffix(".")], [info["source"]])
	# The assistant context does not reveal which timing profile is active.
	if NexgenCycle.is_load(code):
		_say("The Training profile allows %d seconds for loading. The Manual profile allows %d seconds." % [
			ControllerMonitors.LOAD_MS / 1000, ControllerMonitors.MANUAL_LOAD_MS / 1000], [])
	elif NexgenCycle.is_detector_test(code):
		_say("The Training profile allows %d seconds for confirmation. With the Manual profile, the simulator reports a miss at the diagnostic sample." % (ControllerMonitors.LOAD_MS / 1000), [])
	var conditions: PackedStringArray = PackedStringArray()
	for pred: Variant in info.get("sensor_conditions", []):
		if pred is Dictionary and (pred as Dictionary).has("component_id"):
			var p: Dictionary = pred
			conditions.append("%s (%s) is %s" % [index.display_name(str(p["component_id"])), p["component_id"], p.get("value", "")])
	var facts: Dictionary = index.facts_for(code)
	if not facts.is_empty():
		# Source-tagged facts (data/documentation/fault_facts.json) replace the bare sensor
		# condition, like backend/providers/offline.py _meaning.
		_facts(policy, code, facts)
	elif not conditions.is_empty():
		_say("The controller shows %s when %s." % [code, "; ".join(conditions)], [info["source"]])
	_doc_reference(policy, info["source"])


## The facts of a code in the order of backend/providers/offline.py _facts: manual, field
## experience, inferred, generic, simulator assumption, then what the manual leaves unspecified.
## Each sentence says its source tag. A fact about specific causes is given only when every cause
## is in play (AssistantPolicy.allowed_causes), a clear flow only with step guidance
## (backend/retrieval/fact_chunks.py fact_chunks). Only a manual fact whose page the validator
## accepts is cited; the others are never passed off as a page of a manual.
func _facts(policy: AssistantPolicy, code: String, entry: Dictionary) -> void:
	var by_tag: Dictionary = {}
	for raw: Variant in entry.get("facts", []):
		if not (raw is Dictionary):
			continue
		var fact: Dictionary = raw
		if str(fact.get("kind", "fact")) == "clear" and not policy.perm("step_guidance"):
			continue
		var causes: Variant = fact.get("cause_ids")
		var hidden: bool = false
		if causes is Array:
			for cause_id: Variant in causes:
				if not policy.allowed_causes.has("%s|%s" % [code, cause_id]):
					hidden = true
		if hidden:
			continue
		var tag: String = str(fact.get("source_tag", AssistantDataIndex.source_tag_of(fact.get("source"))))
		if not by_tag.has(tag):
			by_tag[tag] = []
		(by_tag[tag] as Array).append(fact)
	for tag: String in AssistantDataIndex.SOURCE_TAGS:
		for fact: Dictionary in by_tag.get(tag, []):
			var text: String = str(fact.get("text", ""))
			var citation: Dictionary = AssistantDataIndex.citation(fact.get("source"))
			var citable: bool = tag == "manual" and not citation.is_empty() and index.is_known_doc(str(citation["doc_id"])) and index.is_valid_doc_page(str(citation["doc_id"]), str(citation["page"]))
			match tag:
				"manual":
					if citable:
						_say("The manual (%s p.%s) says: %s" % [citation["doc_id"], citation["page"], text], [citation])
					elif not citation.is_empty():
						_say("A manual (%s p.%s) says: %s" % [citation["doc_id"], citation["page"], text], [])
					else:
						_say("A manual (page not yet located) says: %s" % text, [])
				"generic":
					_say("Generic clear flow (the manual gives no %s-specific procedure): %s" % [code, text], [])
				"field_experience":
					_say("From field experience (not in the manual): %s" % text, [])
				"inferred":
					_say("Inferred, not stated in the manual: %s" % text, [])
				_:
					_say("Simulator assumption (not a Brunswick fact): %s" % text, [])
	for raw: Variant in entry.get("unspecified", []):
		if raw is Dictionary:
			var item: Dictionary = raw
			var said: String = str(item.get("text", ""))
			if not said.to_lower().contains(AssistantDataIndex.UNSPECIFIED):
				said = "%s: %s." % [str(item.get("field", "")).replace("_", " "), AssistantDataIndex.UNSPECIFIED]
			_say(said, [])


func _stopped(policy: AssistantPolicy) -> void:
	var state: Dictionary = index.state_by_id.get(str(policy.context.get("machine_state", "")), {})
	if not state.is_empty() and not AssistantDataIndex.citation(state.get("source")).is_empty():
		_say(str(state.get("description", "")), [state["source"]])
	_meaning(policy, "")


func _no_open_case(policy: AssistantPolicy) -> void:
	_say("No error code is displayed and the machine is %s; the simulator's verification status is %s." % [
		str(policy.context.get("machine_state", "")).replace("_", " "), policy.context.get("verification_status", "none")], [])


func _inspect(policy: AssistantPolicy) -> void:
	if policy.case_closed:
		_no_open_case(policy)
	_isolation_first(policy)
	var inspected: Dictionary = policy.inspected_ids()
	var mentioned: Array[Array] = []
	var confirmed: Dictionary = policy.ref("confirmed_root_cause")
	var revealed: Dictionary = policy.ref("revealed_fault")
	if not confirmed.is_empty():
		mentioned.append([str(confirmed["code"]), str(confirmed["cause_id"]), "The diagnostic engine confirmed this cause"])
	elif not revealed.is_empty():
		mentioned.append([str(revealed["code"]), str(revealed["cause_id"]), "Revealed root cause"])
	else:
		var suspects: Array[Array] = []
		for suspect: Variant in policy.list("suspected_causes"):
			if suspect is Dictionary:
				suspects.append([str((suspect as Dictionary).get("code", "")), str((suspect as Dictionary).get("cause_id", "")), "Suspected cause"])
		suspects.sort_custom(func(a: Array, b: Array) -> bool: return "%s|%s" % [a[0], a[1]] < "%s|%s" % [b[0], b[1]])
		mentioned.append_array(suspects)
	var said_any: bool = false
	for item: Array in mentioned:
		var code: String = item[0]
		var cause: Dictionary = index.cause(code, str(item[1]))
		var source: Variant = index.error_code(code).get("source")
		if cause.is_empty() or AssistantDataIndex.citation(source).is_empty():
			continue
		said_any = true
		_say("%s for %s: %s" % [item[2], code, cause.get("description", "")], [source])
		var done: PackedStringArray = PackedStringArray()
		for id: Variant in cause.get("component_ids", []):
			if inspected.has(str(id)):
				done.append(index.display_name(str(id)))
		if not done.is_empty():
			_say("You have already inspected: %s." % ", ".join(done), [])
	if mentioned.is_empty() or not said_any:
		# GS-TS-47-902739-000 p.6-3, step 2: look for jammed pins on the shark switch or distributor.
		var step: Dictionary = _sop_step(policy, 2)
		if not step.is_empty():
			_say(str(step.get("description", "")), [step.get("source")])
		var primary: String = _primary_code(policy)
		var info: Dictionary = index.error_code(primary) if not primary.is_empty() else {}
		var citation: Dictionary = AssistantDataIndex.citation(info.get("source"))
		if not citation.is_empty():
			_say("The manual lists the possible causes of code %s on page %s." % [primary, citation["page"]], [citation])
			_doc_reference(policy, citation)
		return
	if policy.perm("highlight_suspects") and not policy.suspect_component_ids.is_empty() and not policy.case_closed:
		var ids: PackedStringArray = AssistantDataIndex._sorted_keys(policy.suspect_component_ids)
		_command({"type": "highlight", "component_ids": Array(ids), "role": "suspected"})
		var remaining: PackedStringArray = PackedStringArray()
		for id: String in ids:
			if not inspected.has(id):
				remaining.append(id)
		if policy.perm("auto_camera") and not remaining.is_empty():
			_command({"type": "focus_camera", "component_id": remaining[0]})


func _where(policy: AssistantPolicy, target: String) -> void:
	if target.is_empty():
		return
	_describe_component(target)
	if policy.may_point_at(target):
		_command({"type": "focus_camera", "component_id": target})
	if policy.any_selectable or policy.selectable_component_ids.has(target):
		_command({"type": "highlight", "component_ids": [target], "role": "selected"})


func _about(policy: AssistantPolicy, target: String) -> void:
	if target.is_empty():
		return
	_describe_component(target)
	if policy.may_point_at(target):
		_command({"type": "show_info", "component_id": target})


func _normal(policy: AssistantPolicy, target: String) -> void:
	if target.is_empty():
		return
	var sw: Dictionary = index.switch_by_component.get(target, {})
	if sw.is_empty() or AssistantDataIndex.citation(sw.get("source")).is_empty():
		# Nothing cited explains how this part normally works, so nothing is demonstrated.
		return
	_say("Switch %s (%s, %s): %s" % [str(sw.get("switch_id", "")).to_upper(), index.display_name(target), target, sw.get("detects", "")], [sw["source"]])
	if policy.may_point_at(target):
		_command({"type": "demonstrate_normal_operation", "component_id": target})


func _tool(policy: AssistantPolicy) -> void:
	# The backend's cable-continuity sentence comes from the verification log (p.6-7), which
	# data/ does not carry; only a tool a documented next step names is stated here.
	if policy.perm("step_guidance") and not policy.case_closed:
		for proc: Dictionary in _next_procedures(policy):
			for step: Dictionary in _next_steps(policy, proc):
				var tool: Variant = step.get("tool")
				if tool is String and not str(tool).is_empty():
					_say("The documented step '%s' uses: %s." % [str(step.get("description", "")).trim_suffix("."), tool], [step.get("source", proc.get("source"))])
	var selected: Variant = policy.context.get("selected_tool")
	if selected is String and not str(selected).is_empty():
		_say("Your selected tool is: %s." % selected, [])


func _next_procedures(policy: AssistantPolicy) -> Array[Dictionary]:
	var procedures: Array[Dictionary] = policy.allowed_procedures.duplicate()
	var revealed: Dictionary = policy.ref("revealed_fault")
	if policy.ref("confirmed_root_cause").is_empty() and not revealed.is_empty():
		var only: Array[Dictionary] = []
		for proc: Dictionary in procedures:
			if str(proc.get("code", "")) == str(revealed["code"]) and str(proc.get("cause_id", "")) == str(revealed["cause_id"]):
				only.append(proc)
		if not only.is_empty():
			procedures = only
	procedures.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("procedure_id", "")) < str(b.get("procedure_id", "")))
	return procedures


## The remaining steps of a procedure that come next (the lowest remaining order). Steps sharing an
## order are alternatives (ADR 0001): one completed step closes its group unless the test cycle
## then failed, in which case the other alternatives stay on offer.
func _next_steps(policy: AssistantPolicy, proc: Dictionary) -> Array[Dictionary]:
	var proc_id: String = str(proc.get("procedure_id", ""))
	var done: Dictionary = {}
	for entry: Variant in policy.list("completed_steps"):
		if entry is Dictionary:
			done["%s|%s" % [(entry as Dictionary).get("procedure_id", ""), (entry as Dictionary).get("step_id", "")]] = true
	var steps: Array[Dictionary] = []
	for step: Variant in proc.get("steps", []):
		if step is Dictionary:
			steps.append(step)
	var remaining: Array[Dictionary] = []
	if str(policy.context.get("verification_status", "")) == "failed":
		for step: Dictionary in steps:
			if not done.has("%s|%s" % [proc_id, step.get("step_id", "")]):
				remaining.append(step)
	else:
		var done_orders: Dictionary = {}
		for step: Dictionary in steps:
			if done.has("%s|%s" % [proc_id, step.get("step_id", "")]):
				done_orders[int(step.get("order", 0))] = true
		for step: Dictionary in steps:
			if not done_orders.has(int(step.get("order", 0))):
				remaining.append(step)
	if remaining.is_empty():
		return remaining
	var first_order: int = int(remaining[0].get("order", 0))
	for step: Dictionary in remaining:
		first_order = mini(first_order, int(step.get("order", 0)))
	var result: Array[Dictionary] = []
	for step: Dictionary in remaining:
		if int(step.get("order", 0)) == first_order:
			result.append(step)
	return result


func _next(policy: AssistantPolicy) -> void:
	if policy.case_closed:
		# Recovered or healthy lane: no remaining steps, no isolation, no step commands.
		_no_open_case(policy)
		return
	if not policy.perm("step_guidance"):
		var code: String = _primary_code(policy)
		var citation: Dictionary = AssistantDataIndex.citation(index.error_code(code).get("source")) if not code.is_empty() else {}
		if not citation.is_empty():
			_say("The manual describes code %s on page %s." % [code, citation["page"]], [citation])
			_doc_reference(policy, citation)
		return
	_isolation_first(policy)
	var procedures: Array[Dictionary] = _next_procedures(policy)
	var single: bool = procedures.size() == 1
	for proc: Dictionary in procedures:
		var next_steps: Array[Dictionary] = _next_steps(policy, proc)
		if next_steps.is_empty():
			_say("Every step of '%s' is completed; verification status is %s." % [proc.get("title", ""), policy.context.get("verification_status", "none")], [])
			continue
		var cause: Dictionary = index.cause(str(proc.get("code", "")), str(proc.get("cause_id", "")))
		var cause_text: String = str(cause.get("description", proc.get("cause_id", ""))).rstrip(".")
		var targets: Array = []
		for step: Dictionary in next_steps:
			var prefix: String = "Next step" if single else "If the cause is '%s', the step is" % cause_text
			_say("%s: %s" % [prefix, step.get("description", "")], [step.get("source", proc.get("source"))])
			var target: String = str(step.get("target_component_id", ""))
			if not targets.has(target):
				targets.append(target)
		if single:
			# Only one procedure in play (a confirmed or revealed cause, or a single suspect):
			# with several causes still open the assistant never points at one of them.
			targets.sort()
			_command({"type": "show_repair_step", "step_id": str(next_steps[0].get("step_id", ""))})
			_command({"type": "highlight", "component_ids": targets, "role": "repair_step"})


## What Godot knows about isolation: the snapshot's safety flags (game state, cited to nothing),
## then, while a case is open and the machine is not isolated, the documented first step of the
## clearing procedure (p.6-3 step 1, from the data). It never says whether working is safe: the
## simulator has no such verdict and the data documents none.
func _safety(policy: AssistantPolicy) -> void:
	var safety: Variant = policy.context.get("safety")
	if not (safety is Dictionary):
		return
	var flags: Dictionary = safety
	_say("The simulator reports the pinsetter %s: the rear mechanic stop switch is %s and the STOP/RUN switch is %s." % [
		"isolated" if bool(flags.get("isolated", false)) else "not isolated",
		"off" if bool(flags.get("mechanic_stop_switch_off", false)) else "on",
		"at STOP" if bool(flags.get("stop_run_at_stop", false)) else "at RUN"], [])
	_isolation_first(policy)


func _verify(policy: AssistantPolicy) -> void:
	var status: String = str(policy.context.get("verification_status", "none"))
	_say(str(VERIFY_TEXT.get(status, VERIFY_TEXT["none"])), [])
	var code: String = policy.displayed_code()
	if code.is_empty():
		_say("No error code is displayed right now.", [])
		return
	var info: Dictionary = index.error_code(code)
	var citation: Dictionary = AssistantDataIndex.citation(info.get("source"))
	if citation.is_empty():
		return
	_say("The display still shows code %s (%s)." % [code, info.get("extended_code", "")], [citation])
	var readings: Variant = policy.context.get("sensor_readings")
	for pred: Variant in info.get("sensor_conditions", []):
		if not (pred is Dictionary) or not (readings is Dictionary):
			continue
		var p: Dictionary = pred
		var reading: Variant = (readings as Dictionary).get(str(p.get("component_id", "")))
		if typeof(reading) == TYPE_NIL:
			continue
		_say("%s (%s) reads %s; the controller shows %s when it is %s." % [index.display_name(str(p["component_id"])), p["component_id"], reading, code, p.get("value", "")], [citation])
