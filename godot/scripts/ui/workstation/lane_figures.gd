extends RefCounted
## The drawings of one machine that several instruments share: the side elevation, the table shaft's
## contact dial, the drive strip chart, the contact list and the contact timeline.
##
## They read what the controller reads and what can be watched from the floor: switch contacts, the
## guard, sweep and table strokes and the turning drives. They never read a hidden condition.

const Contacts = preload("res://scripts/core/shaft_contacts.gd")
## Contact id, short name for lists.
const CONTACTS: Array[Array] = [
	[&"table.switch_a", "A"], [&"switch_cluster.switch_b", "B"], [&"switch_cluster.switch_c", "C"], [&"switch_cluster.switch_d", "D"],
	[&"sweep.switch_sm", "SM"], [&"sweep.switch_g", "G"], [&"table.switch_st", "ST"], [&"tower.switch_oor", "OOR"],
	[&"table.switch_ts1", "TS1"], [&"tower.switch_ts2", "TS2"], [&"elevator.switch_ec", "EC"], [&"shark.pin_count_switch", "Pin count"],
	[&"table.pin_detect_switch", "Pin detect"], [&"ball_detector.photocell", "Photocell"], [&"safety_controller.rear_door_interlock", "Rear door"],
	[&"safety_controller.masking_unit_interlock", "Masking"], [&"safety_controller.safety_photosensor", "Safety beam"],
]
const DRIVE_WORDS: Dictionary[StringName, String] = {
	&"table": "Table", &"sweep": "Sweep", &"elevator": "Elevator", &"distributor": "Distributor", &"accelerator": "Accelerator",
}
const TABLE: StringName = &"table.assembly"
const SWEEP: StringName = &"sweep.assembly"


## The holders the controller reads as loaded, bit 0 for holder 1.
static func loaded_mask(p: StationPanel, number: int) -> int:
	var mask: int = 0
	for spot: int in range(1, 11):
		if p.station.lane.sensor_reading(StringName("table.pinholder_switch.%02d" % spot), number) == "closed":
			mask |= 1 << (spot - 1)
	return mask


## Where the strokes stand: guard height (1 up), sweep travel, table travel and the running action.
static func strokes(p: StationPanel, number: int) -> Dictionary:
	var driver: MotionDriver = p.station.hall.views[number - 1].driver
	var result: Dictionary = {"guard": 0.0 if p.station.hall.cycles[number - 1].guard_down else 1.0, "sweep": 0.0, "action": &"", "phase": 0.0}
	for motion: Dictionary in driver.active_motions():
		var part: StringName = StringName(motion["component_id"])
		var action: StringName = StringName(motion["action"])
		var t: float = clampf(float(motion["time"]) / maxf(0.001, float(motion["to"])), 0.0, 1.0)
		if part == SWEEP and action == &"lower_guard":
			result["guard"] = 1.0 - t
		elif part == SWEEP and action == &"raise_waiting":
			result["guard"] = t
		elif part == SWEEP and action == &"sweep_once":
			result["sweep"] = sin(t * PI)
		elif part != TABLE:
			continue
		result["action"] = action
		result["phase"] = t
	return result


