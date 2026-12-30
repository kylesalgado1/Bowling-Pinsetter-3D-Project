extends RefCounted
## Clip one virtual meter to an accessible branch. The player can close F,
## walk back to the cycle controls and return to the same two jacks.
const Meter := preload("res://scripts/interaction/virtual_meter.gd")
const DURATION_MS := 60000
var mount: StringName
var id: StringName
var number := 0
var ccw := false
var red := 0
var black := 5
var running := false
var low := INF
var high := -INF
var _lane: LaneController
var _session := 0
var _until := 0
var _probe := Meter.new()


func start(station: RefCounted, positive: int, common: int) -> void:
	_lane = station.lane
	number = station.number
	id = station.id
	mount = station.mount
	ccw = station.ccw
	red = positive
	black = common
	low = INF
	high = -INF
	_session = _lane.machine(number).get_instance_id()
	_until = _lane.machine(number).clock_ms + DURATION_MS
	running = true
	sample()


func at_mount(station: RefCounted) -> bool:
	return station.mount == mount and station.lane == _lane and _current()


func matches(station: RefCounted) -> bool:
	return at_mount(station) and station.number == number and station.id == id and station.ccw == ccw


func _current() -> bool:
	return is_instance_valid(_lane) and _lane.pair != null and _lane.machine(number).get_instance_id() == _session


func sample() -> void:
	if not _current() or _lane.machine(number).clock_ms >= _until:
		running = false
		return
	_probe.sample(_lane,number,id,ccw)
	var value := _probe.potential(red) - _probe.potential(black)
	if not is_finite(value):
		return
	if _probe.ac:
		value = absf(value)
	low = minf(value, low)
	high = maxf(value, high)


func summary() -> String:
	var range_text := "FLOAT" if low == INF else "MIN %.2f   MAX %.2f V" % [low,high]
	return "%s   %s – %s    %s" % ["REC" if running else "LOG", _probe.names[red], _probe.names[black], range_text]
