class_name CrosshairDot
extends Control
## The mechanic's aiming dot at the centre of the view (MechanicHud sets its state each frame).
## Display only. States:
## - STATE_IDLE: a small light dot (nothing to use under it);
## - STATE_INTERACT: a larger dot with a highlighted ring (a part or control to select);
## - STATE_GRAB: the ring in the grab colour (something the hand can take);
## - STATE_OUT_OF_REACH: a dimmed dot (something usable, but beyond arm's reach);
## - STATE_HOLDING: the grab colour, filled (the hand holds an item).

const STATE_IDLE: StringName = &"idle"
const STATE_INTERACT: StringName = &"interact"
const STATE_GRAB: StringName = &"grab"
const STATE_OUT_OF_REACH: StringName = &"out_of_reach"
const STATE_HOLDING: StringName = &"holding"
const SIZE_PX: float = 32.0
const IDLE_COLOR: Color = Color(1.0, 1.0, 1.0, 0.85)
const INTERACT_COLOR: Color = Color(0.4, 0.8, 1.0, 1.0)
const GRAB_COLOR: Color = Color(1.0, 0.72, 0.2, 1.0)
const DIM_COLOR: Color = Color(1.0, 1.0, 1.0, 0.3)
const SHADOW_COLOR: Color = Color(0.0, 0.0, 0.0, 0.55)

var state: StringName = STATE_IDLE


func _ready() -> void:
	custom_minimum_size = Vector2(SIZE_PX, SIZE_PX)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_state(new_state: StringName) -> void:
	if new_state == state:
		return
	state = new_state
	queue_redraw()


## Radius of the centre dot in this state (pixels).
func dot_radius() -> float:
	match state:
		STATE_INTERACT, STATE_GRAB:
			return 4.0
		STATE_HOLDING:
			return 5.0
		STATE_OUT_OF_REACH:
			return 2.5
	return 3.0


## Colour of the dot in this state.
func dot_color() -> Color:
	match state:
		STATE_INTERACT:
			return INTERACT_COLOR
		STATE_GRAB, STATE_HOLDING:
			return GRAB_COLOR
		STATE_OUT_OF_REACH:
			return DIM_COLOR
	return IDLE_COLOR


func has_ring() -> bool:
	return state == STATE_INTERACT or state == STATE_GRAB


func _draw() -> void:
	var center: Vector2 = size * 0.5
	var radius: float = dot_radius()
	draw_circle(center, radius + 1.2, SHADOW_COLOR)
	draw_circle(center, radius, dot_color())
	if has_ring():
		draw_arc(center, 11.0, 0.0, TAU, 40, SHADOW_COLOR, 3.5, true)
		draw_arc(center, 11.0, 0.0, TAU, 40, dot_color(), 2.0, true)
