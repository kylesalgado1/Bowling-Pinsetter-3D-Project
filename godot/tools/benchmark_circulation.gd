extends Node
## Compare the same four mounted rigs in one headless process. Only the
## pose and material update is timed. No lane events or Jolt steps run
## in the measured interval.
const FRAMES := 4200 # one nominal revolution at 120 Hz
const WARMUP := 120
var lifts: Array[ElevatorDrive] = []
var models: Array[RefCounted] = []


func _ready() -> void:
	var hall := (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child(hall)
	await get_tree().physics_frame
	for number: int in range(1, 5):
		var lift := hall.lane.controller.machine_view(number).elevator
		if lift.physics == null or not lift.physics.has_method(&"link_points") or lift._shovels.size() != 14:
			push_error("Expected four native roller chains with 14 shovels")
			get_tree().quit(1)
			return
		lifts.append(lift)
		models.append(lift.physics)
	var errors := _compare_paths()
	if errors.x > 0.00001 or errors.y > 0.0001 or errors.z > 0.002:
		push_error("Shovel error (roller attachment, axis, legacy envelope) %s" % errors)
		get_tree().quit(1)
		return
	var report := {"native_us": [], "script_us": [], "attachment_error_m": errors.x,
		"axis_error": errors.y, "legacy_path_delta_m": errors.z}
	for native: bool in [true, false, false, true, false, true]:
		_choose(native)
		_sample(WARMUP)
		report["native_us" if native else "script_us"].append(_sample(FRAMES))
	print("GS_LIFT ", JSON.stringify(report))
	get_tree().quit()


func _choose(native: bool) -> void:
	for i: int in lifts.size():
		lifts[i].physics = models[i] if native else null


func _compare_paths() -> Vector3:
	var peak := Vector3.ZERO
	_choose(false)
	for i: int in lifts.size():
		var lift := lifts[i]
		# Include fractional advances through the tooth handoff.
		var link_count := lift._shovels.size() * lift._links_per_pitch
		for quarter: int in link_count * 4:
			var travel := lift._length * quarter / (link_count * 4)
			var rollers: PackedVector2Array = models[i].link_points(travel)
			if rollers.size() != link_count:
				return Vector3.INF
			for index: int in lift._shovels.size():
				var flight: Dictionary = lift._shovels[index]
				var script := lift._shovel_transform(flight, fposmod(flight.rest_s + travel, lift._length))
				var cpp: Transform3D = models[i].flight_pose(index, travel)
				var shaft := Vector2(-cpp.origin.z, cpp.origin.y)
				peak.x = maxf(peak.x, shaft.distance_to(rollers[index * lift._links_per_pitch]))
				peak.y = maxf(peak.y, script.basis.y.distance_to(cpp.basis.y))
				peak.z = maxf(peak.z, script.origin.distance_to(cpp.origin))
	return peak


func _sample(count: int) -> float:
	var started := Time.get_ticks_usec()
	for frame: int in count:
		for lift: ElevatorDrive in lifts:
			lift.advance = lift._length * frame / FRAMES
			lift._pose_chain()
	return float(Time.get_ticks_usec() - started) / count