## A side elevation: the bowler on the left, the pit and the elevator on the right.
static func elevation(p: StationPanel, at: Rect2, number: int, labelled: bool) -> void:
	var u: Callable = func(x: float, y: float) -> Vector2: return at.position + Vector2(x * at.size.x, y * at.size.y)
	var k: float = at.size.y / 130.0
	var now: Dictionary = strokes(p, number)
	var bone: Color = UiTheme.TEXT_COLOR
	var dim: Color = UiTheme.FAINT_COLOR
	p.draw_rect(at, UiTheme.PLATE_DOWN)
	# Lane bed, tail plank, pit and carpet.
	p.draw_line(u.call(0.0, 0.80), u.call(0.62, 0.80), bone, 2.0 * k)
	p.draw_line(u.call(0.62, 0.80), u.call(0.62, 0.90), dim, 1.5 * k)
	p.draw_line(u.call(0.62, 0.90), u.call(0.815, 0.90), dim, 1.5 * k)
	# Elevator: the shelves step along with the counted pulses.
	var turning: bool = p.station.recorder.is_running(number, &"elevator")
	var left: float = 0.835
	var right: float = 0.945
	Ink.outline(p, Rect2(u.call(left, 0.12), (u.call(right, 0.94) as Vector2) - (u.call(left, 0.12) as Vector2)), bone if turning else dim, 1.5 * k)
	var step: float = fposmod(p.station.lane.ec_pulses_sent[number - 1] * 0.5 + (fposmod(p.station.lane.clock_ms() / 1000.0, 1.0) * 0.5 if turning else 0.0), 1.0)
	for i: int in 6:
		var y: float = 0.94 - (i + step) * 0.82 / 6.0
		if y > 0.13:
			p.draw_line(u.call(left, y), u.call(right, y), bone if turning else dim, 1.0 * k)
	# Distributor, from the elevator head back over the table.
	var feeding: bool = p.station.recorder.is_running(number, &"distributor")
	p.draw_line(u.call(0.835, 0.17), u.call(0.31, 0.24), bone if feeding else dim, 1.5 * k)
	p.draw_line(u.call(0.835, 0.21), u.call(0.31, 0.28), bone if feeding else dim, 1.5 * k)
	if feeding:
		for i: int in 5:
			var t: float = fposmod(i / 5.0 + p.station.lane.clock_ms() / 2400.0, 1.0)
			Ink.disc(p, u.call(lerpf(0.82, 0.32, t), lerpf(0.192, 0.26, t)), 2.2 * k, bone)
	# Table with its four rows of holders.
	var depth: float = p.station.hall.views[number - 1].table_depth()
	var drop: float = clampf(depth / 0.55, 0.0, 1.0) * 0.17
	var mask: int = loaded_mask(p, number)
	p.draw_rect(Rect2(u.call(0.33, 0.36 + drop), Vector2(0.27 * at.size.x, 5.0 * k)), bone if now["action"] in [&"lower_to_detect", &"lower_to_set", &"respot"] else UiTheme.DIM_TEXT_COLOR)
	for r: int in 4:
		var bits: int = [0b0000000001, 0b0000000110, 0b0000111000, 0b1111000000][r]
		var x: float = 0.365 + r * 0.065
		_pin(p, u.call(x, 0.42 + drop), 15.0 * k, _share(mask, bits))
	# Pins the controller last found, standing on the deck.
	var stood: int = p.station.hall.cycles[number - 1].last_pattern
	for r: int in 4:
		var bits: int = [0b0000000001, 0b0000000110, 0b0000111000, 0b1111000000][r]
		p.draw_line(u.call(0.365 + r * 0.065, 0.80), u.call(0.365 + r * 0.065, 0.765), bone if stood & bits else UiTheme.HAIRLINE, 5.0 * k)
	# Sweep: its board stands in front of the deck and travels to the pit.
	var foot: Vector2 = u.call(0.30 + 0.32 * float(now["sweep"]), 0.77 - 0.27 * float(now["guard"]))
	p.draw_line(u.call(0.30, 0.10), foot, UiTheme.DIM_TEXT_COLOR, 2.0 * k, true)
	p.draw_rect(Rect2(foot - Vector2(2.5, 9.0) * k, Vector2(5.0, 18.0) * k), bone)
	# The photocell across the lane ahead of the machine.
	p.lamp(u.call(0.09, 0.71), p.station.lane.sensor_reading(&"ball_detector.photocell", number) == "closed", 8.0 * k)
	if labelled:
		for word: Array in [["Photocell", 0.02, 0.96], ["Sweep", 0.20, 0.13], ["Table", 0.345, 0.335], ["Distributor", 0.50, 0.135], ["Elevator", 0.84, 0.085], ["Pit", 0.70, 0.985]]:
			p.write(u.call(float(word[1]), float(word[2])), str(word[0]), UiTheme.DIM_TEXT_COLOR)


static func _share(mask: int, bits: int) -> float:
	var total: int = 0
	var on: int = 0
	for i: int in 10:
		if (bits >> i) & 1:
			total += 1
			on += (mask >> i) & 1
	return float(on) / total


