extends Node
## Rendering cost at fixed camera stations, so two versions of the look can be compared. Needs a
## window (the normal renderer clock, no --fixed-fps); v-sync and the frame cap are turned off.
##
##   godot --path godot --resolution 480x270 res://tools/benchmark_graphics.tscn -- \
##     --out=result.json [--shots=folder] [--preset=high] [--seconds=2] [--only=aisle,rear] [--cycles]
##
## The stations are plain world coordinates, never found from a mesh, so they cannot move when the
## look changes. Each one is measured twice: with the machines at rest, and with all four pinsetters
## cycling. A 1% low is the frame rate over the slowest hundredth of the frames.
## With --cycles every sample covers one whole cycle instead, first of machine 1 alone and then of all
## four together. A cycle's phases differ widely in work, so only whole cycles compare fairly.
## With --frames=N each sample is N frames long, and two lines "GS_WORK" around it let run_benchmark.py count
## the instructions of exactly these frames. Together with --fixed-fps every run then does the same work.
## The interface is hidden unless --interface is given. That draws it over the picture the way a 1920 x
## 1080 screen shows it, and --interface=1,4,5 opens those instruments too (9 is the assistant).
## --assistant=<address of a backend> asks that backend one question after the other all the time.
## --marks shows what the assistant can point at, all at once: eighteen marked parts with their names on
## the four machines, one contact and one cycle over time.
## --alternate=N compares inside one run: the assistant (and the marks) are shown and put away in turn, N times
## each, always in the same place. Two samples that follow each other meet the same other programs, so the
## difference of a pair says more than two runs minutes apart. It needs --assistant. With --settle=4 it waits
## that long after each change: a language model on this computer ends an answer that was broken off a little later.
## The picture is drawn at exactly 1920 x 1080 into a viewport of its own. The tool draws each frame
## itself instead of leaving it to the engine's loop, which draws nothing while a window is covered, so
## the desktop's other windows cannot change or stop a measurement. Nothing is copied to the window.
## tools/run_benchmark.py starts this and adds the GPU and CPU use seen from outside.

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")
const Marks: GDScript = preload("res://tools/assistant_marks.gd")
## name: [camera position, looks at, vertical field of view]
const STATIONS: Dictionary[String, Array] = {
	"lounge": [Vector3(-1.9, 1.75, 11.2), Vector3(3.6, 1.0, -5.0), 62.0],
	"approach": [Vector3(0.6, 1.62, 3.6), Vector3(1.7, 0.7, -14.0), 60.0],
	"pins": [Vector3(0.22, 0.42, -15.9), Vector3(-0.02, 0.28, -18.6), 52.0],
	"aisle": [Vector3(-1.72, 1.25, -13.0), Vector3(-1.72, 0.75, -24.0), 68.0],
	"rear": [Vector3(-2.3, 1.45, -25.6), Vector3(2.6, 0.5, -20.2), 70.0],
	"catwalk": [Vector3(7.0, 2.1, -25.4), Vector3(1.0, 0.7, -20.0), 65.0],
	"machine": [Vector3(0.75, 1.55, -24.3), Vector3(-0.1, 0.65, -19.6), 66.0],
	"controls": [Vector3(-1.05, 1.15, -23.55), Vector3(-0.35, 0.72, -21.4), 58.0],
	"overhead": [Vector3(-1.35, 2.35, -20.9), Vector3(0.35, 0.75, -19.4), 68.0],
}
const PICTURE: Vector2i = Vector2i(1920, 1080)
## The main window's 3D settings, copied to the measured viewport.
const COPIED: Array[StringName] = [
	&"msaa_3d", &"screen_space_aa", &"use_taa", &"use_debanding", &"scaling_3d_mode", &"scaling_3d_scale",
	&"fsr_sharpness", &"mesh_lod_threshold", &"positional_shadow_atlas_size", &"positional_shadow_atlas_16_bits",
	&"positional_shadow_atlas_quad_0", &"positional_shadow_atlas_quad_1", &"positional_shadow_atlas_quad_2",
	&"positional_shadow_atlas_quad_3", &"use_occlusion_culling", &"anisotropic_filtering_level", &"texture_mipmap_bias",
]
const WARMUP_S: float = 0.7

