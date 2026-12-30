extends RefCounted
## A field station is bound to one actual selection. Authority is checked
## again at each operation. The menu never writes a display or a sensor.
const Circuit := LaneSimulation.ServiceCircuit
const Meter := preload("res://scripts/interaction/virtual_meter.gd")
const DRIVES := {&"table.motor":NexgenCycle.TABLE, &"sweep.motor":NexgenCycle.SWEEP,
	&"distributor.motor":&"distributor.motor"}
const MOUNT := {&"table.motor_brake":&"table.motor", &"table.motor_terminal_block":&"table.motor",
	&"sweep.motor_brake":&"sweep.motor", &"sweep.drive_belt":&"sweep.motor",
	&"distributor.motor_belt":&"distributor.motor"}
const HV := [&"nexgen.reversing_fuse", &"nexgen.hv_pcb"]
const CPU := [&"nexgen.cpu_fuse", &"nexgen.cpu_pcb"]
const NO_REACH := "Move within arm’s reach of the mounting."
var meter := Meter.new()
var lane: LaneController
var hands: InteractionSystem
var mount: StringName
var id: StringName
var number: int
var ccw := false
var first: int
var board := false
var circuit: Circuit
var motor: MotionDriver.Condition


static func target(part: StringName) -> StringName:
	var base := ComponentRegistry.base_id(part)
	if base in HV:
		return &"table.motor"
	if base in CPU:
		return Circuit.TONG
	if base == Circuit.DOOR_CABLE:
		return Circuit.DOOR
	if String(base).begins_with("wiring."):
		base = StringName(ComponentRegistry.entry(part).get("parent_id",""))
	var result: StringName = MOUNT.get(base, base)
	return result if result in Circuit.ids() else &""


func _init(interaction: InteractionSystem, selected: StringName) -> void:
	hands = interaction
	lane = LaneController.find(hands.get_tree())
	mount = selected
	var base := ComponentRegistry.base_id(mount)
	board = base in HV or base in CPU
	first = 3 if ComponentRegistry.instance_lane(mount) > 2 else 1
	var side := int(lane.route(mount).lane) if not board else 0
	select(first + side, target(mount), false)


func select(machine: int, part: StringName, reverse: bool) -> void:
	number = machine
	id = part
	ccw = reverse
	circuit = lane.machine(number).service
	motor = null
	if id in DRIVES and lane.machine(number).mode in [Config.MODE_SANDBOX, Config.MODE_CENTER_OPERATIONS]:
		motor = lane.machine_view(number).driver.condition_for(DRIVES[id])


func access() -> String:
	if hands.selected_id != mount or not ComponentRegistry.has_component(mount) or lane.machine(number).service != circuit:
		return "Select the part again."
	if board:
		var cover := NexgenCover.find(hands.get_tree(), number)
		if cover != null and cover.is_mounted():
			return "The Nexgen cover is still in place."
	if not hands.reach_refusal(mount).is_empty():
		return NO_REACH
	return ""


func isolation() -> String:
	var problem := access()
	if not problem.is_empty():
		return problem
	if id in [Circuit.P1, Circuit.AS_LEAD] and not lane.machine_pair(number).link.all_stopped():
		return "Set lanes %02d and %02d to STOP first." % [first, first + 1]
	if not lane.machine(number).safety.is_isolated():
		return "Set lane %02d to STOP before service." % number
	return ""


func connector_actions() -> Dictionary:
	var actions := {} if board else circuit.actions(id)
	if Circuit.is_coil(id):
		actions.new_fuse = "Replace " + Meter.fuse_name(id, number % 2 == 0, ccw)
	if motor != null:
		if not board:
			if id == &"table.motor" and not motor.table_supported:
				actions.erase("remove")
			if actions.has("remove"):
				actions.remove = "Remove motor"
			if actions.has("replace"):
				actions.replace = "Fit new motor"
				actions.refit = "Refit old motor"
			actions.feed = "Renew feed contacts"
		if id == &"table.motor":
			actions.link = "Replace " + Meter.fuse_name(id, number % 2 == 0, ccw)
	return actions


func lift() -> ElevatorDrive:
	if id == Circuit.EC and lane.machine(number).mode in [Config.MODE_SANDBOX, Config.MODE_CENTER_OPERATIONS]:
		return lane.machine_view(number).elevator
	return null


func faults() -> Dictionary:
	if lane.machine(number).mode != Config.MODE_SANDBOX:
		return {}
	var result := {} if board else circuit.faults(id)
	if lift() != null and lift().chain_tension > 0:
		result.break_chain = "Separated chains"
		result.slack_chain = "Slack chains"
	if motor != null:
		if not board:
			result.merge(motor.workshop_faults())
			result.feed_open = "Open feed contacts"
		if id == &"table.motor":
			result.link_open = "Open " + Meter.fuse_name(id, number % 2 == 0, ccw)
	if board and Circuit.is_coil(id):
		result.blow = "Open branch fuse"
	return result


func apply(action: String, exercise: bool = false) -> String:
	var problem := access() if exercise else isolation()
	if not problem.is_empty():
		return problem
	if exercise:
		if not faults().has(action):
			return "Select a Sandbox exercise."
	elif lift() != null and lift().chain_actions().has(action):
		lane.flush_clock()
		return lift().service_chain(action)
	elif not connector_actions().has(action) and (board or motor == null or not motor.workshop_actions().has(action)):
		return "Check the mounting and assembly first."
	lane.flush_clock()
	if exercise and action == "break_chain":
		lift().chain_wear = 1.0
	elif exercise and action == "slack_chain":
		lift().chain_tension = 1
	elif (not board and circuit.actions(id).has(action)) or Circuit.staging(action) or action == "new_fuse":
		lane.machine_input(number, Circuit.EVENT, {"id":String(id), "action":action})
		problem = lane.machine(number).last_event_error
	elif motor != null:
		match action:
			"feed", "feed_open":
				motor.contact_wear = 1.0 if exercise else 0.0
			"link", "link_open":
				if ccw:
					motor.fuse_ccw = 1.0 if exercise else 0.0
				else:
					motor.fuse_cw = 1.0 if exercise else 0.0
			_:
				problem = motor.workshop(action)
	if motor != null and motor.distributor:
		lane.machine_view(number).elevator.report_drive_state()
	return problem
