extends RefCounted
## Input replay restores the controller. Preserve just the linkage it was
## commanding, including the largest travel already seen on the way out.
## Never replay a delivery, place another rack or draw another fault here.

const SWEEP := NexgenCycle.SWEEP
const DROP := &"lower_guard"
const LIFT := &"raise_waiting"


static func capture(view: PinsetterView) -> Dictionary:
	if view == null:
		return {}
	var driver := view.driver
	var fault := driver.drive_fault.duplicate()
	if not fault.is_empty():
		fault.component = String(fault.component)
		fault.kind = String(fault.kind)
	var stroke: Dictionary = {}
	var active := driver.active_motions()
	for index: int in active.size():
		var entry: Dictionary = active[index]
		var part := StringName(entry.component_id)
		var action := StringName(entry.action)
		if entry.hold or not NexgenCycle.measured_stroke(part, action):
			continue
		var state := LaneController.find(view.get_tree()).machine(view.number).cycle.snapshot()
		# A trapped board has its own restore path. The guard probe must
		# find the actual blocker after the ball inventory has been reloaded.
		if action == DROP and (state.guard_resisted or view.stuck_object(SWEEP) != null):
			continue
		var motion: Dictionary = driver._active[index]
		var base := driver.clips_of_motion(part, action)
		var extra: Array[String] = []
		for clip: String in motion.clips:
			if not base.has(clip) and not motion.timing.has(clip):
				extra.append(clip)
		stroke = {
			"component_id": entry.component_id, "action": entry.action,
			"from": motion.from, "time": entry.time, "to": entry.to,
			"paused": driver.paused, "guard_down": state.guard_down,
			"extra_clips": extra,
			"timing": motion.timing.duplicate(true), "readings": motion.readings.duplicate(),
			"stalled_s": motion.stalled_s, "rpm": driver.shaft.rpm,
			"last_contacts": motion.get("last_contacts", -1),
			"off_spot": motion.get("off_spot", false), "backing": motion.get("backing", false),
			"reverse_s": motion.get("reverse_s", 0.0),
		}
		if motion.action == &"lower_to_set":
			stroke.limited = motion.has("limited_clips")
		if motion.has("fall_speed"):
			stroke.fall_speed = motion.fall_speed
		break
	var data := {"drive_fault": fault, "stroke": stroke}
	var table := driver.table_condition.capture()
	var sweep := driver.sweep_condition.capture()
	var distributor := driver.distributor_condition.capture()
	if not table.is_empty() or not sweep.is_empty() or not distributor.is_empty():
		data.conditions = {"table": table, "sweep": sweep, "distributor": distributor}
	elif fault.is_empty() and stroke.is_empty():
		return {}
	return data


static func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and value >= low and value <= high


static func _valid_fault(fault: Dictionary) -> bool:
	return fault.is_empty() or (fault.size() == 4 and fault.get("component") in [NexgenCycle.TABLE, SWEEP]
		and fault.get("kind") in ["jam", "power_loss"] and fault.get("active") is bool
		and _number(fault.get("phase"), 50, 950) and int(fault.phase) == fault.phase)


## Only per-spot hardware can supplement a measured stroke. A save
## cannot redirect the recovered motion to an unrelated clip on the rig.
static func _valid_clips(stroke: Dictionary) -> bool:
	if not stroke.get("extra_clips") is Array or not stroke.get("timing") is Dictionary:
		return false
	var allowed: Dictionary = {}
	var tongs: Dictionary = {}
	for spot: int in range(1, 11):
		if stroke.action == "lower_to_detect":
			allowed["table_pin_detector_plate_%02d__lift_on_pin" % spot] = true
			allowed["table_pinholder_switch_finger_%02d__push_by_plate" % spot] = true
		if stroke.action in ["lower_to_detect", "respot", "lower_to_set"]:
			tongs["table_spotting_tong_%02d__close" % spot] = true
	for clip: Variant in stroke.extra_clips:
		if not clip is String or not allowed.erase(clip):
			return false
	for clip: Variant in stroke.timing:
		if not tongs.has(clip) or not stroke.timing[clip] is Dictionary:
			return false
		var timing: Dictionary = stroke.timing[clip]
		if not _number(timing.get("offset"), 0, stroke.to) or not timing.get("reverse", false) is bool:
			return false
		if timing.has("span") and (not _number(timing.span, 0.001, stroke.to) or timing.offset + timing.span > stroke.to):
			return false
		if timing.size() != 1 + int(timing.has("reverse")) + int(timing.has("span")):
			return false
	return true


