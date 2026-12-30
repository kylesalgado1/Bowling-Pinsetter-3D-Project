extends StationPanel
## 7 Cycle, the machine cycle as it runs: the table shaft's dial, the step under way, what ran when, and
## past times.

const Figures = preload("res://scripts/ui/workstation/lane_figures.gd")
## The contacts that the drives work during a cycle, each with a row under the drives on the sheet.
const SHEET_CONTACTS: Array[Array] = [
	[&"table.switch_a", "A"], [&"switch_cluster.switch_b", "B"], [&"switch_cluster.switch_c", "C"], [&"switch_cluster.switch_d", "D"],
	[&"sweep.switch_sm", "SM"], [&"sweep.switch_g", "G"], [&"table.switch_st", "ST"], [&"elevator.switch_ec", "EC"],
]


func _init() -> void:
	title = "Cycle"
	open_height = 392.0
	rate = 15.0


func subtitle() -> String:
	return "Lane %02d" % station.number()


func rail_text() -> String:
	var started: int = station.recorder.lane(station.number()).cycle_start_ms
	return "%d s" % floori((station.recorder.now_ms() - started) / 1000.0) if started >= 0 else "—"


func reading() -> String:
	return "Lane %02d  ·  %s" % [station.number(), _time_words(station.number())]


func _time_words(n: int) -> String:
	var record: TelemetryRecorder.LaneRecord = station.recorder.lane(n)
	if record.cycle_start_ms >= 0:
		return "running for %.1f s" % ((station.recorder.now_ms() - record.cycle_start_ms) / 1000.0)
	if record.cycles.is_empty():
		return "no cycle yet"
	return "last cycle %.1f s" % (int(record.cycles[-1]["duration_ms"]) / 1000.0)


func _draw_panel(at: Rect2) -> void:
	var n: int = station.number()
	Figures.dial(self, at.position + Vector2(68.0, 72.0), 66.0, n)
	Figures.phase_rows(self, Rect2(at.position + Vector2(150.0, 0.0), Vector2(at.size.x - 150.0, 138.0)), n)
	_letters(at.position + Vector2(0.0, 158.0), n)
	heading(Rect2(at.position + Vector2(0.0, 168.0), Vector2(at.size.x, 14.0)), _strip_words(n))
	Figures.cycle_strip(self, Rect2(at.position + Vector2(0.0, 188.0), Vector2(at.size.x, 118.0)), n, [])
	rule(at.position.y + 314.0, at.position.x, at.end.x)
	write(Vector2(at.position.x, at.end.y - 8.0), "Past cycles", UiTheme.DIM_TEXT_COLOR)
	_bars(Rect2(at.position.x + 84.0, at.position.y + 320.0, at.size.x - 84.0, at.size.y - 320.0), n, 16)


## What the strip of the drives shows.
func _strip_words(n: int) -> String:
	var it: Dictionary = Figures.cycle_shown(self, n)
	if it.is_empty():
		return "What ran when"
	var seconds: float = (int(it["end_ms"]) - int(it["start_ms"])) / 1000.0
	if it["running"]:
		return "This cycle, %.1f s so far" % seconds
	if str(it["result"]).is_empty():
		return "The last cycle, %.1f s" % seconds
	return "The last cycle, cut short after %.1f s%s" % [seconds, " by %s" % it["result"] if str(it["result"]) != "cut" else ""]


## The dial's rings from the outside in, each with the lamp of its contact.
func _letters(at: Vector2, n: int) -> void:
	for i: int in 4:
		var id: StringName = Figures.CONTACTS[i][0]
		lamp(at + Vector2(6.0 + i * 36.0, -4.0), station.lane.sensor_reading(id, n) == "closed")
		write(at + Vector2(15.0 + i * 36.0, 0.0), str(Figures.CONTACTS[i][1]), UiTheme.DIM_TEXT_COLOR)
	write(at + Vector2(150.0, 0.0), "Rings A to D, outside in", UiTheme.DIM_TEXT_COLOR)


