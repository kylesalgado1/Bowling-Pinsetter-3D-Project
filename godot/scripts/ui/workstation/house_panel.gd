extends StationPanel
## 1 House, the main dashboard. The panel gives each lane one line. The sheet is the league recap:
## a lane is a bowler, its last ten cycles are its ten frames, the cycle time is the score and the
## corner box holds a tick for a full cycle or the code that cut it short.

const FRAMES: int = 10


func _init() -> void:
	title = "House"
	open_height = 252.0


func _statuses() -> Array[StringName]:
	var result: Array[StringName] = []
	for n: int in range(1, 5):
		result.append(station.status_of(n))
	return result


func rail_status() -> StringName:
	return MachineStatus.worst(_statuses())


func reading() -> String:
	var all: Array[StringName] = _statuses()
	return "%d of 4 lanes operational" % all.count(UiTheme.OPERATIONAL)


func subtitle() -> String:
	return "Four lanes"


func _draw_panel(at: Rect2) -> void:
	for n: int in range(1, 5):
		var y: float = at.position.y + (n - 1) * 47.0
		write(Vector2(at.position.x, y + 31.0), "%02d" % n, UiTheme.TEXT_COLOR, 28, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.stencil_font())
		write_status(Vector2(at.position.x + 46.0, y + 12.0), station.status_of(n))
		write(Vector2(at.position.x + 66.0, y + 34.0), MechanicUiText.machine_status(station.lane, n), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 130.0)
		var code: String = station.lane.displayed_code(n)
		if not code.is_empty():
			window(Rect2(at.end.x - 52.0, y + 6.0, 52.0, 30.0), code)
		else:
			var record: TelemetryRecorder.LaneRecord = station.recorder.lane(n)
			var last: String = "%.1f s" % (int(record.cycles[-1]["duration_ms"]) / 1000.0) if not record.cycles.is_empty() else "—"
			write(Vector2(at.end.x - 62.0, y + 17.0), last, UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_RIGHT, 62.0, UiTheme.bold_font())
			write(Vector2(at.end.x - 72.0, y + 34.0), "%d cycle%s" % [record.full_cycles, "" if record.full_cycles == 1 else "s"], UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, 72.0)
		rule(y + 43.0, at.position.x, at.end.x)
	write(Vector2(at.position.x, at.end.y), _clock_words(), UiTheme.DIM_TEXT_COLOR)


func _clock_words() -> String:
	var pace: String = "paused" if get_tree().paused else ("real time" if is_equal_approx(Engine.time_scale, 1.0) else "%.2f× speed" % Engine.time_scale)
	return "Simulated %s  ·  %s" % [clock_text(station.recorder.now_ms()), pace]


func _draw_sheet(at: Rect2) -> void:
	var name_width: float = 236.0  # "Maintenance required" beside the number
	var total_width: float = 240.0
	var frame: float = (at.size.x - name_width - total_width) / FRAMES
	var top: float = at.position.y + 24.0
	var row: float = (at.size.y - 24.0 - 44.0) / 4.0
	write(at.position + Vector2(0.0, 12.0), "Lane", UiTheme.DIM_TEXT_COLOR)
	write(at.position + Vector2(name_width, 12.0), "Last ten cycles, seconds each", UiTheme.DIM_TEXT_COLOR)
	for i: int in 4:
		write(Vector2(at.end.x - total_width + 8.0 + i * 58.0, at.position.y + 12.0), ["Cycles", "Mean", "Stops", "Up, %"][i], UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, 52.0)
	for n: int in range(1, 5):
		var box: Rect2 = Rect2(at.position.x, top + (n - 1) * row, at.size.x, row)
		_recap_row(box, n, name_width, frame, total_width)
	draw_line(Vector2(at.position.x, top), Vector2(at.end.x, top), UiTheme.PANEL_BORDER)
	write(Vector2(at.position.x, at.end.y - 6.0), _clock_words(), UiTheme.DIM_TEXT_COLOR)
	write(Vector2(at.position.x, at.end.y - 6.0), _house_words(), UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, at.size.x)


