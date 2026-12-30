extends StationPanel
## 2 Lane, one machine in detail. The panel has its status, display, side elevation, racks and safety
## switches. The sheet adds the dial, the drives and the contacts.

const Figures = preload("res://scripts/ui/workstation/lane_figures.gd")


func _init() -> void:
	title = "Lane"
	open_height = 372.0
	rate = 15.0


func subtitle() -> String:
	return "%02d%s" % [station.number(), "" if station.chosen_lane > 0 else "  ·  follows you"]


func rail_status() -> StringName:
	return station.status_of(station.number())


func reading() -> String:
	return "%02d  %s" % [station.number(), UiTheme.status_word(rail_status())]


func _draw_panel(at: Rect2) -> void:
	var n: int = station.number()
	_status_block(at, n)
	Figures.elevation(self, Rect2(at.position + Vector2(0.0, 58.0), Vector2(at.size.x, 128.0)), n, false)
	_racks(Rect2(at.position + Vector2(0.0, 196.0), Vector2(at.size.x, 82.0)), n)
	_safety(Vector2(at.position.x, at.position.y + 286.0), at.size.x, n)


func _status_block(at: Rect2, n: int) -> void:
	write_status(at.position + Vector2(0.0, 10.0), station.status_of(n), 17)
	var code: String = station.lane.displayed_code(n)
	window(Rect2(at.end.x - 60.0, at.position.y - 2.0, 60.0, 44.0), code if not code.is_empty() else "—", 26)
	var words: String = MechanicUiText.machine_status(station.lane, n) if code.is_empty() else MechanicUiText.display_title(code, station.lane.machine(n).monitors.load_ms)
	write_wrapped(at.position + Vector2(0.0, 22.0), words, at.size.x - 72.0, UiTheme.DIM_TEXT_COLOR, SMALL, 2)


func _racks(at: Rect2, n: int) -> void:
	var step: float = 21.0
	rack(at.position + Vector2(44.0, 12.0), step, Figures.loaded_mask(self, n))
	write(at.position + Vector2(88.0, 24.0), "Holders", UiTheme.TEXT_COLOR)
	write(at.position + Vector2(88.0, 41.0), "%d loaded" % _count(Figures.loaded_mask(self, n)), UiTheme.DIM_TEXT_COLOR)
	var stood: int = station.hall.cycles[n - 1].last_pattern
	rack(at.position + Vector2(at.size.x * 0.5 + 46.0, 12.0), step, stood)
	write(at.position + Vector2(at.size.x * 0.5 + 90.0, 24.0), "Last leave", UiTheme.TEXT_COLOR)
	write(at.position + Vector2(at.size.x * 0.5 + 90.0, 41.0), "%d standing" % _count(stood), UiTheme.DIM_TEXT_COLOR)


static func _count(mask: int) -> int:
	var total: int = 0
	for i: int in 10:
		total += (mask >> i) & 1
	return total


func _safety(at: Vector2, width: float, n: int) -> void:
	var flags: Dictionary = station.lane.safety_flags(n)
	rule(at.y - 3.0, at.x, at.x + width)
	var rows: Array[Array] = [
		["STOP/RUN", "STOP" if flags["stop_run_at_stop"] else "RUN"],
		["Rear stop", "OFF" if flags["mechanic_stop_switch_off"] else "ON"],
		["Main power", "Locked out" if flags["main_power_locked_out"] else ("OFF" if flags["main_power_off"] else "ON")],
	]
	for i: int in rows.size():
		var x: float = at.x + i * width / 3.0
		write(Vector2(x, at.y + 14.0), str(rows[i][0]), UiTheme.DIM_TEXT_COLOR)
		write(Vector2(x, at.y + 32.0), str(rows[i][1]), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, width / 3.0 - 6.0, UiTheme.bold_font())


func _draw_sheet(at: Rect2) -> void:
	var n: int = station.number()
	var split: float = 560.0
	var left: Rect2 = Rect2(at.position, Vector2(split, at.size.y))
	var right: Rect2 = Rect2(at.position.x + split + 28.0, at.position.y, at.size.x - split - 28.0, at.size.y)
	_status_block(Rect2(left.position + Vector2(0.0, 2.0), left.size), n)
	Figures.elevation(self, Rect2(left.position + Vector2(0.0, 62.0), Vector2(split, 214.0)), n, true)
	heading(Rect2(left.position + Vector2(0.0, 290.0), Vector2(split, 14.0)), "Drives, last 60 s")
	Figures.strips(self, Rect2(left.position + Vector2(0.0, 312.0), Vector2(split, 140.0)), n, 60)
	_racks(Rect2(left.position + Vector2(0.0, 470.0), Vector2(320.0, 82.0)), n)
	_safety(Vector2(left.position.x + 330.0, left.position.y + 486.0), 230.0, n)
	heading(Rect2(right.position, Vector2(right.size.x, 14.0)), "Table shaft and its contacts")
	Figures.dial(self, right.position + Vector2(104.0, 128.0), 96.0, n)
	Figures.phase_rows(self, Rect2(right.position + Vector2(226.0, 32.0), Vector2(right.size.x - 226.0, 192.0)), n)
	heading(Rect2(right.position + Vector2(0.0, 246.0), Vector2(right.size.x, 14.0)), "Contacts as the controller reads them")
	Figures.contact_list(self, Rect2(right.position + Vector2(0.0, 268.0), Vector2(right.size.x, 252.0)), n, 2)
	_legend(right.position + Vector2(0.0, 546.0))


func _legend(at: Vector2) -> void:
	lamp(at + Vector2(6.0, -4.0), true)
	write(at + Vector2(18.0, 0.0), "closed", UiTheme.DIM_TEXT_COLOR)
	lamp(at + Vector2(78.0, -4.0), false)
	write(at + Vector2(90.0, 0.0), "open", UiTheme.DIM_TEXT_COLOR)
	write(at + Vector2(140.0, 0.0), "Time is how long the reading has stood.", UiTheme.DIM_TEXT_COLOR)