## A pin seen from the side. Its body fills from the foot with the share of the row that is loaded.
static func _pin(p: StationPanel, top: Vector2, height: float, share: float) -> void:
	var left: PackedVector2Array = PackedVector2Array()
	var right: PackedVector2Array = PackedVector2Array()
	for point: Vector2 in [Vector2(0.09, 0.02), Vector2(0.11, 0.14), Vector2(0.07, 0.30), Vector2(0.17, 0.62), Vector2(0.10, 1.0)]:
		left.append(top + Vector2(-point.x, point.y) * height)
		right.append(top + point * height)
	if share > 0.0:
		Ink.strip(p, left, right, UiTheme.TEXT_COLOR if share > 0.99 else Color(UiTheme.TEXT_COLOR, 0.25 + share * 0.45))
	left.reverse()
	var outline: PackedVector2Array = right + left
	outline.append(outline[0])
	Ink.ribbon(p, outline, UiTheme.DIM_TEXT_COLOR if share > 0.0 else UiTheme.FAINT_COLOR, 1.0)


## The table shaft's turn as a dial. Each ring is a contact: the thick arc is where the cam closes it,
## the lamp beside its letter is what the controller reads now. The hand is the shaft.
static func dial(p: StationPanel, center: Vector2, radius: float, number: int) -> void:
	var now: Dictionary = strokes(p, number)
	var action: StringName = now["action"]
	var on_table: bool = action in [&"lower_to_detect", &"lower_to_set", &"respot"]
	var axis: int = Contacts.axis(action) if on_table else Contacts.SET
	var windows: Array[Array] = [["A", &"table.switch_a", [[0, 20], [980, 1000]]],
		["B", &"switch_cluster.switch_b", [[420, 460] if axis == Contacts.DETECT else [730, 770]]],
		["C", &"switch_cluster.switch_c", [[480, 520]]],
		["D", &"switch_cluster.switch_d", [[540, 580] if axis == Contacts.DETECT else [230, 270]]]]
	Ink.disc(p, center, radius, UiTheme.PLATE_DOWN)
	for i: int in windows.size():
		Ink.ring(p, center, radius * (0.84 - i * 0.16), UiTheme.HAIRLINE, 1.0)
	for tick: int in 40:
		var out: Vector2 = Vector2.UP.rotated(TAU * tick / 40.0)
		p.draw_line(center + out * radius, center + out * (radius - (7.0 if tick % 10 == 0 else 3.0)), UiTheme.PANEL_BORDER, 1.0, true)
	for i: int in windows.size():
		var r: float = radius * (0.84 - i * 0.16)
		var closed: bool = p.station.lane.sensor_reading(windows[i][1], number) == "closed"
		for arc: Array in windows[i][2]:
			var from: float = TAU * float(arc[0]) / 1000.0 - PI * 0.5
			var to: float = TAU * float(arc[1]) / 1000.0 - PI * 0.5
			Ink.arc(p, center, r, from, to, UiTheme.TEXT_COLOR if closed else UiTheme.DIM_TEXT_COLOR, radius * 0.1)
	var hand: Vector2 = Vector2.UP.rotated(TAU * float(now["phase"]) if on_table else 0.0)
	p.draw_line(center - hand * radius * 0.12, center + hand * radius * 0.93, UiTheme.TEXT_COLOR if on_table else UiTheme.FAINT_COLOR, 2.0, true)
	Ink.disc(p, center, 3.5, UiTheme.TEXT_COLOR if on_table else UiTheme.FAINT_COLOR)


## The steps of a cycle in order, the running one filled.
static func phase_rows(p: StationPanel, at: Rect2, number: int) -> void:
	const STEPS: Array[Array] = [[&"lower_guard", "Guard down"], [&"lower_to_detect", "Table finds the pins"], [&"sweep_once", "Sweep clears the deck"], [&"respot", "Table respots"], [&"lower_to_set", "Table sets ten"], [&"raise_waiting", "Guard up"]]
	var action: StringName = strokes(p, number)["action"]
	var row: float = at.size.y / STEPS.size()
	for i: int in STEPS.size():
		var y: float = at.position.y + (i + 0.5) * row
		var on: bool = action == STEPS[i][0]
		if on:
			p.draw_rect(Rect2(at.position.x, y - row * 0.44, at.size.x, row * 0.88), UiTheme.TEXT_COLOR)
		p.write(Vector2(at.position.x + 7.0, y + 4.5), str(STEPS[i][1]), UiTheme.INK_COLOR if on else UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 10.0)


