extends RefCounted
## Beginner recommendations. The menu and world use the same set of remaining
## test points. Reading a suggestion never inspects a part or applies a repair.

const Locator := preload("res://scripts/highlighting/fault_locator.gd")
const Shelf := preload("res://scripts/mechanics/spare_shelf.gd")
const SHORT_NAMES := {
	&"table.ts1_mechanism": "TS1 mechanism",
	&"table.height_adjustment": "Table height",
	&"table.angle_adjustment.01": "Table angle 1",
	&"table.angle_adjustment.02": "Table angle 2",
	&"tower.ts2_spring": "TS2 spring",
	&"distributor.motor_belt": "Distributor belt",
	&"distributor.transport_drive": "Transport drive",
	&"sweep.assembly": "Sweep assembly",
}


static func label(id: StringName) -> String:
	var base := ComponentRegistry.base_id(id)
	if Shelf.STOCK.has(base):
		return Shelf.part_name(base)
	if String(base).begins_with("table.pin_detector_plate."):
		return "Detector plate %d" % int(String(base).get_slice(".", 2))
	return SHORT_NAMES.get(base, Locator.SHORT_LABELS.get(String(base), ComponentRegistry.display_name(base)))


## The F menu owns input while it is open. The world markers may be hidden,
## so rebuild the evidence for the actual owner of this mounted component.
static func for_selection(lane: LaneController, interaction: InteractionSystem, component: StringName) -> Dictionary:
	if Config.assistance_level != &"beginner" or lane == null or component.is_empty():
		return {}
	var first := 3 if ComponentRegistry.instance_lane(component) > 2 else 1
	var number := first + int(lane.route(component).lane)
	if not lane.is_case_open(number):
		return {}
	var points := Locator.targets(lane, number)
	var step := next(lane, number, points, component)
	if step.is_empty():
		return {}
	var cue := {"action": &"", "fitting": &"", "text": ""}
	var target: StringName = step.target
	if target != component:
		if ComponentRegistry.base_id(target) == NexgenCycle.A and target in ActionMenu.fittings_for(component):
			cue.fitting = target
			cue.text = "Choose Mounted parts → Switch A behind this cluster."
		elif ComponentRegistry.base_id(target) == NexgenCycle.G and target in ActionMenu.fittings_for(component):
			cue.fitting = target
			cue.text = "The sweep release covers the G switch. Choose Mounted parts → G switch just below it."
		elif target in ActionMenu.fittings_for(component):
			cue.fitting = target
			cue.text = "Choose Mounted parts → %s." % label(target)
		elif ComponentRegistry.base_id(target) == NexgenCycle.G and ComponentRegistry.base_id(component) == &"wiring.switch_g":
			cue.text = "Close [F]. Press [E] again on the wire to select the G switch."
		elif ComponentRegistry.base_id(component) == MachineCodeVisuals.BOARD and ComponentRegistry.base_id(target) == NexgenCycle.SWEEP:
			cue.text = "Close [F]. Press [E] again on the board to select the sweep assembly."
		else:
			cue.text = (step.result + " " if not step.result.is_empty() else "") + "Close [F] and select %s with [E]." % label(target)
		return cue
	cue.action = step.action
	cue.text = step.reason
	if step.action == &"measure":
		if interaction.current_tool != RepairValidator.TOOL_OHMMETER:
			cue.text = "Choose Equip ohmmeter, then Measure to test the circuit."
		elif ComponentRegistry.base_id(target) in NexgenCycle.CONTACTS:
			cue.text = "Ohmmeter ready. Choose Measure to check the switch."
	var hand := HandGrab.find(lane.get_tree())
	if step.action == &"replace" and hand != null and not hand.spare_id.is_empty() and hand.spare_id != ComponentRegistry.base_id(target):
		cue.action = &""
		cue.text = "Return the spare at the shelf with [E]. "
		cue.text += "Take %s from bin %s." % [label(target), Shelf.slot_name(target)] if Shelf.STOCK.has(ComponentRegistry.base_id(target)) else "Then choose Replace here."
	return cue


