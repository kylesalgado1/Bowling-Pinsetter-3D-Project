class_name OperatorControls
extends Node
## The operator controls the player works with their hands (docs/EVENTS.md "Operator -> core"):
## operating one of these registered components sends its operator event, exactly as the Nexgen
## panel in the interface does, so the switch in the world and the panel are the same control.
##
## The playable lane's Nexgen box (GS-TS p.6-3, p.6-4 Figure 6-1, p.6-6):
## - nexgen.stop_run_switch: the STOP/RUN switch -> stop_run_changed(run), toggled from the core's
##   current position.
## - controls.mechanic_stop_switch: the rear mechanic's stop switch -> mechanic_stop_switch_changed.
## - controls.rear_set_switch: same SET request from the rear box (OSM p.2-7).
## - SET restores the last pin combination. RESET requests ten or acknowledges
##   a stopped display. With both switches on, either key can request a restart.
## The right-hand keys on the pair's Nexgen box (the GS-X lane pair, docs/adr/0005; Figure 6-1 shows a STOP/RUN
## switch per lane of the pair): its STOP/RUN switch and RESET, registered as instance ids
## (ComponentRegistry.instance_id(..., 2)), send the same events to the partner lane through
## EventBus.lane_input. Turning both lanes off for 5 s and on again (the BA clear, Kyle,
## field_experience) is done on these two switches in the world.
## The GS-X Safety Power Controller of the pair (bb_om_47_902005_gbr p.15-17, docs/adr/0006):
## - safety_controller.main_power_switch: a rotary switch, turned -> main_power_switch_changed(on),
##   toggled from the core's position. Locking it off is a separate action (set_lockout ->
##   main_power_lockout_changed): an approved lockout device on the switch (p.35, p.38 step 1).
## - safety_controller.emergency_stop_button: pushed in / twisted out -> emergency_stop_changed.
## - safety_controller.restart_button (blue) -> safety_restart_pressed.
## - safety_controller.photosensor_restart_button -> photosensor_restart_pressed.
## A press the controller does not allow does nothing in the core; operate() returns the
## controller's refusal (SafetyPowerController.last_refusal) so the HUD can show why.
## The switch positions are read back from the core, never kept here.
## Other controls (MODE, the bowler's reset button, the manager's remote) have no operator
## event in the contract: operating them is refused with that reason.

signal operated(component_id: StringName, event: StringName)
signal refused(component_id: StringName, reason: String)

const GROUP: StringName = &"operator_controls"
const STOP_RUN: StringName = &"nexgen.stop_run_switch"
const MECHANIC_STOP: StringName = &"controls.mechanic_stop_switch"
const REAR_SET: StringName = &"controls.rear_set_switch"
const SET_PINS: StringName = &"nexgen.set_button"
const RESET: StringName = &"nexgen.reset_button"
const MAIN_POWER: StringName = &"safety_controller.main_power_switch"
const EMERGENCY_STOP: StringName = &"safety_controller.emergency_stop_button"
const SAFETY_RESTART: StringName = &"safety_controller.restart_button"
const PHOTOSENSOR_RESTART: StringName = &"safety_controller.photosensor_restart_button"
## The partner lane's number in CenterBuilding (LaneController.LANE_NUMBERS[PARTNER]).
const PARTNER_LANE_NUMBER: int = 2
## The partner's controls as scene instance ids.
const PARTNER_STOP_RUN: StringName = &"nexgen.stop_run_switch@2"
const PARTNER_RESET: StringName = &"nexgen.reset_button@2"
## The lockout action (ActionMenu; not an interaction type of the core: it is an operator event).
const LOCKOUT_ACTION: StringName = &"lockout"


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> OperatorControls:
	return tree.get_first_node_in_group(GROUP) as OperatorControls


## The controls this service can operate.
static func operable() -> Array[StringName]:
	var ids: Array[StringName] = [MAIN_POWER, EMERGENCY_STOP, SAFETY_RESTART, PHOTOSENSOR_RESTART]
	for number: int in range(1, 5):
		for id: StringName in [STOP_RUN, MECHANIC_STOP, RESET, SET_PINS, REAR_SET]:
			ids.append(id if number == 1 else ComponentRegistry.instance_id(id, number))
	for id: StringName in safety_controls():
		ids.append(ComponentRegistry.instance_id(id, 3))
	return ids


