extends StationPanel
## 6 Log, the maintenance history: stops, codes, repair steps, restart tests and changes of the clock.
## Every line has the simulated time and the wall clock. The sheet scrolls with the wheel.
##
## The assistant can put the past stops of one lane first (`about` is "stops"): each with its code, when it
## was and how it ended, over every session the backend has kept.

const LINE: float = 22.0
const STOPS: String = "stops"
const STOP_LINE: float = 38.0
const LOG_HEIGHT: float = 230.0
const STOPS_HEIGHT: float = 326.0
## A new stop reaches the history with the next batch of entries.
const LOOK_AGAIN_S: float = 5.0
const MONTHS: PackedStringArray = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

var _skip: int = 0
var _list: StopList = null
var _look_in: float = 0.0


func _init() -> void:
	title = "Log"
	open_height = LOG_HEIGHT


func subtitle() -> String:
	if about == STOPS:
		return "Stops of lane %02d" % station.number()
	return "Lane %02d" % station.chosen_lane if station.chosen_lane > 0 else "All lanes"


func _about_changed() -> void:
	open_height = STOPS_HEIGHT if about == STOPS else LOG_HEIGHT
	_skip = 0
	if about == STOPS and _list == null:
		_list = StopList.new()
		_list.changed.connect(queue_redraw)
		add_child(_list)
	_look_in = 0.0


func _process(delta: float) -> void:
	super(delta)
	if about != STOPS or not is_visible_in_tree():
		return
	_look_in -= delta / maxf(0.001, Engine.time_scale)
	if _look_in <= 0.0 or _list.lane != station.number():
		_look_in = LOOK_AGAIN_S
		_list.look(station.number())


func rail_text() -> String:
	return str(mini(999, station.recorder.events.size()))


func reading() -> String:
	if about == STOPS:
		return "Lane %02d  ·  %s" % [station.number(), _list.by_code() if not _list.stops.is_empty() else "no stop"]
	var last: Array[Dictionary] = station.recorder.history(1, station.chosen_lane)
	return event_words(last[0]) if not last.is_empty() else "nothing yet"


## One history entry in words. Only names from the repository's data are used.
static func event_words(event: Dictionary) -> String:
	match str(event["kind"]):
		"session":
			return "Session: %s, %s" % [Config.MODE_TITLES.get(StringName(str(event["mode"])), str(event["mode"])), str(event["level"])]
		"state":
			return MechanicUiText.state_name(StringName(str(event["to"])))
		"fault":
			return "Code %s  %s" % [event["code"], MechanicUiText.display_title(str(event["code"]))]
		"step":
			return "Step validated for %s: %s" % [event["code"], str(event["step_id"]).replace("_", " ")]
		"verification":
			return "Restart test for %s: %s" % [event["code"], event["status"]]
		"cycle_stopped":
			return "Cycle cut short after %.1f s" % (int(event["duration_ms"]) / 1000.0)
		"clock":
			return "Simulation paused" if event["paused"] else "Simulation at %.2f× speed" % float(event["rate"])
	return str(event["kind"])


static func event_status(event: Dictionary) -> StringName:
	match str(event["kind"]):
		"fault":
			return UiTheme.FAULT
		"step":
			return UiTheme.MAINTENANCE
		"verification":
			return {"passed": UiTheme.OPERATIONAL, "failed": UiTheme.FAULT}.get(str(event["status"]), UiTheme.MAINTENANCE)
		"cycle_stopped":
			return UiTheme.WARNING
		"state":
			return UiTheme.OPERATIONAL if event["to"] == "running" else UiTheme.WARNING
	return &""


## "24 Dec 03:30"
static func day_text(at: float) -> String:
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var day: Dictionary = Time.get_datetime_dict_from_unix_time(int(at) + bias)
	return "%d %s %02d:%02d" % [day["day"], MONTHS[int(day["month"]) - 1], day["hour"], day["minute"]]


## How a stop ended: [status, words]. Only a passed restart test counts as a repair.
static func outcome(stop: Dictionary) -> Array:
	if int(stop["repaired_ms"]) >= 0:
		return [UiTheme.OPERATIONAL, "repaired after %s" % since_text(int(stop["repaired_ms"]))]
	return [UiTheme.FAULT, "not repaired yet"] if stop["here"] else [UiTheme.OFFLINE, "no repair recorded"]


static func _title_of(stop: Dictionary) -> String:
	var short: String = MechanicUiText.display_title(str(stop["code"]))
	return short if not short.is_empty() else str(stop["title"])


## One line on what the list is: every session or this one, and how often each code stands in it.
func _list_words() -> String:
	if not _list.known:
		return "Looking it up"
	if _list.stops.is_empty():
		return "No stop is recorded" if _list.whole else "No stop in this session. The history of the others is away"
	if not _list.whole:
		return "This session only, the history is away: %s" % _list.by_code()
	return "%s: %s" % ["The latest %d stops" % _list.stops.size() if _list.more else "Every session", _list.by_code()]


