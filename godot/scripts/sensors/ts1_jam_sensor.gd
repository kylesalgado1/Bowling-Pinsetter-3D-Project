class_name Ts1JamSensor
extends RefCounted
## Jam switch TS1 as the scene sees it (docs/EVENTS.md switch_changed).
##
## The switch is worked by the table roller through a spring tensioned actuator arm (OSM p.2-13,
## GS-TS p.6-12 J1). Track 2 records where the arm makes the switch: the arm's lift along its
## slide reaching makes_switch_at_m (the pivot record of table.ts1_actuator_arm; travel and
## contact point are gameplay_assumption). The switch is read from that lift, never from collider
## overlap (assets/README.md: the switch's trimesh holds the springs, which touch the arm at rest).
##
## A reported actuation latches in the core's SensorModel until the scene reports it again, so
## the sensor reports every change, including the switch opening after a repair (or J1 is derived
## again on the restart, test_j1_end_to_end.gd). It never reports a short: a shorted switch or
## wiring reads made in the core (precedence a) while the arm reports open, which is correct.

const SWITCH_ID: StringName = &"table.switch_ts1"
const ARM_ID: StringName = &"table.ts1_actuator_arm"
## Numerical tolerance on the lift (metres).
const EPSILON_M: float = 0.0001

var arm: Node3D = null
var arm_rest_y: float = 0.0
## Lift (metres, along the arm's slide, Blender +Z = Godot +Y) at which the switch is made.
var makes_switch_at_m: float = 0.00903
## "open" / "closed" as last reported to the core ("" = never reported: the core's default, open).
var last_reported: String = ""
## Service machines submit readings to their own lane controller.
var report: Callable


func setup(arm_node: Node3D, rest_y: float, pivot_record: Dictionary) -> void:
	arm = arm_node
	arm_rest_y = rest_y
	var threshold: Variant = pivot_record.get("makes_switch_at_m")
	if threshold is float or threshold is int:
		makes_switch_at_m = float(threshold)
	else:
		push_error("Ts1JamSensor: the arm's pivot record has no makes_switch_at_m; using %f" % makes_switch_at_m)


## The arm's lift above its rest height in metres.
func lift() -> float:
	if arm == null:
		return 0.0
	return arm.position.y - arm_rest_y


func is_made() -> bool:
	return lift() >= makes_switch_at_m - EPSILON_M


## Reports the switch when its physical state differs from what the core last heard.
func update() -> void:
	if arm == null:
		return
	var reading: String = "closed" if is_made() else "open"
	var known: String = last_reported if not last_reported.is_empty() else "open"
	if reading == known:
		return
	last_reported = reading
	if report.is_valid():
		report.call(SWITCH_ID, reading == "closed")
	else:
		EventBus.switch_changed.emit(SWITCH_ID, reading == "closed")
