class_name SafetyState
extends RefCounted
## Isolation and diagnostic-mode flags of one pinsetter.
##
## GS-TS-47-902739-000 p.6-3, clearing procedure step 1: stop the pinsetter from the rear by
## turning off the rear mechanic's stop switch, or from the front by setting the STOP/RUN switch
## on top of the Nexgen Controller to STOP. Either one isolates the pinsetter (the manual gives
## them as alternatives, see docs/VERIFICATION_LOG.md "SOP").
## Both flags start false: the machine starts running (rear switch on, STOP/RUN at RUN).

signal safety_changed(flag: StringName, value: bool)

const FLAG_MECHANIC_STOP_SWITCH_OFF: StringName = &"mechanic_stop_switch_off"
const FLAG_STOP_RUN_AT_STOP: StringName = &"stop_run_at_stop"
## The flags a predicate may reference with {"safety_flag": ..., "value": ...}.
const FLAGS: Array[StringName] = [FLAG_MECHANIC_STOP_SWITCH_OFF, FLAG_STOP_RUN_AT_STOP]

var mechanic_stop_switch_off: bool = false
var stop_run_at_stop: bool = false
## Machine Cycling diagnostics active (p.6-9). Entering it is TODO(UNVERIFIED): the Nexgen section.
var diagnostic_mode: bool = false
## Setup option "Enable 50 Err" = Y (p.6-9): codes 50-59 only stop the pinsetter with it set.
var enable_50_err: bool = false


static func is_flag(flag: StringName) -> bool:
	return FLAGS.has(flag)


## p.6-3 step 1: either the rear stop switch off or STOP/RUN at STOP isolates the pinsetter,
## unless the pinsetter is cycling in Machine Cycling diagnostics (p.6-9): it moves, so it is not
## stopped even with a stop flag set (gameplay_assumption; entering diagnostics is
## TODO(UNVERIFIED)). Gates every interaction inside the machine (RepairValidator).
## The assistant context's "isolated" uses this value too (AssistanceFilter, backend models).
func is_isolated() -> bool:
	return flag_isolated() and not diagnostic_mode


## Either stop flag set, ignoring diagnostics.
func flag_isolated() -> bool:
	return mechanic_stop_switch_off or stop_run_at_stop


## Value of a predicate safety flag. Unknown flags are a data error: false + push_error.
func get_flag(flag: StringName) -> bool:
	match flag:
		FLAG_MECHANIC_STOP_SWITCH_OFF:
			return mechanic_stop_switch_off
		FLAG_STOP_RUN_AT_STOP:
			return stop_run_at_stop
	push_error("SafetyState: unknown safety flag '%s'" % flag)
	return false


## Sets one isolation flag. Returns false for an unknown flag. Emits only on a real change.
func set_flag(flag: StringName, value: bool) -> bool:
	match flag:
		FLAG_MECHANIC_STOP_SWITCH_OFF:
			if mechanic_stop_switch_off != value:
				mechanic_stop_switch_off = value
				safety_changed.emit(flag, value)
			return true
		FLAG_STOP_RUN_AT_STOP:
			if stop_run_at_stop != value:
				stop_run_at_stop = value
				safety_changed.emit(flag, value)
			return true
	push_error("SafetyState: unknown safety flag '%s'" % flag)
	return false


## Machine Cycling diagnostics and its "Enable 50 Err" setup option (p.6-9).
func set_diagnostics(active: bool, enable_50: bool) -> void:
	if diagnostic_mode != active:
		diagnostic_mode = active
		safety_changed.emit(&"diagnostic_mode", active)
	if enable_50_err != enable_50:
		enable_50_err = enable_50
		safety_changed.emit(&"enable_50_err", enable_50)


func snapshot() -> Dictionary:
	return {
		"diagnostic_mode": diagnostic_mode,
		"enable_50_err": enable_50_err,
		"isolated": is_isolated(),
		"mechanic_stop_switch_off": mechanic_stop_switch_off,
		"stop_run_at_stop": stop_run_at_stop,
	}