static func valid(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	if data.is_empty():
		return true
	if data.has("conditions"):
		var states: Variant = data.conditions
		if not states is Dictionary or states.size() != 3 or not MotionDriver.Condition.valid(states.get("distributor"), false, true):
			return false
		if not MotionDriver.Condition.valid(states.get("table"), false) or not MotionDriver.Condition.valid(states.get("sweep"), true):
			return false
	if data.size() != 2 + int(data.has("conditions")) or not data.get("drive_fault") is Dictionary or not data.get("stroke") is Dictionary:
		return false
	if not _valid_fault(data.drive_fault):
		return false
	var stroke: Dictionary = data.stroke
	if stroke.is_empty():
		return true
	if not stroke.get("off_spot") is bool or not stroke.get("backing") is bool or not _number(stroke.get("reverse_s"), 0, 1.5):
		return false
	if stroke.has("fall_speed") and (stroke.get("action") != DROP or not _number(stroke.fall_speed, 0, 8)):
		return false
	if stroke.has("limited") and (stroke.get("action") != "lower_to_set" or not stroke.limited is bool):
		return false
	if stroke.size() != 16 + int(stroke.has("fall_speed")) + int(stroke.has("limited")) or not stroke.get("paused") is bool or not stroke.get("guard_down") is bool:
		return false
	if not stroke.get("component_id") is String or not stroke.get("action") is String:
		return false
	if not NexgenCycle.measured_stroke(stroke.component_id, stroke.action):
		return false
	# All imported strokes finish within three seconds. Reverse travel
	# is used when a detection stroke backs out of an out-of-range stop.
	if not _number(stroke.get("from"), 0, 3) or not _number(stroke.get("to"), 0, 3):
		return false
	if not _number(stroke.get("time"), minf(stroke.from, stroke.to), maxf(stroke.from, stroke.to)):
		return false
	# The shaft uses at least 0.2 s per revolution with a 2.5% unloaded reserve.
	if not _number(stroke.get("stalled_s"), 0, MotionDriver.STALL_DWELL_S) or not _number(stroke.get("rpm"), 0, 310):
		return false
	if not _number(stroke.get("last_contacts"), -1, 511) or int(stroke.last_contacts) != stroke.last_contacts:
		return false
	if not stroke.get("readings") is Dictionary or stroke.readings.size() != 2:
		return false
	var readings: Dictionary = stroke.readings
	if not _number(readings.get("excursion"), 0, 2000) or not _number(readings.get("endpoint"), 0, readings.excursion):
		return false
	return int(readings.excursion) == readings.excursion and int(readings.endpoint) == readings.endpoint and _valid_clips(stroke)


## Called after lane_reset. The controller still owns STOP, isolation and
## the restart check. Sampling the pose here must not complete a motion.
static func restore(view: PinsetterView, data: Dictionary) -> void:
	if view == null or not valid(data):
		return
	var driver := view.driver
	if driver.model_duty:
		if data.has("conditions"):
			driver.table_condition.restore(data.conditions.table)
			driver.sweep_condition.restore(data.conditions.sweep)
			driver.distributor_condition.restore(data.conditions.distributor)
		else:
			driver.table_condition.apply_profile(driver.drive_wear.call())
			driver.sweep_condition.apply_profile(driver.drive_wear.call())
	if data.is_empty():
		return
	var fault: Dictionary = data.drive_fault
	if not fault.is_empty():
		driver.drive_fault = {"component": StringName(fault.component), "kind": StringName(fault.kind),
			"phase": int(fault.phase), "active": fault.active}
	var stroke: Dictionary = data.stroke
	if stroke.is_empty():
		return
	var part := StringName(stroke.component_id)
	var action := StringName(stroke.action)
	driver.paused = driver.paused or stroke.paused
	if stroke.guard_down:
		# The original command owns the lift. Do not also run the generic
		# parked-guard recovery when the controller gets back to RUN.
		view.code_visuals._reset_guard()
		var guard := driver.clips_of_motion(SWEEP, DROP)
		driver._sample(guard, driver.duration_of(guard))
	var extra := PackedStringArray(stroke.extra_clips)
	if not driver.play(part, action, extra, stroke.from, stroke.to, false, true, stroke.timing):
		return
	var motion: Dictionary = driver._active.back()
	if action == DROP and LaneController.find(view.get_tree()).case_code(view.number) == "75":
		motion.gravity = true
	motion.time = float(stroke.time)
	if stroke.has("fall_speed"):
		motion.fall_speed = float(stroke.fall_speed)
	motion.stalled_s = float(stroke.stalled_s)
	motion.last_contacts = int(stroke.last_contacts)
	motion.readings = {"excursion": int(stroke.readings.excursion), "endpoint": int(stroke.readings.endpoint)}
	motion.off_spot = stroke.off_spot
	motion.backing = stroke.backing
	motion.reverse_s = float(stroke.reverse_s)
	if stroke.has("limited"):
		if stroke.limited:
			driver.latch_short_stroke(motion)
		else:
			motion.erase("limited_clips")
			motion.erase("short_span")
	driver.sample_stroke(motion, motion.time)
	if part == NexgenCycle.TABLE:
		var phase := clampi(roundi(1000.0 * (motion.time - motion.from) / maxf(0.0001, motion.to - motion.from)), 0, 1000)
		view.stroke_probe.rotate_cam(phase, action == &"lower_to_detect")
	if not driver.paused and stroke.rpm > 0 and action in MotionDriver.DRIVEN_ACTIONS:
		var shaft := driver.shaft
		shaft.engage(action == &"sweep_once", absf(motion.to - motion.from), driver.effective_wear(action == &"sweep_once"))
		shaft._omega = minf(shaft._rated, stroke.rpm * TAU / 60.0)
		shaft.rpm = shaft._omega * 60.0 / TAU
	var floor_view := view.get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	if floor_view != null:
		_recover(floor_view.cycles[view.number - 1], part, action, stroke.guard_down or action == DROP)
	driver.pose_applied.emit()


## Reserve the lane until this stroke and any outstanding guard return
## finish. The cycle's generation check discards the wait on a new reset.
static func _recover(cycle: PinsetterCycle, part: StringName, action: StringName, guard_down: bool) -> void:
	var generation := cycle._generation
	cycle.running = true
	cycle._cycle_guard = guard_down
	cycle.view.manual_cycle = true
	if not await cycle._wait_motion(part, action, generation):
		return
	var driver := cycle.view.driver
	if guard_down and action != LIFT:
		var start := driver.duration_of(driver.clips_of_motion(SWEEP, DROP))
		if driver.play(SWEEP, LIFT, PackedStringArray(), start):
			if not await cycle._wait_motion(SWEEP, LIFT, generation):
				return
	cycle.release_command()
