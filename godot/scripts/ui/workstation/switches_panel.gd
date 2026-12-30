extends StationPanel
## 5 Switches, the sensor monitor: every contact as the controller reads it. The sheet is a logic trace.
##
## The assistant can put one contact first (`about`). It then stands above the others with its trace.

const Figures = preload("res://scripts/ui/workstation/lane_figures.gd")
const LIST_HEIGHT: float = 288.0
const FIRST_HEIGHT: float = 122.0
const WINDOW_S: int = 30


func _init() -> void:
	title = "Switches"
	open_height = LIST_HEIGHT
	rate = 10.0


func subtitle() -> String:
	return "Lane %02d" % station.number()


func rail_text() -> String:
	return str(_closed())


func reading() -> String:
	if not about.is_empty():
		return "Lane %02d  ·  %s %s" % [station.number(), PartNames.of(StringName(about)), station.lane.sensor_reading(StringName(about), station.number())]
	return "Lane %02d  ·  %d of %d closed" % [station.number(), _closed(), Figures.CONTACTS.size()]


func _closed() -> int:
	var on: int = 0
	for contact: Array in Figures.CONTACTS:
		on += int(station.lane.sensor_reading(contact[0], station.number()) == "closed")
	return on


func _about_changed() -> void:
	open_height = LIST_HEIGHT + (FIRST_HEIGHT if not about.is_empty() else 0.0)


func _draw_panel(at: Rect2) -> void:
	if not about.is_empty():
		Figures.contact_trace(self, Rect2(at.position, Vector2(at.size.x, FIRST_HEIGHT - 16.0)), station.number(), StringName(about), WINDOW_S)
		at = at.grow_side(SIDE_TOP, -FIRST_HEIGHT)
		rule(at.position.y - 6.0, at.position.x, at.end.x, UiTheme.PANEL_BORDER)
	Figures.contact_list(self, Rect2(at.position, at.size - Vector2(0.0, 24.0)), station.number(), 2)
	rule(at.end.y - 17.0, at.position.x, at.end.x)
	lamp(Vector2(at.position.x + 6.0, at.end.y - 4.0), true)
	write(Vector2(at.position.x + 18.0, at.end.y), "closed", UiTheme.DIM_TEXT_COLOR)
	lamp(Vector2(at.position.x + 78.0, at.end.y - 4.0), false)
	write(Vector2(at.position.x + 90.0, at.end.y), "open", UiTheme.DIM_TEXT_COLOR)


func _draw_sheet(at: Rect2) -> void:
	heading(Rect2(at.position, Vector2(at.size.x, 14.0)), "Lane %02d contacts over the last %d simulated seconds. A thick bar is closed" % [station.number(), WINDOW_S])
	at = at.grow_side(SIDE_TOP, -26.0)
	# A pin holder's switch has no row in the trace of all contacts.
	if not about.is_empty() and not Figures.CONTACTS.any(func(contact: Array) -> bool: return contact[0] == StringName(about)):
		Figures.contact_trace(self, Rect2(at.position, Vector2(at.size.x, 96.0)), station.number(), StringName(about), WINDOW_S)
		at = at.grow_side(SIDE_TOP, -112.0)
	Figures.timeline(self, at, station.number(), WINDOW_S, StringName(about))