static func is_operable(component_id: StringName) -> bool:
	return operable().has(component_id)


## The controls the Nexgen panel in the interface also operates (STOP/RUN, the rear mechanic's stop
## switch, SET and RESET of the playable lane), so their world switches are not limited by arm's reach
## (InteractionSystem). The partner lane's switches and the Safety Power Controller have no panel
## control: they are operated by hand, within arm's reach.
static func remote_operable() -> Array[StringName]:
	return [STOP_RUN, MECHANIC_STOP, SET_PINS, RESET]


static func is_remote_operable(component_id: StringName) -> bool:
	return remote_operable().has(component_id)


## The controls of the Safety Power Controller.
static func safety_controls() -> Array[StringName]:
	return [MAIN_POWER, EMERGENCY_STOP, SAFETY_RESTART, PHOTOSENSOR_RESTART]


## True while the STOP/RUN switch is at RUN (from the core).
func stop_run_at_run() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and not bool(lane.safety_flags().get("stop_run_at_stop", false))


## True while the partner lane's STOP/RUN switch is at RUN (from the core).
func partner_stop_run_at_run() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and not bool(lane.partner_safety_flags().get("stop_run_at_stop", false))


## True while the rear mechanic's stop switch is on (from the core).
func mechanic_stop_switch_on() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and not bool(lane.safety_flags().get("mechanic_stop_switch_off", false))


## The Safety Power Controller as the core has it ({} without a lane).
func safety_controller() -> Dictionary:
	var lane: LaneController = LaneController.find(get_tree())
	return lane.safety_controller_state() if lane != null else {}


## Operates a control: "" when its event was sent and accepted, else why not (for the Safety Power
## Controller, the controller's own refusal after the event).
func operate(component_id: StringName) -> String:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return _refuse(component_id, "no lane is running")
	var number := maxi(1, ComponentRegistry.instance_lane(component_id))
	var key := ComponentRegistry.base_id(component_id)
	if key == REAR_SET:
		key = SET_PINS
	# Keep the controller's display acknowledgement separate from a
	# physical full rack. Never feed a healthy machine a blanking event.
	var rack_key := key in [SET_PINS, RESET] and is_operable(component_id)
	var restart := rack_key and lane.can_request_restart(number)
	if rack_key and (key == SET_PINS or restart or lane.accepts_rack_request(number)):
		var floor_view := get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
		if floor_view == null:
			return _refuse(component_id, "No pin deck is connected.")
		if restart:
			if not lane.request_restart(number):
				# The controller accepted the key and reported a fault again.
				# Do not command a rack on a machine that just stopped.
				if lane.is_case_open(number) and not lane.displayed_code(number).is_empty():
					operated.emit(component_id, &"stop_run_changed")
					return ""
				return _refuse(component_id, lane.set_blocker(number))
			# A successful restart can already be returning a held table,
			# finishing a drop or resuming a delivery. Leave that motion in charge.
			if floor_view.delivery_in_progress(number) or not floor_view.cycles[number - 1].is_ready(true):
				operated.emit(component_id, &"stop_run_changed")
				return ""
		var blocked := floor_view.request_set(number, key == RESET, restart)
		if not blocked.is_empty():
			return _refuse(component_id, blocked)
		operated.emit(component_id, &"reset_pins" if key == RESET else &"set_pattern")
		return ""
	if number >= 2 and is_operable(component_id):
		return _operate_instance(lane, number, component_id)
	match component_id:
		STOP_RUN:
			set_stop_run(not stop_run_at_run())
		MECHANIC_STOP:
			set_mechanic_stop_switch(not mechanic_stop_switch_on())
		RESET:
			EventBus.controller_reset.emit()
			operated.emit(component_id, &"controller_reset")
		MAIN_POWER:
			return set_main_power(not bool(safety_controller().get("main_power_on", true)))
		EMERGENCY_STOP:
			return set_emergency_stop(not bool(safety_controller().get("estop_pressed", false)))
		SAFETY_RESTART:
			EventBus.safety_restart_pressed.emit()
			return _after_controller(component_id, &"safety_restart_pressed")
		PHOTOSENSOR_RESTART:
			EventBus.photosensor_restart_pressed.emit()
			return _after_controller(component_id, &"photosensor_restart_pressed")
		_:
			if ComponentRegistry.has_component(component_id) and str(ComponentRegistry.entry(component_id).get("kind", "")) == "control":
				return _refuse(component_id, "%s has no operator event in the simulator (docs/EVENTS.md)" % ComponentRegistry.display_name(component_id))
			return _refuse(component_id, "not an operator control")
	return ""