var out_path: String = ""
var shots: String = ""
var preset: String = ""
var sample_s: float = 2.0
var frames_wanted: int = 0
var only: PackedStringArray = PackedStringArray()
var center: BowlingCenter = null
var camera: Camera3D = null
var picture: SubViewport = null
var busy: bool = false
var whole_cycles: bool = false
var with_interface: bool = false
var instruments: PackedStringArray = PackedStringArray()
var backend: String = ""
var with_marks: bool = false
var marks_ordered: int = 0
var alternations: int = 0
## Off while an --alternate run has put the assistant away.
var asks: bool = true
var settle_s: float = 0.0
## The names in the hall are placed with the camera of the main window, so that one stands at the station too.
var eye: Camera3D = null
var assistant: AssistantPanel = null
var answers: int = 0
var _cycles_started: int = 0
var _frames: PackedInt64Array = PackedInt64Array()
var _sampling: bool = false
var _last_us: int = 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--shots="):
			shots = arg.trim_prefix("--shots=")
			DirAccess.make_dir_recursive_absolute(shots)
		elif arg.begins_with("--preset="):
			preset = arg.trim_prefix("--preset=")
		elif arg.begins_with("--settle="):
			settle_s = float(arg.trim_prefix("--settle="))
		elif arg.begins_with("--seconds="):
			sample_s = float(arg.trim_prefix("--seconds="))
		elif arg.begins_with("--frames="):
			frames_wanted = int(arg.trim_prefix("--frames="))
		elif arg == "--cycles":
			whole_cycles = true
		elif arg.begins_with("--interface"):
			with_interface = true
			instruments = arg.trim_prefix("--interface").trim_prefix("=").split(",", false)
		elif arg.begins_with("--assistant="):
			backend = arg.trim_prefix("--assistant=")
		elif arg == "--marks":
			with_marks = true
		elif arg.begins_with("--alternate="):
			alternations = int(arg.trim_prefix("--alternate="))
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = MAIN.instantiate() as BowlingCenter
	add_child(center)
	center.lane.controller.start_lane(4201, Config.MODE_FREE_BOWLING)
	_run.call_deferred()


func _run() -> void:
	await _wait(0.6)
	UiRoot.find(get_tree()).close_all()
	var graphics: Node = get_tree().get_first_node_in_group(&"graphics_settings")
	if not preset.is_empty() and graphics != null:
		graphics.call(&"apply_preset", StringName(preset))
	var window: Window = get_window()
	picture = SubViewport.new()
	picture.size = PICTURE
	picture.size_2d_override = Vector2i(PICTURE / 1.5)
	picture.size_2d_override_stretch = true
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for layer: Node in center.find_children("*", "CanvasLayer", true, false):
		if with_interface:
			(layer as CanvasLayer).custom_viewport = picture
		else:
			(layer as CanvasLayer).visible = false
	for number: String in instruments:
		var press := InputEventAction.new()
		press.action = StringName("panel_" + number)
		press.pressed = true
		window.push_input(press)
	if not backend.is_empty():
		center.chat.forced = true
		center.chat.url_override = backend
		assistant = UiRoot.find(get_tree()).panel("assistant_panel") as AssistantPanel
		assistant.set_expanded(true)
	if with_marks:
		eye = Camera3D.new()
		add_child(eye)
		_show_marks()
	for property: StringName in COPIED:
		if property in window and property in picture:
			picture.set(property, window.get(property))
	add_child(picture)
	camera = Camera3D.new()
	camera.near = 0.03
	camera.far = 80.0
	picture.add_child(camera)
	camera.make_current()
	window.disable_3d = true
	RenderingServer.render_loop_enabled = false
	RenderingServer.viewport_set_measure_render_time(picture.get_viewport_rid(), true)
	await _wait(3.0)
	var rows: Array[Dictionary] = []
	if alternations > 0:
		await _alternate(rows)
		_report(rows)
		return
	for state: String in (["one", "four"] if whole_cycles else []):
		for station: String in STATIONS:
			if only.is_empty() or only.has(station):
				rows.append(await _measure(station, 1 if state == "one" else 4))
				rows[-1]["state"] = state
	for working: bool in ([] if whole_cycles else [false, true]):
		busy = working
		if working:
			_start_cycles()
			await _wait(0.4)
		for station: String in STATIONS:
			if only.is_empty() or only.has(station):
				rows.append(await _measure(station))
				rows[-1]["state"] = "busy" if working else "idle"
	busy = false
	_report(rows)


