class_name PinLamps
extends Control
## Ten lamps in the triangle of the pins, as on a masking unit. They light up one after the other while
## an answer is on its way.

const STEP_S: float = 0.09
## Pins 1 to 10 seen from the bowler: column in half spacings, row from the head pin back.
const SPOTS: Array[Vector2] = [
	Vector2(3, 3), Vector2(2, 2), Vector2(4, 2), Vector2(1, 1), Vector2(3, 1), Vector2(5, 1), Vector2(0, 0), Vector2(2, 0), Vector2(4, 0), Vector2(6, 0),
]

var _lit: int = 0
var _age: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(28.0, 20.0)
	mouse_filter = MOUSE_FILTER_IGNORE
	size_flags_vertical = SIZE_SHRINK_CENTER


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_age += delta / maxf(0.001, Engine.time_scale)
	if _age >= STEP_S:
		_age = 0.0
		_lit = (_lit + 1) % 14
		queue_redraw()


func _draw() -> void:
	for pin: int in 10:
		var on: bool = pin <= _lit and _lit < 13
		Ink.disc(self, Vector2(3.0 + SPOTS[pin].x * 3.6, 3.0 + SPOTS[pin].y * 4.8), 2.0, UiTheme.ACCENT if on else UiTheme.PANEL_BORDER)