func _draw_stops(at: Rect2, line: float) -> void:
	write(at.position + Vector2(0.0, 11.0), _list_words(), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x)
	rule(at.position.y + 20.0, at.position.x, at.end.x, UiTheme.PANEL_BORDER)
	var wide: bool = line < STOP_LINE
	for i: int in floori((at.size.y - 24.0 - (18.0 if wide else 0.0)) / line):
		if _skip + i >= _list.stops.size():
			break
		var stop: Dictionary = _list.stops[_skip + i]
		var ended: Array = outcome(stop)
		var top: float = at.position.y + 26.0 + i * line
		UiTheme.draw_status(self, Vector2(at.position.x + 7.0, top + 9.0), 6.0, StringName(str(ended[0])))
		write(Vector2(at.position.x + 22.0, top + 14.0), str(stop["code"]), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
		var when: String = "%s  ·  %s" % [day_text(float(stop["at"])), ended[1]]
		if wide:
			write(Vector2(at.position.x + 64.0, top + 13.5), day_text(float(stop["at"])), UiTheme.DIM_TEXT_COLOR)
			write(Vector2(at.position.x + 170.0, top + 13.5), str(ended[1]), UiTheme.TEXT_COLOR)
			write(Vector2(at.position.x + 330.0, top + 13.5), _title_of(stop), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 330.0)
		else:
			write(Vector2(at.position.x + 58.0, top + 13.5), _title_of(stop), UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 58.0)
			write(Vector2(at.position.x + 58.0, top + 29.0), when, UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.size.x - 58.0)
	if wide:
		write(Vector2(at.position.x, at.end.y), "Wheel scrolls  ·  [,] and [.] choose the lane  ·  a repair counts once a restart test has passed", UiTheme.DIM_TEXT_COLOR)


func _draw_panel(at: Rect2) -> void:
	if about == STOPS:
		_draw_stops(at, STOP_LINE)
		return
	var rows: Array[Dictionary] = station.recorder.history(floori(at.size.y / LINE), station.chosen_lane)
	for i: int in rows.size():
		var y: float = at.position.y + (i + 0.5) * LINE
		_line(Rect2(at.position.x, y, at.size.x, LINE), rows[i], false)


func _line(at: Rect2, event: Dictionary, wide: bool) -> void:
	var y: float = at.position.y
	var x: float = at.position.x
	write(Vector2(x, y + 4.5), clock_text(int(event["ms"])), UiTheme.DIM_TEXT_COLOR)
	x += 56.0
	if wide:
		write(Vector2(x, y + 4.5), wall_text(event["at"]), UiTheme.DIM_TEXT_COLOR)
		x += 80.0
	write(Vector2(x, y + 4.5), "%02d" % event["lane"] if int(event["lane"]) > 0 else "—", UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
	x += 24.0
	var status: StringName = event_status(event)
	if status != &"":
		UiTheme.draw_status(self, Vector2(x + 6.0, y), 5.5, status)
	x += 20.0
	write(Vector2(x, y + 4.5), event_words(event), UiTheme.TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_LEFT, at.end.x - x)


func _draw_sheet(at: Rect2) -> void:
	if about == STOPS:
		_draw_stops(at, 24.0)
		return
	var columns: Array[Array] = [["Simulated", 0.0], ["Clock", 56.0], ["Lane", 136.0], ["Entry", 180.0]]
	for column: Array in columns:
		write(at.position + Vector2(float(column[1]) + (10.0 if column[0] == "Clock" else 0.0), 12.0), str(column[0]), UiTheme.DIM_TEXT_COLOR)
	rule(at.position.y + 20.0, at.position.x, at.end.x, UiTheme.PANEL_BORDER)
	var count: int = floori((at.size.y - 52.0) / LINE)
	var rows: Array[Dictionary] = station.recorder.history(count, station.chosen_lane, _skip)
	if rows.is_empty() and _skip > 0:
		_skip = 0
	for i: int in rows.size():
		_line(Rect2(at.position.x + 10.0, at.position.y + 34.0 + i * LINE, at.size.x - 10.0, LINE), rows[i], true)
	write(Vector2(at.position.x, at.end.y), "Wheel scrolls  ·  [,] and [.] choose the lane", UiTheme.DIM_TEXT_COLOR)
	write(Vector2(at.position.x, at.end.y), "%d entries kept, newest first" % station.recorder.events.size(), UiTheme.DIM_TEXT_COLOR, SMALL, HORIZONTAL_ALIGNMENT_RIGHT, at.size.x)


func _gui_input(event: InputEvent) -> void:
	var wheel: InputEventMouseButton = event as InputEventMouseButton
	if shown != SHEET or wheel == null or not wheel.pressed:
		return
	if wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_skip = mini(_skip + 3, maxi(0, (_list.stops.size() if about == STOPS else station.recorder.events.size()) - 5))
	elif wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
		_skip = maxi(0, _skip - 3)
	else:
		return
	accept_event()
	queue_redraw()