## Past cycle times. A cycle that a stop cut short is hollow.
func _bars(at: Rect2, n: int, count: int) -> void:
	var cycles: Array[Dictionary] = station.recorder.lane(n).cycles
	if cycles.is_empty():
		return
	var shown_cycles: Array[Dictionary] = cycles.slice(maxi(0, cycles.size() - count))
	var peak: float = 1.0
	for cycle: Dictionary in shown_cycles:
		peak = maxf(peak, int(cycle["duration_ms"]) / 1000.0)
	draw_line(Vector2(at.position.x, at.end.y), at.end, UiTheme.PANEL_BORDER)
	var step: float = at.size.x / count
	for i: int in shown_cycles.size():
		var seconds: float = int(shown_cycles[i]["duration_ms"]) / 1000.0
		var height: float = at.size.y * seconds / peak
		var bar: Rect2 = Rect2(at.position.x + i * step + 1.0, at.end.y - height, minf(step - 2.0, 24.0), height)
		if str(shown_cycles[i]["result"]).is_empty():
			draw_rect(bar, UiTheme.TEXT_COLOR if i == shown_cycles.size() - 1 else UiTheme.DIM_TEXT_COLOR)
		else:
			Ink.outline(self, bar.grow(-0.5), UiTheme.DIM_TEXT_COLOR)


func _draw_sheet(at: Rect2) -> void:
	var n: int = station.number()
	heading(Rect2(at.position, Vector2(at.size.x, 14.0)), "Lane %02d. The hand is the table shaft, a thick arc is where its cam closes a contact" % n)
	var center: Vector2 = at.position + Vector2(122.0, 132.0)
	Figures.dial(self, center, 106.0, n)
	# No cam closes a contact on this slant, in either order.
	for i: int in 4:
		var spot: Vector2 = center + Vector2.UP.rotated(TAU * 0.125) * 106.0 * (0.84 - i * 0.16)
		draw_rect(Rect2(spot - Vector2(6.0, 7.0), Vector2(12.0, 14.0)), UiTheme.PLATE_DOWN)
		write(spot + Vector2(-10.0, 5.0), str(Figures.CONTACTS[i][1]), UiTheme.TEXT_COLOR, 13, HORIZONTAL_ALIGNMENT_CENTER, 20.0, UiTheme.bold_font())
	Figures.phase_rows(self, Rect2(at.position + Vector2(262.0, 26.0), Vector2(230.0, 186.0)), n)
	Figures.elevation(self, Rect2(at.position + Vector2(516.0, 26.0), Vector2(at.size.x - 516.0, 186.0)), n, false)
	write_wrapped(at.position + Vector2(262.0, 222.0), "Contact order: detecting pins closes B, C, D then A. Setting pins closes D, C, B then A. Source: operation and service manual 47-902735-000, p.4-11 and 4-12. The width of each arc is a gameplay value.", at.size.x - 262.0)
	heading(Rect2(at.position + Vector2(0.0, 272.0), Vector2(at.size.x, 14.0)), "%s. The thin lines are the full cycle before it" % _strip_words(n))
	Figures.cycle_strip(self, Rect2(at.position + Vector2(0.0, 294.0), Vector2(at.size.x, 222.0)), n, SHEET_CONTACTS)
	var mean: int = station.recorder.mean_cycle_ms(n)
	var full: String = "  ·  mean of %d full cycles %.1f s" % [station.recorder.lane(n).full_cycles, mean / 1000.0] if mean >= 0 else ""
	heading(Rect2(at.position + Vector2(0.0, 526.0), Vector2(at.size.x, 14.0)), "Past cycles. Hollow bars were cut short by a stop%s" % full)
	_bars(Rect2(at.position + Vector2(0.0, 546.0), Vector2(at.size.x, at.size.y - 546.0)), n, 40)