## Drive runs over the last `window_s` simulated seconds, one row each, with the share of time running.
static func strips(p: StationPanel, at: Rect2, number: int, window_s: int) -> void:
	var now: int = p.station.recorder.now_ms()
	var from: int = now - window_s * 1000
	var name_width: float = 86.0
	var share_width: float = 40.0
	var plot: Rect2 = Rect2(at.position.x + name_width, at.position.y, at.size.x - name_width - share_width, at.size.y - 18.0)
	var row: float = plot.size.y / TelemetryRecorder.DRIVES.size()
	for tick: int in 7:
		var x: float = lerpf(plot.position.x, plot.end.x, tick / 6.0)
		p.draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), UiTheme.HAIRLINE)
		if tick % 2 == 0:
			var ago: int = roundi(window_s * (1.0 - tick / 6.0))
			p.write(Vector2(x - 24.0, at.end.y - 3.0), "now" if ago == 0 else "−%d s" % ago, UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_CENTER, 48.0)
	for i: int in TelemetryRecorder.DRIVES.size():
		var drive: StringName = TelemetryRecorder.DRIVES[i]
		var y: float = plot.position.y + (i + 0.5) * row
		var running: bool = p.station.recorder.is_running(number, drive)
		p.write(Vector2(at.position.x, y + 4.5), DRIVE_WORDS[drive], UiTheme.TEXT_COLOR if running else UiTheme.DIM_TEXT_COLOR)
		p.draw_line(Vector2(plot.position.x, y + row * 0.3), Vector2(plot.end.x, y + row * 0.3), UiTheme.PANEL_BORDER)
		_runs(p, Rect2(plot.position.x, y - row * 0.26, plot.size.x, row * 0.56), p.station.recorder.lane(number).runs[drive], from, now, now, UiTheme.DIM_TEXT_COLOR)
		p.write(Vector2(plot.end.x, y + 4.5), "%d%%" % roundi(p.station.recorder.duty(number, drive, window_s * 1000) * 100.0), UiTheme.TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_RIGHT, share_width)


## The contacts in columns: lamp, name and how long the reading has stood.
static func contact_list(p: StationPanel, at: Rect2, number: int, columns: int) -> void:
	var rows: int = ceili(float(CONTACTS.size()) / columns)
	var cell: Vector2 = Vector2(at.size.x / columns, at.size.y / rows)
	var now: int = p.station.recorder.now_ms()
	for i: int in CONTACTS.size():
		var corner: Vector2 = at.position + Vector2(floori(float(i) / rows) * cell.x, (i % rows) * cell.y)
		var id: StringName = CONTACTS[i][0]
		var on: bool = p.station.lane.sensor_reading(id, number) == "closed"
		var edges: Array = p.station.recorder.lane(number).edges.get(id, [])
		p.lamp(corner + Vector2(6.0, cell.y * 0.5), on)
		p.write(corner + Vector2(18.0, cell.y * 0.5 + 4.5), str(CONTACTS[i][1]), UiTheme.TEXT_COLOR if on else UiTheme.DIM_TEXT_COLOR)
		var stood: String = p.since_text(now - int((edges[-1] as Array)[0])) if edges.size() > 1 else "steady"
		p.write(corner + Vector2(0.0, cell.y * 0.5 + 4.5), stood, UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_RIGHT, cell.x - 14.0)


## The runs of a drive between two times, in the full height of `at`. A run that goes on is bright.
static func _runs(p: StationPanel, at: Rect2, runs: Array, from: int, to: int, now: int, color: Color) -> void:
	for run: Array in runs:
		var going: bool = int(run[1]) < 0
		var end: int = now if going else int(run[1])
		if end < from or int(run[0]) > to:
			continue
		var x0: float = lerpf(at.position.x, at.end.x, clampf(float(int(run[0]) - from) / (to - from), 0.0, 1.0))
		var x1: float = lerpf(at.position.x, at.end.x, clampf(float(end - from) / (to - from), 0.0, 1.0))
		p.draw_rect(Rect2(x0, at.position.y, maxf(1.0, x1 - x0), at.size.y), UiTheme.TEXT_COLOR if going else color)