func _recap_row(box: Rect2, n: int, name_width: float, frame: float, total_width: float) -> void:
	var record: TelemetryRecorder.LaneRecord = station.recorder.lane(n)
	write(box.position + Vector2(0.0, 48.0), "%02d" % n, UiTheme.TEXT_COLOR, 44, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.stencil_font())
	write_status(box.position + Vector2(66.0, 20.0), station.status_of(n), 14)
	write_wrapped(box.position + Vector2(66.0, 34.0), MechanicUiText.machine_status(station.lane, n), name_width - 78.0)
	var code: String = station.lane.displayed_code(n)
	if not code.is_empty():
		window(Rect2(box.position + Vector2(0.0, box.size.y - 42.0), Vector2(56.0, 32.0)), code)
	var first: int = maxi(0, record.cycles.size() - (FRAMES - 1 if record.cycle_start_ms >= 0 else FRAMES))
	for i: int in FRAMES:
		var cell: Rect2 = Rect2(box.position.x + name_width + i * frame, box.position.y, frame, box.size.y)
		var index: int = first + i
		if index < record.cycles.size():
			_frame(cell, record.cycles[index])
		elif index == record.cycles.size() and record.cycle_start_ms >= 0:
			draw_rect(cell.grow(-1.0), UiTheme.CELL_COLOR)
			write(Vector2(cell.position.x, cell.position.y + cell.size.y * 0.58), "%.1f" % ((station.recorder.now_ms() - record.cycle_start_ms) / 1000.0), UiTheme.DIM_TEXT_COLOR, 22, HORIZONTAL_ALIGNMENT_CENTER, frame, UiTheme.bold_font())
			write(Vector2(cell.position.x, cell.end.y - 12.0), "running", UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_CENTER, frame)
		Ink.outline(self, cell, UiTheme.PANEL_BORDER)
	var mean: int = station.recorder.mean_cycle_ms(n)
	var numbers: Array[String] = [str(record.full_cycles), "%.1f" % (mean / 1000.0) if mean >= 0 else "—", str(station.recorder.stop_count(n)), str(roundi(station.recorder.availability(n) * 100.0))]
	for i: int in 4:
		write(Vector2(box.end.x - total_width + 8.0 + i * 58.0, box.position.y + box.size.y * 0.58), numbers[i], UiTheme.TEXT_COLOR, 20, HORIZONTAL_ALIGNMENT_RIGHT, 52.0, UiTheme.bold_font())
	draw_line(Vector2(box.position.x, box.end.y), box.end, UiTheme.PANEL_BORDER)


func _frame(cell: Rect2, cycle: Dictionary) -> void:
	var result: String = cycle["result"]
	var corner: Rect2 = Rect2(cell.end.x - 30.0, cell.position.y, 30.0, 26.0)
	Ink.outline(self, corner, UiTheme.PANEL_BORDER)
	if result.is_empty():
		Ink.ribbon(self, PackedVector2Array([corner.get_center() + Vector2(-6.0, 0.0), corner.get_center() + Vector2(-2.0, 5.0), corner.get_center() + Vector2(7.0, -6.0)]), UiTheme.TEXT_COLOR, 1.8)
	else:
		draw_rect(corner.grow(-1.0), UiTheme.TEXT_COLOR)
		write(Vector2(corner.position.x, corner.end.y - 7.0), result, UiTheme.INK_COLOR, 15, HORIZONTAL_ALIGNMENT_CENTER, corner.size.x, UiTheme.bold_font())
	write(cell.position + Vector2(6.0, 17.0), str(cycle["number"]), UiTheme.DIM_TEXT_COLOR)
	write(Vector2(cell.position.x, cell.position.y + cell.size.y * 0.58), "%.1f" % (int(cycle["duration_ms"]) / 1000.0), UiTheme.TEXT_COLOR, 22, HORIZONTAL_ALIGNMENT_CENTER, cell.size.x, UiTheme.bold_font())
	var kind: String = {"new_rack": "new rack", "respot": "respot", "out_of_range": "off spot"}.get(str(cycle["kind"]), "")
	write(Vector2(cell.position.x, cell.end.y - 12.0), kind, UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_CENTER, cell.size.x)


func _house_words() -> String:
	var cycles: int = 0
	var stops: Dictionary[String, int] = {}
	for n: int in range(1, 5):
		var record: TelemetryRecorder.LaneRecord = station.recorder.lane(n)
		cycles += record.full_cycles
		for code: String in record.stops:
			stops[code] = stops.get(code, 0) + record.stops[code]
	var words: String = "House  %d full cycles" % cycles
	if stops.is_empty():
		return words + "  ·  no stops this session"
	var most: String = stops.keys()[0]
	var total: int = 0
	for code: String in stops:
		total += stops[code]
		if stops[code] > stops[most]:
			most = code
	return words + "  ·  %d stop%s, %s most often (%d)" % [total, "" if total == 1 else "s", most, stops[most]]
