extends StationPanel
## 4 Faults: the open cases. A case is opened by a code and closed by a verified restart, not by a
## cleared display. The sheet shows one case with what the difficulty level allows: AssistanceFilter
## decides that, and an unconfirmed cause is always called suspected.


func _init() -> void:
	title = "Faults"
	open_height = 248.0


func subtitle() -> String:
	var open: int = _cases().size()
	return "none open" if open == 0 else ("1 open case" if open == 1 else "%d open cases" % open)


func rail_status() -> StringName:
	var statuses: Array[StringName] = []
	for n: int in _cases():
		statuses.append(station.status_of(n))
	for n: int in _unverified():
		statuses.append(station.status_of(n))
	return MachineStatus.worst(statuses) if not statuses.is_empty() else &""


func rail_text() -> String:
	return "0"


func _cases() -> Array[int]:
	var result: Array[int] = []
	for n: int in range(1, 5):
		if station.lane.is_case_open(n) or not station.lane.displayed_code(n).is_empty():
			result.append(n)
	return result


## Lanes that were restarted, but whose repair has not passed its check yet.
func _unverified() -> Array[int]:
	var result: Array[int] = []
	for n: int in range(1, 5):
		if not station.lane.is_case_open(n) and station.lane.verification_status(n) == DiagnosticEngine.STATUS_PENDING:
			result.append(n)
	return result


func _code(n: int) -> String:
	var code: String = station.lane.displayed_code(n)
	return code if not code.is_empty() else station.lane.case_code(n)


## The history entry that raised the lane's code, or {}.
func _raised(n: int) -> Dictionary:
	var code: String = _code(n)
	for i: int in range(station.recorder.events.size() - 1, -1, -1):
		var event: Dictionary = station.recorder.events[i]
		if int(event["lane"]) == n and event["kind"] == "fault" and event["code"] == code:
			return event
	return {}


func _open_words(n: int) -> String:
	var event: Dictionary = _raised(n)
	if event.is_empty():
		return "open since before this session"
	return "open %s  ·  since %s" % [since_text(station.recorder.now_ms() - int(event["ms"])), wall_text(event["at"])]


func _progress(n: int) -> String:
	var done: int = 0
	var best: Dictionary = {}
	for entry: Dictionary in station.lane.repair_progress(n):
		if best.is_empty() or int(entry["completed"]) > done:
			best = entry
			done = int(entry["completed"])
	if best.is_empty():
		return "no documented steps"
	return "%d of %d steps validated" % [done, int(best["total"])] if done > 0 else "no step validated yet"