## The trace of a contact between two times: a thick bar is closed, a hairline at the foot is open.
static func _trace(p: StationPanel, at: Rect2, edges: Array, from: int, to: int, now: int) -> void:
	for e: int in edges.size():
		var start: int = maxi(int((edges[e] as Array)[0]), from)
		var end: int = mini(int((edges[e + 1] as Array)[0]) if e + 1 < edges.size() else now, to)
		if end <= from or start >= to:
			continue
		var x0: float = lerpf(at.position.x, at.end.x, float(start - from) / (to - from))
		var x1: float = lerpf(at.position.x, at.end.x, float(end - from) / (to - from))
		if (edges[e] as Array)[1]:
			p.draw_rect(Rect2(x0, at.position.y, maxf(1.0, x1 - x0), at.size.y), UiTheme.TEXT_COLOR)
		else:
			p.draw_line(Vector2(x0, at.end.y - 1.0), Vector2(x1, at.end.y - 1.0), UiTheme.FAINT_COLOR)


## The drive whose movement works a contact, &"" for one that no drive works.
static func drive_of(contact: StringName) -> StringName:
	match String(contact).get_slice(".", 0):
		"table", "tower", "switch_cluster":
			return &"table"
		"sweep":
			return &"sweep"
		"elevator":
			return &"elevator"
	return &""


## One contact alone: its name, its reading and how long it has stood, its trace over the last `window_s`
## simulated seconds, and under it the runs of the drive that works it.
static func contact_trace(p: StationPanel, at: Rect2, number: int, contact: StringName, window_s: int) -> void:
	var now: int = p.station.recorder.now_ms()
	var from: int = now - window_s * 1000
	var edges: Array = p.station.recorder.lane(number).edges.get(contact, [])
	var closed: bool = p.station.lane.sensor_reading(contact, number) == "closed"
	p.lamp(at.position + Vector2(7.0, 7.0), closed, 11.0)
	var stood: String = "for %s" % StationPanel.since_text(now - int((edges[-1] as Array)[0])) if edges.size() > 1 else "since the start"
	var state: String = "%s %s" % ["closed" if closed else "open", stood]
	var wide: float = UiTheme.plate_font().get_string_size(state, HORIZONTAL_ALIGNMENT_LEFT, -1, StationPanel.SMALL).x
	p.write(at.position + Vector2(20.0, 12.0), PartNames.of(contact), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - wide - 32.0, UiTheme.bold_font())
	p.write(at.position + Vector2(at.size.x - wide, 12.0), state, UiTheme.DIM_TEXT_COLOR)
	var times: int = 0
	var closed_ms: int = 0
	for e: int in edges.size():
		var end: int = int((edges[e + 1] as Array)[0]) if e + 1 < edges.size() else now
		if (edges[e] as Array)[1] and end > from:
			closed_ms += end - maxi(int((edges[e] as Array)[0]), from)
			# The first entry is what the contact read when the session began. It closed before that.
			times += int(e > 0 and int((edges[e] as Array)[0]) >= from)
	p.write(at.position + Vector2(20.0, 29.0), "Closed %s in the last %d s, %.1f s in all" % ["once" if times == 1 else "%d times" % times, window_s, closed_ms / 1000.0], UiTheme.DIM_TEXT_COLOR)
	var drive: StringName = drive_of(contact)
	var plot: Rect2 = Rect2(at.position.x + 58.0, at.position.y + 40.0, at.size.x - 58.0, at.size.y - 58.0)
	_time_grid(p, plot, window_s, 6)
	var half: float = plot.size.y * (0.56 if drive != &"" else 0.9)
	p.write(Vector2(at.position.x, plot.position.y + half * 0.5 + 4.5), "Contact", UiTheme.DIM_TEXT_COLOR)
	_trace(p, Rect2(plot.position.x, plot.position.y + 1.0, plot.size.x, half - 3.0), edges, from, now, now)
	if drive != &"":
		var foot: Rect2 = Rect2(plot.position.x, plot.position.y + half + 3.0, plot.size.x, plot.size.y - half - 5.0)
		p.write(Vector2(at.position.x, foot.get_center().y + 4.5), DRIVE_WORDS[drive], UiTheme.DIM_TEXT_COLOR)
		_runs(p, foot, p.station.recorder.lane(number).runs[drive], from, now, now, UiTheme.FAINT_COLOR)


