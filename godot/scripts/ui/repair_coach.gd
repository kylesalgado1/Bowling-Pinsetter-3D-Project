extends RefCounted
## Choose a next step from the same visible evidence as the world markers.
## No scenario IDs or private component state are used, even on Beginner.

const Shelf := preload("res://scripts/mechanics/spare_shelf.gd")
const JamGuidance := preload("res://scripts/ui/jam_guidance.gd")
const Steps := preload("res://scripts/ui/repair_steps.gd")


## The parts to test at each motor while the drive stands still without supply.
const SUPPLY := {
	PinDeck.DISTRIBUTOR_MOTOR: [PinDeck.DISTRIBUTOR_MOTOR],
	NexgenCycle.SWEEP: [&"sweep.motor", &"wiring.sweep_motor"],
	NexgenCycle.TABLE: [&"table.motor"],
}


static func current(lane: LaneController, focus: int, targets: Array[Dictionary], hand: HandGrab) -> Dictionary:
	if Config.assistance_level == AssistanceFilter.LEVEL_EXPERT:
		return {}
	var carrying := hand.spare_id if hand != null else &""
	var best := {}
	for number: int in [focus, 1, 2, 3, 4]:
		if not lane.is_case_open(number) or best.get("number", 0) == number:
			continue
		if Config.assistance_level != AssistanceFilter.LEVEL_BEGINNER and lane.confirmed_root_cause(number).is_empty():
			continue
		var job := _job(lane, number, targets, carrying)
		if best.is_empty():
			best = job
		if carrying.is_empty() or job.part == carrying:
			return job
	return best


static func _job(lane: LaneController, number: int, targets: Array[Dictionary], carrying: StringName) -> Dictionary:
	var code := lane.case_code(number)
	var job := {"number": number, "code": code, "part": &"", "text": ""}
	var points: Array[Dictionary] = []
	for item: Dictionary in targets:
		if item.number == number or item.get("pair", 0) == number:
			points.append(item)
	var lead := "%s   ·   Lane %02d\n" % [code, number]
	# Prefer the operator-visible drive readout to a speculative switch
	# replacement. A physical obstruction still needs to be removed first.
	if Config.assistance_level == AssistanceFilter.LEVEL_BEGINNER and not points.any(func(item: Dictionary) -> bool: return item.body):
		var motor: StringName = &""
		if code == "EJ":
			motor = PinDeck.DISTRIBUTOR_MOTOR
		elif code in ["64", "74"]:
			motor = NexgenCycle.SWEEP
		elif code in ["60", "61", "62", "63", "70", "71", "72", "73", "J2"]:
			motor = NexgenCycle.TABLE
		if not motor.is_empty():
			var status := lane.drive_condition(number, motor)
			# The motor is already one of the marked inspection points.
			# Preserve the guided Inspect → Measure → Replace sequence.
			var guided: bool = status.get("status") == "No supply" and points.any(
				func(item: Dictionary) -> bool: return ComponentRegistry.base_id(item.id) in SUPPLY[motor])
			if status.get("faulted", false) and not guided:
				job.drive = motor
				job.inspection = true
				job.text = lead + "[%s] %s · %s. %s" % [MechanicUiText.key_name(&"toggle_sandbox"),
					String(motor).get_slice(".", 0).capitalize(), status.status, status.service]
				return job
	if points.is_empty():
		if lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING or code in ["EL", "EJ", "75", "P0", "J1", "J2"]:
			var restart := JamGuidance.restart(lane, 1 if number <= 2 else 3, number, MechanicUiText.key_name(&"operate_machine"))
			if not restart.is_empty():
				job.text = lead + ("Refit the rear guard if removed. " if code == "EJ" else "") + restart
				if code == "65":
					job.result = "G switch replaced. Restart to check it."
					job.restart = restart
		return job
	if Config.assistance_level == AssistanceFilter.LEVEL_BEGINNER:
		var interaction := InteractionSystem.find(lane.get_tree())
		if interaction != null:
			var step := Steps.next(lane, number, points, interaction.selected_id)
			if not step.is_empty():
				_guide(job, step, interaction, carrying)
				return job
	var point: Dictionary = points[0]
	job.inspection = not point.body
	var id := ComponentRegistry.base_id(point.id)
	var observations := {}
	if points.size() == 1 and not point.body:
		for inspection: Dictionary in lane.diagnosis(number).completed_inspections:
			if inspection.component_id == String(id):
				observations.merge(inspection.observed, true)
	var part := _replacement(lane, number, code, points, observations)
	var binding: bool = id == SharkDrive.SWITCH and observations.get("mechanical_condition") == "binding"
	if binding and carrying == id:
		part = id
	job.part = part
	if part.is_empty():
		var instruction := _first_step(code, point)
		var repair := _repair(observations) if point.confirmed else ""
		if not repair.is_empty():
			instruction = "%s [F] %s." % [_select(id, point.label), repair]
			if binding:
				instruction += " Optional replacement in bin " + Shelf.slot_name(id) + "."
		if not instruction.is_empty():
			job.text = lead + instruction
		return job
	var label := Shelf.part_name(part)
	var bin := Shelf.slot_name(part)
	if carrying == part:
		var aim := "B, C or D" if part == NexgenCycle.A else "the marked part"
		job.text = lead + "Carry %s to the machine. Press [E] on %s to install." % [label, aim]
	elif not carrying.is_empty():
		job.text = lead + "[E] Return this spare at any bin. Take %s from bin %s." % [label, bin]
	elif part in NexgenCycle.CONTACTS and not points[0].confirmed:
		job.text = lead + "[E] Select %s. [T/G] Choose the ohmmeter, then [F] measure. The spare is in bin %s." % [label, bin]
	else:
		job.text = lead + "Follow the teal marker to the mechanic room. [E] Take %s from bin %s, left of the workbench." % [label, bin]
	return job


