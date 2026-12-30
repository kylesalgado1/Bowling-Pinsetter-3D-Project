extends StationPanel
## 3 Drives, the machine telemetry: when each drive ran, how much and how often.

const Figures = preload("res://scripts/ui/workstation/lane_figures.gd")


func _init() -> void:
	title = "Drives"
	open_height = 214.0
	rate = 10.0


func subtitle() -> String:
	return "Lane %02d, last 60 s" % station.number()


func rail_text() -> String:
	return "%d/5" % _running()


func reading() -> String:
	return "Lane %02d  ·  %d of 5 running" % [station.number(), _running()]


func _running() -> int:
	var on: int = 0
	for drive: StringName in TelemetryRecorder.DRIVES:
		on += int(station.recorder.is_running(station.number(), drive))
	return on


func _draw_panel(at: Rect2) -> void:
	Figures.strips(self, at, station.number(), 60)


func _draw_sheet(at: Rect2) -> void:
	var n: int = station.number()
	heading(Rect2(at.position, Vector2(at.size.x, 14.0)), "Lane %02d drives, last 5 minutes. Filled while running, with the share of that time" % n)
	Figures.strips(self, Rect2(at.position + Vector2(0.0, 24.0), Vector2(at.size.x, 216.0)), n, 300)
	var half: float = at.size.x * 0.5 - 14.0
	heading(Rect2(at.position + Vector2(0.0, 262.0), Vector2(half, 14.0)), "Since the session began")
	var top: float = at.position.y + 300.0
	for i: int in 3:
		write(Vector2(at.position.x + 160.0 + i * 118.0, top - 6.0), ["Starts", "Run time", "Running now"][i], UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, 100.0)
	var record: TelemetryRecorder.LaneRecord = station.recorder.lane(n)
	for i: int in TelemetryRecorder.DRIVES.size():
		var drive: StringName = TelemetryRecorder.DRIVES[i]
		var y: float = top + 24.0 + i * 34.0
		var on: bool = station.recorder.is_running(n, drive)
		var ran: int = record.run_ms[drive] + (station.recorder.now_ms() - int((record.runs[drive][-1] as Array)[0]) if on else 0)
		write(Vector2(at.position.x, y), Figures.DRIVE_WORDS[drive], UiTheme.TEXT_COLOR, 16)
		for c: int in 3:
			write(Vector2(at.position.x + 160.0 + c * 118.0, y), [str(record.starts[drive]), since_text(ran), "yes" if on else "no"][c], UiTheme.TEXT_COLOR, 16, HORIZONTAL_ALIGNMENT_RIGHT, 100.0, UiTheme.bold_font())
		rule(y + 11.0, at.position.x, at.position.x + half)
	_pulse_chart(Rect2(at.position.x + half + 28.0, at.position.y + 262.0, half, at.size.y - 262.0), n)


## One line on one axis, so the heading names it and no legend is needed.
func _pulse_chart(at: Rect2, n: int) -> void:
	heading(Rect2(at.position, Vector2(at.size.x, 14.0)), "Elevator switch EC, pulses a minute")
	var plot: Rect2 = Rect2(at.position + Vector2(34.0, 26.0), at.size - Vector2(84.0, 50.0))
	var rates: Array[Vector2i] = station.recorder.lane(n).pulse_rate
	var peak: float = 60.0
	for point: Vector2i in rates:
		peak = maxf(peak, point.y)
	peak = ceilf(peak / 30.0) * 30.0
	for i: int in 4:
		var y: float = lerpf(plot.end.y, plot.position.y, i / 3.0)
		draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), UiTheme.HAIRLINE if i > 0 else UiTheme.PANEL_BORDER)
		write(Vector2(at.position.x, y + 4.5), str(roundi(peak * i / 3.0)), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, 28.0)
	for i: int in 3:
		write(Vector2(plot.position.x + plot.size.x * i * 0.5 - 30.0, plot.end.y + 18.0), ["−5 min", "−2.5 min", "now"][i], UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_CENTER, 60.0)
	if rates.size() < 2:
		return
	var line: PackedVector2Array = PackedVector2Array()
	var end: int = rates[-1].x
	for point: Vector2i in rates:
		if end - point.x <= 300:
			line.append(Vector2(lerpf(plot.position.x, plot.end.x, 1.0 - (end - point.x) / 300.0), lerpf(plot.end.y, plot.position.y, point.y / peak)))
	Ink.trace(self, line, UiTheme.TEXT_COLOR, 2.0)
	Ink.disc(self, line[-1], 4.0, UiTheme.TEXT_COLOR)
	write(line[-1] + Vector2(9.0, 5.0), str(rates[-1].y), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