## Hairlines over the last `window_s` seconds, every second one with its time below.
static func _time_grid(p: StationPanel, plot: Rect2, window_s: int, parts: int) -> void:
	for tick: int in parts + 1:
		var x: float = lerpf(plot.position.x, plot.end.x, float(tick) / parts)
		p.draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), UiTheme.HAIRLINE)
		if tick % 2 == 0:
			var ago: int = roundi(window_s * (1.0 - float(tick) / parts))
			var align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_RIGHT if tick == parts else (HORIZONTAL_ALIGNMENT_LEFT if tick == 0 else HORIZONTAL_ALIGNMENT_CENTER)
			var left: float = x - (48.0 if tick == parts else (0.0 if tick == 0 else 24.0))
			p.write(Vector2(left, plot.end.y + 14.0), "now" if ago == 0 else "−%d s" % ago, UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, align, 48.0)


## The cycle under way, or the last one: {} before the first.
static func cycle_shown(p: StationPanel, number: int) -> Dictionary:
	var record: TelemetryRecorder.LaneRecord = p.station.recorder.lane(number)
	if record.cycle_start_ms >= 0:
		return {"start_ms": record.cycle_start_ms, "end_ms": p.station.recorder.now_ms(), "result": "", "running": true}
	if record.cycles.is_empty():
		return {}
	var last: Dictionary = record.cycles[-1]
	return {"start_ms": int(last["start_ms"]), "end_ms": int(last["start_ms"]) + int(last["duration_ms"]), "result": str(last["result"]), "running": false}


## The full cycle before the one that is shown, to compare it with. {} when there is none.
static func cycle_before(p: StationPanel, number: int) -> Dictionary:
	var cycles: Array[Dictionary] = p.station.recorder.lane(number).cycles
	var from: int = cycles.size() - (1 if p.station.recorder.lane(number).cycle_start_ms >= 0 else 2)
	for i: int in range(from, -1, -1):
		if str(cycles[i]["result"]).is_empty():
			return {"start_ms": int(cycles[i]["start_ms"]), "end_ms": int(cycles[i]["start_ms"]) + int(cycles[i]["duration_ms"])}
	return {}


## What ran when within one cycle: the five drives from the cycle's first second on, and under them the
## contacts. The thin line below a drive is the full cycle before, so a drive that came late or stayed
## out stands out. `contacts` are the contacts with a row of their own.
static func cycle_strip(p: StationPanel, at: Rect2, number: int, contacts: Array) -> void:
	var it: Dictionary = cycle_shown(p, number)
	if it.is_empty():
		p.write(at.position + Vector2(0.0, 14.0), "No cycle has run in this session.", UiTheme.DIM_TEXT_COLOR)
		return
	var past: Dictionary = cycle_before(p, number)
	var record: TelemetryRecorder.LaneRecord = p.station.recorder.lane(number)
	var now: int = p.station.recorder.now_ms()
	var span: int = maxi(int(it["end_ms"]) - int(it["start_ms"]), 4000)
	if not past.is_empty():
		span = maxi(span, int(past["end_ms"]) - int(past["start_ms"]))
	var from: int = it["start_ms"]
	var plot: Rect2 = Rect2(at.position.x + 84.0, at.position.y, at.size.x - 84.0, at.size.y - 18.0)
	var drive_row: float = plot.size.y / (TelemetryRecorder.DRIVES.size() * 1.35 + contacts.size()) * 1.35
	var contact_row: float = drive_row / 1.35
	var second: int = 1 if span < 9000 else (2 if span < 18000 else 5)
	for tick: int in range(0, ceili(span / 1000.0) + 1, second):
		var x: float = lerpf(plot.position.x, plot.end.x, tick * 1000.0 / span)
		if x > plot.end.x + 0.5:
			break
		p.draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), UiTheme.HAIRLINE)
		if x < plot.end.x - 14.0:
			p.write(Vector2(x - 20.0, at.end.y - 3.0), "%d s" % tick, UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_CENTER, 40.0)
	for i: int in TelemetryRecorder.DRIVES.size():
		var drive: StringName = TelemetryRecorder.DRIVES[i]
		var top: float = plot.position.y + i * drive_row
		var ran: Array = record.runs[drive].filter(func(run: Array) -> bool: return int(run[0]) <= int(it["end_ms"]) and (int(run[1]) < 0 or int(run[1]) >= from))
		p.write(Vector2(at.position.x, top + drive_row * 0.42 + 4.5), DRIVE_WORDS[drive], UiTheme.DIM_TEXT_COLOR if ran.is_empty() else UiTheme.TEXT_COLOR)
		_runs(p, Rect2(plot.position.x, top + drive_row * 0.14, plot.size.x * (int(it["end_ms"]) - from) / span, drive_row * 0.5), ran, from, it["end_ms"], now, UiTheme.TEXT_COLOR)
		if not past.is_empty():
			_runs(p, Rect2(plot.position.x, top + drive_row * 0.72, plot.size.x * (int(past["end_ms"]) - int(past["start_ms"])) / span, maxf(2.0, drive_row * 0.1)), record.runs[drive], past["start_ms"], past["end_ms"], now, UiTheme.FAINT_COLOR)
	for i: int in contacts.size():
		var id: StringName = contacts[i][0]
		var top: float = plot.position.y + TelemetryRecorder.DRIVES.size() * drive_row + i * contact_row
		p.write(Vector2(at.position.x, top + contact_row * 0.5 + 4.5), str(contacts[i][1]), UiTheme.DIM_TEXT_COLOR)
		_trace(p, Rect2(plot.position.x, top + contact_row * 0.22, plot.size.x * (int(it["end_ms"]) - from) / span, contact_row * 0.56), record.edges.get(id, []), from, it["end_ms"], now)
	# Where the cycle stands, or where it ended.
	var at_end: float = lerpf(plot.position.x, plot.end.x, float(int(it["end_ms"]) - from) / span)
	p.draw_line(Vector2(at_end, plot.position.y), Vector2(at_end, plot.end.y), UiTheme.TEXT_COLOR if it["running"] else UiTheme.DIM_TEXT_COLOR)