## The repair for what the player observed at the part.
static func _repair(observed: Dictionary) -> String:
	if observed.get("connection_status") == "disconnected":
		return "Connect"
	if observed.get("electrical_condition") in ["shorted", "open_circuit"]:
		return "Replace"
	return "Adjust" if observed.get("mechanical_condition") in ["binding", "loose", "out_of_adjustment"] else ""


## A detector plate covers the switch and the solenoid of its holder.
static func _select(id: StringName, label: String) -> String:
	for family: String in ["table.pinholder_switch.", "table.pinholder_solenoid."]:
		if String(id).begins_with(family):
			return "[E] Select %s. [F] Mounted parts → %s." % [Steps.label(StringName("table.pin_detector_plate." + String(id).get_slice(".", 2))), label]
	return "[E] Select %s." % label


static func _guide(job: Dictionary, step: Dictionary, interaction: InteractionSystem, carrying: StringName) -> void:
	var id := ComponentRegistry.base_id(step.target)
	var selected: bool = interaction.selected_id == step.target
	var name := Steps.label(id)
	job.merge(step, true)
	job.inspection = id != MachineCodeVisuals.AS_CABLE
	var lead := "Next   ·   Lane %02d\n" % job.number
	if id == NexgenCycle.G:
		lead = "%s   ·   Lane %02d   ·   G switch\n" % [job.code, job.number]
	var bin := Shelf.slot_name(id)
	if step.action == &"replace" or (id == SharkDrive.SWITCH and carrying == id and step.action == &"adjust"):
		job.part = id
		if carrying == id:
			var aim := "B, C or D" if id == NexgenCycle.A else "the marked part"
			job.text = lead + "Press [E] on %s to install %s." % [aim, name]
		elif not carrying.is_empty():
			job.text = lead + "Return this spare with [E] at the shelf. Take %s from bin %s." % [name, bin]
		elif id == NexgenCycle.G:
			job.text = lead + ("[F] → Replace to fit a working switch here." if selected else "Select the G switch with [E], then [F] → Replace.")
		elif bin.is_empty():
			job.part = &""
			job.text = lead + ("" if selected else _select(id, name) + " ") + "[F] → Replace."
		else:
			job.text = lead + "[E] Take %s from bin %s left of the workbench, then [E] to install. Or use [F] → Replace." % [name, bin]
		return
	var select := "" if selected else _select(id, name) + " "
	if id == NexgenCycle.A and not selected:
		select = "[E] Select B, C or D. [F] Mounted parts → Switch A. "
	if id == NexgenCycle.SWEEP and not selected:
		select = "[E] Select the board, then [E] again for the assembly. "
	match step.action:
		&"measure":
			var meter := "" if interaction.current_tool == RepairValidator.TOOL_OHMMETER else "Equip ohmmeter → "
			job.text = lead + select + "[F] → " + meter + "Measure."
			if id == NexgenCycle.G:
				var aimed := interaction.hovered_id
				if not interaction.reach_refusal(step.target).is_empty():
					job.text = lead + "On the front catwalk, face the pins. Crouch [C] at the left side of the lane and look down beside the sweep release."
				elif not selected:
					if step.target in ActionMenu.fittings_for(aimed):
						var release := "" if interaction.selected_id == aimed else "[E] Select the sweep release. "
						job.text = lead + release + "[F] → Mounted parts → G switch."
					elif ComponentRegistry.base_id(aimed) == &"wiring.switch_g" and interaction.selected_id == aimed:
						job.text = lead + "Press [E] again on the wire to select the G switch."
					else:
						job.text = lead + "[E] Select the G switch bracket below the sweep release. If you select the release, use [F] → Mounted parts → G switch."
		&"inspect":
			job.text = lead + select + "[F] → Inspect."
		&"adjust":
			var why := "to realign it"
			if id == &"distributor.motor_belt":
				why = "to tighten the belt"
			elif id == SharkDrive.SWITCH or id == &"distributor.transport_drive":
				why = "to free it"
			job.text = lead + select + "[F] → Adjust %s." % why
			if id == SharkDrive.SWITCH:
				job.text += " Optional replacement in bin %s." % bin
		&"connect":
			job.text = lead + ("[E] Reconnect the plug or choose [F] → Connect on the cable." if id == MachineCodeVisuals.AS_CABLE else select + "[F] → Connect.")


