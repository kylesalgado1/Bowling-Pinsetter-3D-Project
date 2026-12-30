extends StationPanel
## 8 Speed, the performance monitor: frame times, the physics tick, what is drawn and the memory.
## The engine reports the slowest tick and script frame of the last second, not their mean.

const FRAMES: int = 900
const FRAME_BUDGET_MS: float = 1000.0 / 60.0

var _times: PackedFloat32Array = PackedFloat32Array()
var _next: int = 0


func _init() -> void:
	title = "Speed"
	open_height = 236.0


func _process(delta: float) -> void:
	# Real time, whatever the simulation's speed is.
	var ms: float = delta / maxf(0.001, Engine.time_scale) * 1000.0
	if _times.size() < FRAMES:
		_times.append(ms)
	else:
		_times[_next] = ms
		_next = (_next + 1) % FRAMES
	super(delta)


func subtitle() -> String:
	return GraphicsSettings.NAMES[station.graphics.preset] + " picture" if station.graphics != null else ""


func rail_text() -> String:
	return str(roundi(Engine.get_frames_per_second()))


func reading() -> String:
	return "%d frames a second" % roundi(Engine.get_frames_per_second())


func low() -> float:
	if _times.size() < 100:
		return 0.0
	var sorted: PackedFloat32Array = _times.duplicate()
	sorted.sort()
	var worst: int = maxi(1, floori(sorted.size() / 100.0))
	var total: float = 0.0
	for i: int in worst:
		total += sorted[sorted.size() - 1 - i]
	return 1000.0 * worst / total


func _draw_panel(at: Rect2) -> void:
	_tile(at.position, "Frames a second", str(roundi(Engine.get_frames_per_second())))
	_tile(at.position + Vector2(116.0, 0.0), "Slowest 1%", str(roundi(low())))
	_tile(at.position + Vector2(214.0, 0.0), "Slowest tick", "%.1f ms" % (Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0))
	_trace(Rect2(at.position + Vector2(0.0, 58.0), Vector2(at.size.x, 82.0)), 300)
	write(Vector2(at.position.x, at.position.y + 162.0), _drawn_words(), UiTheme.DIM_TEXT_COLOR)
	write(Vector2(at.position.x, at.position.y + 180.0), _memory_words(), UiTheme.DIM_TEXT_COLOR)


func _tile(at: Vector2, words: String, value: String) -> void:
	write(at + Vector2(0.0, 11.0), words, UiTheme.DIM_TEXT_COLOR)
	write(at + Vector2(0.0, 40.0), value, UiTheme.TEXT_COLOR, 24, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())


## The engine's monitors are fractions even where they count things.
func _count(monitor: Performance.Monitor) -> String:
	return str(roundi(Performance.get_monitor(monitor)))


func _drawn_words() -> String:
	return "%d draw calls  ·  %d objects" % [Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)]


func _backend_words() -> String:
	var client: TelemetryClient = TelemetryClient.find(get_tree())
	if client == null:
		return "off"
	return ["off", "waiting for the first answer", "connected", "away, the game goes on without it"][int(client.report()["state"])]


func _sent_words() -> String:
	var client: TelemetryClient = TelemetryClient.find(get_tree())
	if client == null:
		return "—"
	var report: Dictionary = client.report()
	return "%d, %d waiting, %d dropped" % [report["sent"], report["waiting"], report["dropped"]]


func _memory_words() -> String:
	return "Memory %d MB  ·  pictures %d MB" % [OS.get_static_memory_usage() / 1048576, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0]


## Frame times on one axis with the 60-a-second budget as the dashed line.
func _trace(at: Rect2, count: int) -> void:
	var plot: Rect2 = Rect2(at.position, at.size - Vector2(46.0, 0.0))
	var top: float = 50.0
	draw_rect(plot, UiTheme.PLATE_DOWN)
	var budget: float = plot.end.y - plot.size.y * FRAME_BUDGET_MS / top
	Ink.dashes(self, Vector2(plot.position.x, budget), Vector2(plot.end.x, budget), UiTheme.DIM_TEXT_COLOR, 1.5, 5.0)
	write(Vector2(plot.end.x + 5.0, budget + 4.5), "16.7 ms", UiTheme.DIM_TEXT_COLOR)
	var total: int = _times.size()
	var used: int = mini(count, total)
	if used < 2:
		return
	var line: PackedVector2Array = PackedVector2Array()
	for i: int in used:
		var ms: float = _times[(_next + total - used + i) % total]
		line.append(Vector2(plot.position.x + plot.size.x * i / (used - 1), plot.end.y - plot.size.y * clampf(ms / top, 0.0, 1.0)))
	Ink.trace(self, line, UiTheme.TEXT_COLOR, 1.5)


func _draw_sheet(at: Rect2) -> void:
	_tile(at.position, "Frames a second", str(roundi(Engine.get_frames_per_second())))
	_tile(at.position + Vector2(170.0, 0.0), "Slowest 1%", str(roundi(low())))
	_tile(at.position + Vector2(340.0, 0.0), "Slowest tick", "%.2f ms" % (Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0))
	_tile(at.position + Vector2(510.0, 0.0), "Slowest script frame", "%.2f ms" % (Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0))
	_tile(at.position + Vector2(680.0, 0.0), "Simulation", "%.2f×" % Engine.time_scale)
	heading(Rect2(at.position + Vector2(0.0, 66.0), Vector2(at.size.x, 14.0)), "Time for each of the last %d frames" % FRAMES)
	_trace(Rect2(at.position + Vector2(0.0, 90.0), Vector2(at.size.x, 200.0)), FRAMES)
	var rows: Array[Array] = [
		["Draw calls", _count(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)],
		["Objects drawn", _count(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)],
		["Triangles", "%.2f million" % (Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1.0e6)],
		["Bodies moving", _count(Performance.PHYSICS_3D_ACTIVE_OBJECTS)],
		["Contact pairs", _count(Performance.PHYSICS_3D_COLLISION_PAIRS)],
		["Physics rate", "%d ticks a second, budget %.2f ms each" % [Engine.physics_ticks_per_second, 1000.0 / Engine.physics_ticks_per_second]],
		["Memory", "%d MB" % (OS.get_static_memory_usage() / 1048576)],
		["Picture memory", "%d MB" % roundi(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)],
		["Graphics", RenderingServer.get_video_adapter_name()],
		["Log", "%d kept, %d dropped" % [station.recorder.events.size(), station.recorder.dropped]],
		["Backend", _backend_words()],
		["Records sent", _sent_words()],
	]
	for i: int in rows.size():
		var x: float = at.position.x + (i % 2) * (at.size.x * 0.5)
		var y: float = at.position.y + 330.0 + floori(i / 2.0) * 34.0
		write(Vector2(x, y), str(rows[i][0]), UiTheme.DIM_TEXT_COLOR, 15)
		write(Vector2(x + 140.0, y), str(rows[i][1]), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, at.size.x * 0.5 - 160.0)
		rule(y + 11.0, x, x + at.size.x * 0.5 - 20.0)