func _operate_instance(controller: LaneController, number: int, id: StringName) -> String:
	var sim := controller.machine(number)
	var power := controller.machine_pair(number).power
	var event: StringName
	var payload: Dictionary = {}
	match ComponentRegistry.base_id(id):
		STOP_RUN:
			event = &"stop_run_changed"
			payload = {"run": sim.safety.stop_run_at_stop}
		MECHANIC_STOP:
			event = &"mechanic_stop_switch_changed"
			payload = {"on": sim.safety.mechanic_stop_switch_off}
		RESET:
			event = &"controller_reset"
		MAIN_POWER:
			event = &"main_power_switch_changed"
			payload = {"on": not power.main_power_on}
		EMERGENCY_STOP:
			event = &"emergency_stop_changed"
			payload = {"pressed": not power.estop_pressed}
		SAFETY_RESTART:
			event = &"safety_restart_pressed"
		PHOTOSENSOR_RESTART:
			event = &"photosensor_restart_pressed"
		_:
			return _refuse(id, "Unknown operator control")
	controller.machine_input(number, event, payload)
	if safety_controls().has(ComponentRegistry.base_id(id)) and not power.last_refusal.is_empty():
		return _refuse(id, power.last_refusal)
	operated.emit(id, event)
	return ""


func set_stop_run(run: bool) -> void:
	EventBus.stop_run_changed.emit(run)
	operated.emit(STOP_RUN, &"stop_run_changed")


func set_partner_stop_run(run: bool) -> void:
	EventBus.lane_input.emit(LaneController.PARTNER, &"stop_run_changed", {"run": run})
	operated.emit(PARTNER_STOP_RUN, &"stop_run_changed")


func set_mechanic_stop_switch(on: bool) -> void:
	EventBus.mechanic_stop_switch_changed.emit(on)
	operated.emit(MECHANIC_STOP, &"mechanic_stop_switch_changed")


## Turns the main power switch (p.16 item 8). "" or the controller's refusal (locked off).
func set_main_power(on: bool) -> String:
	EventBus.main_power_switch_changed.emit(on)
	return _after_controller(MAIN_POWER, &"main_power_switch_changed")


## Pushes the e-stop in (true) or twists it out (false) (p.15 item 3, p.17).
func set_emergency_stop(pressed: bool) -> String:
	EventBus.emergency_stop_changed.emit(pressed)
	return _after_controller(EMERGENCY_STOP, &"emergency_stop_changed")


## Puts the lockout device on the main power switch or takes it off (p.35, p.38 step 1). ""
## or the controller's refusal (the switch must be off to lock it).
func set_lockout(locked: bool) -> String:
	if LaneController.find(get_tree()) == null:
		return _refuse(MAIN_POWER, "no lane is running")
	EventBus.main_power_lockout_changed.emit(locked)
	return _after_controller(MAIN_POWER, &"main_power_lockout_changed")


## The lockout action: on when the switch is not locked, off when it is.
func toggle_lockout(id: StringName = MAIN_POWER) -> String:
	if id == &"safety_controller.main_power_switch@3":
		var controller := LaneController.find(get_tree())
		var power := controller.second_pair.power
		controller.machine_input(3, &"main_power_lockout_changed", {"locked": not power.locked_out})
		if not power.last_refusal.is_empty():
			return _refuse(id, power.last_refusal)
		operated.emit(id, &"main_power_lockout_changed")
		return ""
	return set_lockout(not bool(safety_controller().get("locked_out", false)))


func _after_controller(component_id: StringName, event: StringName) -> String:
	var lane: LaneController = LaneController.find(get_tree())
	var refusal: String = lane.safety_controller_refusal() if lane != null else ""
	if not refusal.is_empty():
		return _refuse(component_id, refusal)
	operated.emit(component_id, event)
	return ""


func _refuse(component_id: StringName, reason: String) -> String:
	refused.emit(component_id, reason)
	return reason
