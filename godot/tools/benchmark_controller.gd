extends Node
## --fixed-fps 120 runs the same number of physics steps in each process.
## get_ticks_usec measures wall cost, independent of simulated game time.
const WARMUP := 120
const FRAMES := 1440
const MAIN := preload("res://scenes/bowling_center/main.tscn")
var center: BowlingCenter
var samples := PackedInt64Array()
var previous_us := 0
var step := -WARMUP


func _ready() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = MAIN.instantiate() as BowlingCenter
	add_child(center)
	UiRoot.find(get_tree()).close_all()
	center.lane.controller.start_lane(4201, Config.MODE_FREE_BOWLING)


func _physics_process(_delta: float) -> void:
	if step >= 0:
		var now := Time.get_ticks_usec()
		if step > 0:
			samples.append(now - previous_us)
		previous_us = now
		if step == 0:
			for number: int in range(1, 5):
				var cycle := center.lane.cycles[number - 1]
				cycle.view.manual_cycle = true
				cycle.run_cycle(1023, true, true)
		elif step == FRAMES:
			_report()
	step += 1


func _report() -> void:
	var native := OS.get_environment("BOWLINGSIM_NATIVE") != "0"
	var cpp := native and OS.get_environment("BOWLINGSIM_CPP") != "0"
	var measured := 0
	var samples_by_lane: Array[int] = []
	for number: int in range(1, 5):
		var lane := center.lane.controller.machine(number)
		var view := center.lane.controller.machine_view(number)
		if (view.driver.shaft.native != null) != cpp or (view.driver.linkage != null) != cpp or (view.elevator.physics != null) != cpp or (lane.accelerator.drum != null) != cpp:
			push_error("Mismatched mechanical backend on lane %d" % number)
			get_tree().quit(1)
			return
		if (lane.monitors.native != null) != native or lane.state() != &"running" or center.lane.cycles[number - 1].running:
			push_error("Unexpected engine or incomplete rack on lane %d" % number)
			get_tree().quit(1)
			return
		var live := 0
		var commands: Dictionary = {}
		for entry: Dictionary in lane.event_log:
			if entry.event == &"motion_sampled":
				live += 1
				commands[entry.payload.action] = true
			elif entry.get("payload", {}).has("excursion"):
				measured += 1
		# A summary-only replay must not pass as a live sensor benchmark.
		if not commands.has_all([&"lower_guard", &"lower_to_detect", &"sweep_once", &"respot", &"raise_waiting"]):
			push_error("Missing live contact windows on lane %d" % number)
			get_tree().quit(1)
			return
		samples_by_lane.append(live)
	samples.sort()
	var total := 0
	for duration: int in samples:
		total += duration
	print("GS_FRAME ", JSON.stringify({"engine": "Rust" if native else "GDScript", "frames": FRAMES,
		"mechanics": "C++" if cpp else "GDScript", "strokes": measured, "motion_samples_by_lane": samples_by_lane,
		"mean_us": float(total) / FRAMES, "p50_us": samples[FRAMES / 2],
		"p95_us": samples[FRAMES * 95 / 100], "p99_us": samples[FRAMES * 99 / 100]}))
	get_tree().quit(0 if measured == 20 else 1)
