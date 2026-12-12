class_name TestCoreClock
extends Node
## Test support: measures how far the core's clock moved while a scene test ran. The game clock
## drives the core (LaneController: physics steps sent to LanePair.advance_time_ms, flushed at
## least every 100 ms and before every input), so the core's watchdogs (EL 5 s, EJ 6 s) and the BA
## wait run on the same time as the scene's motion. This node never advances the core itself: a
## lane of a LanePair refuses LaneSimulation.advance_time, and a second clock would run the core
## twice as fast as the scene.

var lane: LaneController = null
## Milliseconds the core's clock advanced since attach (across a new lane or a load: only forward
## moves count).
var advanced_ms: int = 0
var _last_clock_ms: int = -1


static func attach(parent: Node, lane_controller: LaneController) -> TestCoreClock:
	var clock: TestCoreClock = TestCoreClock.new()
	clock.name = "TestCoreClock"
	clock.lane = lane_controller
	clock.process_physics_priority = 100
	parent.add_child(clock)
	return clock


func _physics_process(_delta: float) -> void:
	if lane == null or lane.pair == null:
		return
	var now: int = lane.clock_ms()
	if _last_clock_ms >= 0 and now > _last_clock_ms:
		advanced_ms += now - _last_clock_ms
	_last_clock_ms = now
