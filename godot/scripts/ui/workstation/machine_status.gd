class_name MachineStatus
extends RefCounted
## The one rule that turns what a machine shows into one of the workstation's six statuses.
## It reads visible facts only. Nothing here knows a hidden fault, and no status changes a machine.

const STOPPED: Array[StringName] = [
	&"stopped_fault", &"stopped_by_operator", &"clearing", &"powered_off", &"power_failure",
	&"invalid_0", &"invalid_1", &"invalid_2", &"invalid_3", &"invalid_4", &"invalid_5",
]
const DIAGNOSTIC_STATE: StringName = &"machine_cycling_diagnostics"


## The visible facts of a machine.
static func facts(lane: LaneController, number: int, waiting_holders: int = 0) -> Dictionary:
	return {
		"state": lane.machine_state(number),
		"code": lane.displayed_code(number),
		"case_open": lane.is_case_open(number),
		"isolated": lane.is_isolated(number),
		"verification": lane.verification_status(number),
		"waiting_holders": waiting_holders,
	}


## The order matters: an isolated machine with an open case is somebody's repair, not a new fault.
static func of(shown: Dictionary) -> StringName:
	var state: StringName = shown["state"]
	var open: bool = shown["case_open"]
	if state == DIAGNOSTIC_STATE:
		return UiTheme.DIAGNOSTIC
	if open and (bool(shown["isolated"]) or state == &"powered_off"):
		return UiTheme.MAINTENANCE
	if state == &"powered_off":
		return UiTheme.OFFLINE
	if state == &"stopped_fault" or String(state).begins_with("invalid_"):
		return UiTheme.FAULT
	if open or shown["verification"] == DiagnosticEngine.STATUS_PENDING:
		return UiTheme.MAINTENANCE
	if STOPPED.has(state) or int(shown["waiting_holders"]) > 0:
		return UiTheme.WARNING
	return UiTheme.OPERATIONAL


## The most urgent of several statuses.
static func worst(all: Array[StringName]) -> StringName:
	for status: StringName in [UiTheme.FAULT, UiTheme.MAINTENANCE, UiTheme.WARNING, UiTheme.DIAGNOSTIC, UiTheme.OFFLINE]:
		if all.has(status):
			return status
	return UiTheme.OPERATIONAL