static func _replacement(lane: LaneController, number: int, code: String, points: Array[Dictionary], observed: Dictionary) -> StringName:
	if code == "BA":
		var visuals := lane.machine_view(1 if number <= 2 else 3).code_visuals
		for item: Dictionary in points:
			if item.node == visuals.cable_break():
				return MachineCodeVisuals.AS_CABLE
		return &""
	if points.size() != 1 or points[0].body:
		return &""
	var part := ComponentRegistry.base_id(points[0].id)
	if not Shelf.STOCK.has(part):
		return &""
	# A numeric switch code names one contact. A TS1 or pin-count short
	# might be in several places. Only recommend the kit that tested bad.
	if part in NexgenCycle.CONTACTS:
		return part
	if observed.get("electrical_condition") in ["shorted", "open_circuit"] or observed.get("mechanical_condition") == "broken":
		return part
	return &""


static func _first_step(code: String, item: Dictionary) -> String:
	match code:
		"EJ":
			if not item.body:
				return "No visible jam. Select a marked drive with [E] and use [F] to inspect it. [I] Motor tests"
			if ComponentRegistry.base_id(item.id) == ElevatorDrive.SHOVEL:
				return "[E] Turn the flipped shovel back into place."
			return "At the rear, [E] remove the guard if needed. [E] Free the trapped object, then refit the guard."
		"EL":
			if item.body:
				return "[Space] Climb at the rear. [E] Pull each trapped pin by the white lever. [Q] Feed it near a sock chute."
			return "[E] Select the marked part. [F] Inspect the pin count switch or measure the wiring and CPU with the ohmmeter."
		"J1", "J2":
			if item.body:
				return "[E] Pull the marked object clear of the table. [E] Put it down away from the machine."
			return "[E] Select the marked part. [F] Inspect adjustments or use [T/G] for the ohmmeter, then [F] measure."
		"P0":
			return "[C] Crawl below the sweep. [E] Re-spot or remove the marked pin."
	if NexgenCycle.is_load(code):
		return "[E] Free the jammed pin. [Q] Feed it near a sock chute." if item.body else "Check for missing pins. [E] Pick up a loose pin, then [Q] near the sock chute."
	if NexgenCycle.is_detector_test(code):
		return "[C] Crawl under the table. [E] Select the marked plate. [F] Inspect, then adjust."
	if NexgenCycle.is_interruption(code):
		return "[E] twice on the sweep board selects the assembly. [F] Inspect, then adjust."
	return ""