## A logic trace of every contact over the last `window_s` simulated seconds. Thick is closed. The row of
## `marked` stands on a plate.
static func timeline(p: StationPanel, at: Rect2, number: int, window_s: int, marked: StringName = &"") -> void:
	var now: int = p.station.recorder.now_ms()
	var from: int = now - window_s * 1000
	var plot: Rect2 = Rect2(at.position.x + 250.0, at.position.y, at.size.x - 330.0, at.size.y - 20.0)
	var row: float = plot.size.y / CONTACTS.size()
	for tick: int in 11:
		var x: float = lerpf(plot.position.x, plot.end.x, tick / 10.0)
		p.draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), UiTheme.HAIRLINE)
		if tick % 2 == 0:
			var ago: float = window_s * (1.0 - tick / 10.0)
			p.write(Vector2(x - 24.0, at.end.y - 3.0), "now" if ago == 0.0 else "−%d s" % roundi(ago), UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_CENTER, 48.0)
	for i: int in CONTACTS.size():
		var id: StringName = CONTACTS[i][0]
		var y: float = plot.position.y + (i + 0.5) * row
		var on: bool = p.station.lane.sensor_reading(id, number) == "closed"
		if id == marked:
			p.draw_rect(Rect2(at.position.x - 6.0, y - row * 0.46, plot.position.x - at.position.x, row * 0.92), UiTheme.PLATE_HOVER)
			p.draw_rect(Rect2(at.position.x - 6.0, y - row * 0.46, 2.0, row * 0.92), UiTheme.ACCENT)
		p.lamp(Vector2(at.position.x + 6.0, y), on)
		p.write(Vector2(at.position.x + 20.0, y + 4.5), PartNames.of(id), UiTheme.TEXT_COLOR if on or id == marked else UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_LEFT, 222.0)
		_trace(p, Rect2(plot.position.x, y - row * 0.26, plot.size.x, row * 0.52), p.station.recorder.lane(number).edges.get(id, []), from, now, now)
		p.write(Vector2(plot.end.x, y + 4.5), "closed" if on else "open", UiTheme.TEXT_COLOR if on else UiTheme.DIM_TEXT_COLOR, StationPanel.SMALL, HORIZONTAL_ALIGNMENT_RIGHT, at.end.x - plot.end.x)
