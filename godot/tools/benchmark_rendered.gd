extends "res://tools/benchmark_controller.gd"
## Windowed Metal check. Use the normal renderer clock without --fixed-fps.
## Exclude first-use shader compilation by running one warm-up detection and respot.
var _last := 0
var _phase := 0
var _begin := 0
var _start_ms := 0


func _physics_process(_delta: float) -> void:
	step += 1
	if step < 0:
		return
	if _phase == 0 or _phase == 2:
		if _phase == 2:
			_begin = Time.get_ticks_usec()
			_start_ms = center.lane.controller.clock_ms()
			_last = _begin
		_phase += 1
		for rig: PinsetterCycle in center.lane.cycles:
			rig.view.manual_cycle = true
			rig.run_cycle(1023, true, true)
		step = 0
		return
	if step > 120 * 45:
		push_error("Incomplete rendered exchange")
		get_tree().quit(1)
		return
	if step < 120 * 12:
		return
	for cycle: PinsetterCycle in center.lane.cycles:
		if cycle.running or cycle.view.driver.paused:
			return
	if _phase == 1:
		_phase = 2
		return
	if _phase == 3 and samples.size() > 1:
		var wall := Time.get_ticks_usec() - _begin
		var sim := center.lane.controller.clock_ms() - _start_ms
		samples.sort()
		var count := samples.size()
		print("GS_RENDER ", JSON.stringify({"size": str(get_viewport().size), "wall_ms": wall * 0.001,
			"simulated_ms": sim, "frames": count, "fps": count * 1000000.0 / wall,
			"p50_frame_us": samples[count / 2], "p95_frame_us": samples[count * 95 / 100],
			"ticks": step, "physics_hz": step * 1000000.0 / wall}))
		_phase = 4
		get_tree().quit()


func _process(_delta: float) -> void:
	if _phase == 3:
		var now := Time.get_ticks_usec()
		samples.append(now - _last)
		_last = now