func _draw_panel(at: Rect2) -> void:
	var open: Array[int] = _cases()
	if open.is_empty():
		_all_clear(at)
		return
	var row: float = at.size.y / 2.0
	for i: int in mini(open.size(), 2):
		var n: int = open[i]
		var y: float = at.position.y + i * row
		window(Rect2(at.position.x, y, 52.0, 34.0), _code(n))
		write(Vector2(at.position.x + 64.0, y + 13.0), "Lane %02d" % n, UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
		write_status(Vector2(at.position.x + 134.0, y + 8.0), station.status_of(n), SMALL)
		write(Vector2(at.position.x + 64.0, y + 31.0), _open_words(n), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 64.0)
		write_wrapped(Vector2(at.position.x, y + 36.0), MechanicUiText.display_title(_code(n), station.lane.machine(n).monitors.load_ms), at.size.x, UiTheme.TEXT_COLOR, SMALL, 2)
		write(Vector2(at.position.x, y + 86.0), _progress(n), UiTheme.DIM_TEXT_COLOR)
		if i == 0:
			rule(y + row - 5.0, at.position.x, at.end.x)
	if open.size() > 2:
		write(Vector2(at.position.x, at.end.y), "%d more  ·  [=] shows all" % (open.size() - 2), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, at.size.x)


func _all_clear(at: Rect2) -> void:
	var left: Array[int] = _unverified()
	write_status(at.position + Vector2(0.0, 12.0), UiTheme.OPERATIONAL if left.is_empty() else station.status_of(left[0]))
	write(at.position + Vector2(20.0, 36.0), "No open case on lanes 01 to 04." if left.is_empty()
			else "Lane %02d: %s not verified yet." % [left[0], station.lane.case_code(left[0])], UiTheme.DIM_TEXT_COLOR)
	rule(at.position.y + 52.0, at.position.x, at.end.x)
	write(at.position + Vector2(0.0, 70.0), "Last verified repairs", UiTheme.DIM_TEXT_COLOR)
	var y: float = at.position.y + 92.0
	for event: Dictionary in station.recorder.history(400):
		if event["kind"] == "verification" and event["status"] == "passed" and y < at.end.y:
			write(Vector2(at.position.x, y), "Lane %02d  ·  %s  ·  %s" % [event["lane"], event["code"], wall_text(event["at"])], UiTheme.TEXT_COLOR)
			y += 20.0
	if y < at.position.y + 100.0:
		write(Vector2(at.position.x, y), "None this session", UiTheme.TEXT_COLOR)


func _draw_sheet(at: Rect2) -> void:
	var open: Array[int] = _cases()
	if open.is_empty():
		_all_clear(at)
		return
	var n: int = station.number() if open.has(station.number()) else open[0]
	var list: float = 300.0
	for i: int in open.size():
		var lane_number: int = open[i]
		var box: Rect2 = Rect2(at.position.x, at.position.y + i * 84.0, list, 76.0)
		draw_rect(box, UiTheme.CELL_COLOR)
		Ink.outline(self, box, UiTheme.ACCENT if lane_number == n else UiTheme.PANEL_BORDER)
		window(Rect2(box.position + Vector2(10.0, 10.0), Vector2(56.0, 38.0)), _code(lane_number))
		write(box.position + Vector2(78.0, 24.0), "Lane %02d" % lane_number, UiTheme.TEXT_COLOR, 16, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
		write_status(box.position + Vector2(78.0, 41.0), station.status_of(lane_number), SMALL)
		write(box.position + Vector2(10.0, 66.0), _open_words(lane_number), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, list - 20.0)
	_case(Rect2(at.position.x + list + 28.0, at.position.y, at.size.x - list - 28.0, at.size.y), n)


func _case(at: Rect2, n: int) -> void:
	var code: String = _code(n)
	var shown_facts: Dictionary = station.lane.context_snapshot({}, n)
	var permitted: Dictionary = shown_facts["permissions"]
	var y: float = at.position.y
	write(Vector2(at.position.x, y + 16.0), "Lane %02d  ·  Code %s" % [n, code], UiTheme.TEXT_COLOR, 20, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
	y += 24.0
	y += write_wrapped(Vector2(at.position.x, y), MechanicUiText.display_title(code, station.lane.machine(n).monitors.load_ms), at.size.x, UiTheme.TEXT_COLOR, 15, 3) + 6.0
	var entry: Dictionary = Config.core_data().error_codes.get(code, {})
	if entry.has("source"):
		write(Vector2(at.position.x, y + 12.0), "Source: " + MechanicUiText.citation(entry["source"]), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x)
		y += 24.0
	y = _facts(at, y, n, shown_facts)
	var confirmed: Variant = shown_facts["confirmed_root_cause"]
	if confirmed is Dictionary:
		y = _section(at, y, "Confirmed cause")
		y += write_wrapped(Vector2(at.position.x, y), MechanicUiText.cause_description(str(confirmed["code"]), str(confirmed["cause_id"])), at.size.x, UiTheme.TEXT_COLOR, SMALL, 3) + 8.0
	elif not (shown_facts["suspected_causes"] as Array).is_empty() and bool(permitted["highlight_suspects"]):
		y = _section(at, y, "Suspected causes, from the manual's list")
		for suspect: Dictionary in shown_facts["suspected_causes"]:
			if y > at.end.y - 40.0:
				break
			y += write_wrapped(Vector2(at.position.x, y), "·  " + MechanicUiText.cause_description(str(suspect["code"]), str(suspect["cause_id"])), at.size.x, UiTheme.TEXT_COLOR, SMALL, 2) + 3.0
		y += 6.0
	if bool(permitted["step_guidance"]):
		_steps(at, y, n, code, shown_facts["completed_steps"])
	elif y < at.end.y - 40.0:
		y = _section(at, y, "Repair")
		write(Vector2(at.position.x, y + 13.0), "Steps are not shown at this difficulty until the cause is confirmed.", UiTheme.DIM_TEXT_COLOR)


func _section(at: Rect2, y: float, words: String) -> float:
	heading(Rect2(at.position.x, y, at.size.x, 14.0), words)
	return y + 20.0


func _facts(at: Rect2, y: float, n: int, shown_facts: Dictionary) -> float:
	y = _section(at, y, "Known so far")
	var facts: Array[Array] = [["Machine", MechanicUiText.machine_status(station.lane, n)], ["Isolated", "yes" if station.lane.is_isolated(n) else "no"], ["Repair", _progress(n)], ["Restart test", str(shown_facts["verification_status"]).capitalize()]]
	for i: int in facts.size():
		var x: float = at.position.x + (i % 2) * at.size.x * 0.5
		var line: float = y + 13.0 + floori(i / 2.0) * 20.0
		write(Vector2(x, line), str(facts[i][0]), UiTheme.DIM_TEXT_COLOR)
		write(Vector2(x + 84.0, line), str(facts[i][1]), UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x * 0.5 - 92.0)
	y += 46.0
	for seen: Dictionary in (shown_facts["inspected_components"] as Array).slice(0, 4):
		var words: PackedStringArray = PackedStringArray()
		for field: String in seen["observed"]:
			words.append("%s %s" % [field.replace("_", " "), MechanicUiText.value_text(seen["observed"][field]).replace("_", " ")])
		write(Vector2(at.position.x, y + 13.0), "Inspected %s: %s" % [ComponentRegistry.display_name(StringName(str(seen["component_id"]))), ", ".join(words)], UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x)
		y += 20.0
	return y + 8.0


func _steps(at: Rect2, y: float, n: int, code: String, completed: Array) -> void:
	var done: Dictionary[String, bool] = {}
	for step: Dictionary in completed:
		done["%s/%s" % [step["procedure_id"], step["step_id"]]] = true
	for procedure: Dictionary in station.lane.procedures(code):
		if y > at.end.y - 60.0:
			write(Vector2(at.position.x, at.end.y), "The repair guide has the other procedures  [I]", UiTheme.DIM_TEXT_COLOR)
			return
		y = _section(at, y, str(procedure.get("title", procedure["procedure_id"])))
		for step: Dictionary in procedure.get("steps", []):
			if y > at.end.y - 34.0:
				break
			var ticked: bool = done.has("%s/%s" % [procedure["procedure_id"], step["step_id"]])
			lamp(Vector2(at.position.x + 6.0, y + 9.0), ticked)
			y += write_wrapped(Vector2(at.position.x + 20.0, y), str(step.get("description", "")), at.size.x - 20.0, UiTheme.DIM_TEXT_COLOR if ticked else UiTheme.TEXT_COLOR, SMALL, 3) + 4.0
		y += 6.0
