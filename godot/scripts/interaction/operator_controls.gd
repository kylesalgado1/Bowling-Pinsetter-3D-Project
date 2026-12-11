class_name OperatorControls
extends Node
## The operator controls the player works with their hands (docs/EVENTS.md "Operator -> core"):
## operating one of these registered components sends its operator event, exactly as the Nexgen
## panel in the interface does, so the switch in the world and the panel are the same control.
##
## - nexgen.stop_run_switch: the STOP/RUN switch on top of the Nexgen Controller (GS-TS p.6-3,
##   p.6-4 Figure 6-1, p.6-6) -> stop_run_changed(run), toggled from the core's current position.
## - controls.mechanic_stop_switch: the rear mechanic's stop switch (GS-TS p.6-3)
##   -> mechanic_stop_switch_changed(on), toggled.
## - nexgen.reset_button: the RESET button on the Nexgen Controller (GS-TS p.6-4 Figure 6-1)
##   -> controller_reset. The core decides what a reset does; it never repairs a mechanical fault.
## The switch positions are read back from the core's safety flags, never kept here.
## Other controls (SET, MODE, the bowler's reset button, the manager's remote) have no operator
## event in the contract: operating them is refused with that reason.

signal operated(component_id: StringName, event: StringName)
signal refused(component_id: StringName, reason: String)

const GROUP: StringName = &"operator_controls"
const STOP_RUN: StringName = &"nexgen.stop_run_switch"
const MECHANIC_STOP: StringName = &"controls.mechanic_stop_switch"
const RESET: StringName = &"nexgen.reset_button"


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> OperatorControls:
	return tree.get_first_node_in_group(GROUP) as OperatorControls


## The controls this service can operate.
static func operable() -> Array[StringName]:
	return [STOP_RUN, MECHANIC_STOP, RESET]


static func is_operable(component_id: StringName) -> bool:
	return operable().has(component_id)


## True while the STOP/RUN switch is at RUN (from the core).
func stop_run_at_run() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and not bool(lane.safety_flags().get("stop_run_at_stop", false))


## True while the rear mechanic's stop switch is on (from the core).
func mechanic_stop_switch_on() -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and not bool(lane.safety_flags().get("mechanic_stop_switch_off", false))


## Operates a control: "" when its event was sent, else why not.
func operate(component_id: StringName) -> String:
	if LaneController.find(get_tree()) == null:
		return _refuse(component_id, "no lane is running")
	match component_id:
		STOP_RUN:
			set_stop_run(not stop_run_at_run())
		MECHANIC_STOP:
			set_mechanic_stop_switch(not mechanic_stop_switch_on())
		RESET:
			EventBus.controller_reset.emit()
			operated.emit(component_id, &"controller_reset")
		_:
			if ComponentRegistry.has_component(component_id) and str(ComponentRegistry.entry(component_id).get("kind", "")) == "control":
				return _refuse(component_id, "%s has no operator event in the simulator (docs/EVENTS.md)" % ComponentRegistry.display_name(component_id))
			return _refuse(component_id, "not an operator control")
	return ""


func set_stop_run(run: bool) -> void:
	EventBus.stop_run_changed.emit(run)
	operated.emit(STOP_RUN, &"stop_run_changed")


func set_mechanic_stop_switch(on: bool) -> void:
	EventBus.mechanic_stop_switch_changed.emit(on)
	operated.emit(MECHANIC_STOP, &"mechanic_stop_switch_changed")


func _refuse(component_id: StringName, reason: String) -> String:
	refused.emit(component_id, reason)
	return reason