## Without, with, with, without and so on, so that a slow change of the other programs hits both alike.
func _alternate(rows: Array[Dictionary]) -> void:
	for turn: int in alternations * 2:
		var shown: bool = turn % 4 in [1, 2]
		asks = shown
		if not shown:
			center.chat.stop()
			center.actions.take_back_all()
		assistant.set_expanded(shown)
		if shown and with_marks:
			_show_marks()
		if settle_s > 0.0:
			await _wait(settle_s)
		for station: String in STATIONS:
			if only.is_empty() or only.has(station):
				rows.append(await _measure(station, 4 if whole_cycles else 0))
				rows[-1]["state"] = "with" if shown else "without"
				rows[-1]["pair"] = turn / 2


func _physics_process(_delta: float) -> void:
	if not busy:
		return
	for cycle: PinsetterCycle in center.lane.cycles:
		if cycle.running or cycle.view.driver.paused:
			return
	_start_cycles()


func _start_cycles(count: int = 4) -> void:
	_cycles_started += 1
	for cycle: PinsetterCycle in center.lane.cycles.slice(0, count):
		cycle.view.manual_cycle = true
		cycle.run_cycle(1023, true, true)


func _process(delta: float) -> void:
	if _sampling:
		var now: int = Time.get_ticks_usec()
		_frames.append(now - _last_us)
		_last_us = now
	if assistant != null and asks and not assistant.is_busy():
		answers += 1
		assistant.ask("How does a normal machine cycle run?")
	if not RenderingServer.render_loop_enabled:
		RenderingServer.force_draw(false, delta)


func _show_marks() -> void:
	var wanted: Array[Dictionary] = Marks.wanted()
	marks_ordered = wanted.size()
	for action: Dictionary in wanted:
		var problem: String = center.actions.show_action(action, 1, "")
		if not problem.is_empty():
			push_error("%s was not shown: %s" % [action, problem])


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, false, true).timeout


func _cycling() -> bool:
	return center.lane.cycles.any(func(cycle: PinsetterCycle) -> bool: return cycle.running)


func _goes_on(begin: int, machines: int) -> bool:
	if frames_wanted > 0:
		return _frames.size() < frames_wanted
	var lasted: int = Time.get_ticks_usec() - begin
	return lasted < int(sample_s * 1000000.0) if machines == 0 else _cycling() and lasted < 40000000