## Resolve a player-selected suspect first, or one mounted behind the selected part.
## After a negative reading the locator removes that point and we advance to the next
## test, leaving selection alone.
static func next(lane: LaneController, number: int, points: Array[Dictionary], selected: StringName) -> Dictionary:
	if Config.assistance_level != &"beginner" or points.is_empty():
		return {}
	var code := lane.case_code(number)
	if lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING:
		return {}
	var point: Dictionary = points[0]
	var behind := ActionMenu.fittings_for(selected)
	for candidate: Dictionary in points:
		if candidate.id == selected:
			point = candidate
			break
		if candidate.id in behind and not point.id in behind:
			point = candidate
	var id := ComponentRegistry.base_id(point.id)
	if point.body and id != MachineCodeVisuals.AS_CABLE and not NexgenCycle.is_interruption(code):
		return {} # Visible jams use the live grab, cover and ladder prompts.
	var history: Array = lane.diagnosis(number).completed_inspections
	var values := {}
	for check: Dictionary in history:
		if check.component_id == String(id):
			values.merge(check.observed, true)
	if id == MachineCodeVisuals.AS_CABLE:
		var visuals := lane.machine_view(1 if number <= 2 else 3).code_visuals
		if point.node == visuals.cable_break() and not values.has("electrical_condition"):
			var visible := _finding(&"replace", "The cable has a visible break. Choose Replace or get the spare from bin " + Shelf.slot_name(id) + ".", "Broken AS cable.")
			visible.target = point.id
			return visible
		if point.node == visuals.unplugged_plug():
			values.connection_status = "disconnected"
	var step := _decision(id, values, point.get("needs", PackedStringArray()))
	if NexgenCycle.is_load(code) and point.needs.is_empty() and step.action in [&"inspect", &"measure"]:
		return {} # The circuit is fine and the holder only waits for a pin.
	step.target = point.id
	if step.result.is_empty() and not history.is_empty():
		step.result = _feedback(history.back(), id, step.action)
	return step


static func _finding(action: StringName, reason: String, result := "") -> Dictionary:
	return {"action": action, "reason": reason, "result": result}


## `needs`: the observations that still separate the suspects at this part.
static func _decision(id: StringName, values: Dictionary, needs: PackedStringArray) -> Dictionary:
	var name := label(id)
	var mechanical: String = values.get("mechanical_condition", "")
	var electrical: String = values.get("electrical_condition", "")
	if id == MachineCodeVisuals.AS_CABLE and values.get("connection_status") == "disconnected":
		return _finding(&"connect", "The AS plug is loose. Choose Connect to seat it.", "AS cable unplugged.")
	if values.get("connection_status") == "disconnected":
		return _finding(&"connect", "Choose Connect to seat the plug.", "%s is unplugged." % name)
	if electrical in ["shorted", "open_circuit"] or mechanical == "broken":
		var fault := "broken" if mechanical == "broken" else ("short circuit" if electrical == "shorted" else "open circuit")
		var result := "%s · %s." % [name, fault]
		if id in NexgenCycle.CONTACTS and not electrical.is_empty():
			return _finding(&"replace", "Ohmmeter   ·   %s\nChoose Replace to fit a new switch here." % result, result)
		if not Shelf.STOCK.has(id):
			return _finding(&"replace", result + " Choose Replace.", result)
		return _finding(&"replace", result + " Choose Replace or get the spare from bin %s." % Shelf.slot_name(id), result)
	match mechanical:
		"out_of_adjustment":
			return _finding(&"adjust", "The position is off. Choose Adjust to realign it.", "%s is misaligned." % name)
		"loose":
			return _finding(&"adjust", "The belt is loose. Choose Adjust to tighten it.", "%s is loose." % name)
		"binding":
			return _finding(&"adjust", "The part is sticking. Choose Adjust to free it.", "%s is binding." % name)
	# A loose plug can be seen, so look before testing the circuit.
	if needs.has("connection_status"):
		return _finding(&"inspect", "Choose Inspect to check whether it is plugged in.")
	# The distributor motor can have an electrical OR mechanical fault.
	# A normal reading in either test leaves the other one to do.
	if id == &"distributor.motor" and mechanical.is_empty():
		return _finding(&"inspect", "Choose Inspect to check the motor for visible damage.")
	if id == MachineCodeVisuals.AS_CABLE and values.get("connection_status") == null:
		return _finding(&"inspect", "Choose Inspect to check whether the AS cable is plugged in.")
	if needs.has("electrical_condition") or id in NexgenCycle.CONTACTS or id == &"table.switch_ts1" or id == &"nexgen.cpu_pcb" or id == &"distributor.motor" or id == MachineCodeVisuals.AS_CABLE or String(id).begins_with("wiring."):
		return _finding(&"measure", "Choose Measure to check for a short or an open circuit.")
	return _finding(&"inspect", "Choose Inspect to check alignment and movement.")


static func _feedback(last: Dictionary, id: StringName, action: StringName) -> String:
	var previous := StringName(last.component_id)
	var name := label(previous)
	var reading: Dictionary = last.observed
	if last.interaction == "measure" and reading.get("electrical_condition") == "ok":
		if previous == id and action == &"inspect":
			return "%s tested normal electrically. Check movement next." % name
		return "%s tested normal. Move on." % name
	if last.interaction == "inspect" and reading.get("mechanical_condition") == "ok" and reading.get("obstruction") == "none" and reading.get("connection_status") == "connected":
		if previous == id and action == &"measure":
			return "%s looks normal. Check the circuit next." % name
		return "%s looks normal. Move on." % name
	return ""