## Samples `sample_s` seconds, or one whole cycle of the first `machines` machines.
func _measure(station: String, machines: int = 0) -> Dictionary:
	var place: Array = STATIONS[station]
	camera.fov = float(place[2])
	camera.look_at_from_position(place[0], place[1])
	if eye != null:
		eye.global_transform = camera.global_transform
		eye.fov = camera.fov
		eye.make_current()
	await _wait(WARMUP_S)
	var viewport: RID = picture.get_viewport_rid()
	var totals: Dictionary[String, float] = {"cpu_ms": 0.0, "gpu_ms": 0.0, "setup_ms": 0.0, "process_ms": 0.0, "physics_ms": 0.0}
	if machines > 0:
		_start_cycles(machines)
	_frames.clear()
	_last_us = Time.get_ticks_usec()
	var begin: int = _last_us
	var ticks: int = Engine.get_physics_frames()
	_sampling = true
	if frames_wanted > 0:
		print("GS_WORK begin %s %s" % ["busy" if busy else "idle", station])
	while _goes_on(begin, machines):
		await get_tree().process_frame
		totals["cpu_ms"] += RenderingServer.viewport_get_measured_render_time_cpu(viewport)
		totals["gpu_ms"] += RenderingServer.viewport_get_measured_render_time_gpu(viewport)
		totals["setup_ms"] += RenderingServer.get_frame_setup_time_cpu()
		totals["process_ms"] += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		totals["physics_ms"] += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	_sampling = false
	if frames_wanted > 0:
		print("GS_WORK end")
	var wall: float = (Time.get_ticks_usec() - begin) / 1000000.0
	var count: int = maxi(1, _frames.size())
	var row: Dictionary = {"station": station, "busy": busy, "seconds": wall, "frames": count, "fps": count / wall,
		"ticks_per_s": (Engine.get_physics_frames() - ticks) / wall,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"shadow_draw_calls": RenderingServer.viewport_get_render_info(viewport, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"visible_draw_calls": RenderingServer.viewport_get_render_info(viewport, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"objects": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)}
	for key: String in totals:
		row[key] = totals[key] / count
	row.merge(frame_stats(_frames))
	if with_marks:
		row["names_drawn"] = (UiRoot.find(get_tree()).panel("part_labels") as PartLabels).plates.size()
	if not shots.is_empty() and not busy:
		await RenderingServer.frame_post_draw
		picture.get_texture().get_image().save_png(shots.path_join(station + ".png"))
	row["samples"] = Array(_frames)
	return row


static func frame_stats(frames: PackedInt64Array) -> Dictionary:
	var sorted: PackedInt64Array = frames.duplicate()
	sorted.sort()
	var count: int = sorted.size()
	if count == 0:
		return {}
	var slow: int = maxi(1, count / 100)
	var sum: int = 0
	for index: int in range(count - slow, count):
		sum += sorted[index]
	return {"p50_us": sorted[count / 2], "p95_us": sorted[count * 95 / 100], "p99_us": sorted[count * 99 / 100],
		"low_1_percent_fps": 1000000.0 * slow / sum}


## A mark that was refused or has gone would make a cheap picture look like a good one.
func _marks_shown() -> int:
	var count: int = 0
	for shown: Dictionary in center.actions.shown_now():
		count += (shown["keys"] as Array).size()
	return count


func _report(rows: Array[Dictionary]) -> void:
	var summary: Dictionary = {}
	var states: Array = ["one", "four"] if whole_cycles else ["idle", "busy"]
	for state: String in (["without", "with"] if alternations > 0 else states):
		var frames: PackedInt64Array = PackedInt64Array()
		var gpu: float = 0.0
		var count: int = 0
		for row: Dictionary in rows:
			if row["state"] == state:
				frames.append_array(PackedInt64Array(row["samples"] as Array))
				gpu += float(row["gpu_ms"])
				count += 1
		var total: int = 0
		for value: int in frames:
			total += value
		var part: Dictionary = frame_stats(frames)
		part["fps"] = frames.size() * 1000000.0 / maxi(1, total)
		part["gpu_ms"] = gpu / maxi(1, count)
		summary[state] = part
	for row: Dictionary in rows:
		row.erase("samples")
	var payload: Dictionary = {
		"size": [picture.size.x, picture.size.y], "scale": picture.scaling_3d_scale, "preset": preset,
		"adapter": RenderingServer.get_video_adapter_name(), "driver": RenderingServer.get_current_rendering_driver_name(),
		"engine": Engine.get_version_info()["string"], "cycles_started": _cycles_started, "answers": answers,
		"marks_ordered": marks_ordered, "marks_at_the_end": _marks_shown(),
		"summary": summary, "stations": rows,
		"memory_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		"video_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"texture_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
	}
	if not out_path.is_empty():
		var file: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(payload, "  "))
		file.close()
	print("GS_GRAPHICS ", JSON.stringify(summary))
	get_tree().quit(0)
