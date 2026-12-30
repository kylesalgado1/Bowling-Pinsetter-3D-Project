extends Node
## Run with --headless --fixed-fps 120 res://tools/benchmark_hall.tscn.
## Consecutive tick timestamps include the whole headless main loop.
## No direct controller clock advances, incident injection or scene resets.

const HZ := 120
const FRAMES := 60 * HZ
const SEED_VALUE := 4201
const MAIN := preload("res://scenes/bowling_center/main.tscn")

var hall: BowlingCenter
var lanes: LaneController
var service: AcceleratorJam
var tool: RigidBody3D
var start_ids: Array[PackedInt64Array] = []
var samples := PackedInt64Array()
var tick := -HZ
var previous_us := 0
var native := false
var jam_tick := -1
var trip_tick := -1
var stall_current := 0.0
var grips := [0, 0]
var returned := 0
var problems := PackedStringArray()


func _ready() -> void:
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.rng_seed = SEED_VALUE
	hall = MAIN.instantiate() as BowlingCenter
	add_child(hall)
	UiRoot.find(get_tree()).close_all()
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), SEED_VALUE)
	service = lanes.service_for(3)
	native = lanes.second_pair.link.drum != null
	hall.lane.ball_return.ball_on_rack.connect(func(_ball: BowlingBall) -> void: returned += 1)
	samples.resize(FRAMES)
	for view: PinsetterView in hall.lane.views:
		start_ids.append(_inventory(view.deck))


func _inventory(deck: PinDeck) -> PackedInt64Array:
	var ids := PackedInt64Array()
	for pin: Pin in deck.pins:
		if is_instance_valid(pin) and pin.get_parent() == deck and pin.is_inside_tree() and not pin.is_queued_for_deletion():
			ids.append(pin.get_instance_id())
	ids.sort()
	return ids


func _check(condition: bool, reason: String) -> void:
	if not condition:
		problems.append("tick %d  %s" % [tick, reason])


func _toggle_pair() -> void:
	for number: int in [3, 4]:
		var id := ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)
		var reason := hall.controls.operate(id)
		_check(reason.is_empty(), "STOP/RUN %d  %s" % [number, reason])


func _clear() -> void:
	_check(service._wedged == tool, "dropped tool must be the obstruction")
	_check(lanes.second_pair.displayed_codes() == PackedStringArray(["BA", "BA"]), "no paired BA")
	_check(lanes.pair.displayed_codes() == PackedStringArray(["", ""]), "unrelated pair interrupted")
	_toggle_pair()
	_check(lanes.second_pair.link.all_stopped(), "both switches required")
	var player: PlayerController = hall.services.player
	_check(player.set_role(PlayerController.ROLE_MECHANIC).is_empty(), "mechanic role refused")
	# Bench service through the sandbox action, omitting walk and camera time.
	var interaction: InteractionSystem = hall.services.interaction
	_check(interaction.select(ComponentRegistry.mounted_id(AcceleratorJam.ASSEMBLY, 3)), "selection failed")
	var result := interaction.perform(AcceleratorJam.CLEAR)
	_check(result.allowed and hall.services.hand.held == tool, "tool removal failed  " + result.reason)


func _physics_process(delta: float) -> void:
	if tick >= 0:
		var now := Time.get_ticks_usec()
		if tick > 0:
			samples[tick - 1] = now - previous_us
		previous_us = now
		if tick == FRAMES:
			_report()
			return
		_run_tick(delta)
	tick += 1


func _run_tick(delta: float) -> void:
	var far := lanes.second_pair.link
	if lanes.pair.link.grip_n > 0.0:
		grips[0] += 1
	if far.grip_n > 0.0:
		grips[1] += 1
	if far.blocked():
		if jam_tick < 0:
			jam_tick = tick
		stall_current = maxf(stall_current, far.drum_current)
	if far.thermal_open() and trip_tick < 0:
		trip_tick = tick
	match tick:
		0:
			_check(is_equal_approx(delta, 1.0 / HZ), "expected 120 Hz")
			_check(hall.lane.bowler.throw_ball(0.75), "first delivery refused")
			for number: int in [2, 3, 4]:
				var reason := hall.lane.request_set(number)
				_check(reason.is_empty(), "rack %d  %s" % [number, reason])
			_check(hall.lane.ball_return.feed_spare(4), "lane 04 feed refused")
		12 * HZ:
			_check(far.belt_speed > 0.0, "unpowered drum")
			tool = StuckObject.build_debris("tool")
			hall.lane.add_child(tool)
			tool.global_transform = Transform3D(Basis(Vector3.UP, 0.90), service._drum + Vector3.BACK * 0.32)
		18 * HZ:
			_clear()
		19 * HZ:
			var player: PlayerController = hall.services.player
			_check(hall.services.hand.drop(), "tool still held")
			_check(player.set_role(PlayerController.ROLE_BOWLER).is_empty(), "bowler role refused")
		24 * HZ:
			_toggle_pair()
			for number: int in [3, 4]:
				_check(lanes.request_restart(number), "restart %d refused" % number)
		25 * HZ:
			_check(far.belt_speed > 0.0 and not far.blocked(), "drum failed to restart")
			_check(hall.lane.ball_return.feed_spare(3), "lane 03 feed refused")
			_check(hall.lane.bowler.throw_ball(0.75), "second delivery refused")


func _report() -> void:
	var counters := []
	var all_ids := {}
	for view: PinsetterView in hall.lane.views:
		var deck := view.deck
		var ids := _inventory(deck)
		var n := view.number
		for id: int in ids:
			all_ids[id] = true
		var contacts := 0
		for entry: Dictionary in lanes.machine(n).event_log:
			if entry.event == &"motion_sampled":
				contacts += 1
		counters.append({"ec": view.elevator.pulses_sent, "shark": view.shark.pins_passed,
			"motion_samples": contacts, "standing": deck.standing_mask(), "loaded": deck.loaded_count(),
			"pins": ids.size(), "outside": deck.pins_out_of_machine(), "code": lanes.displayed_code(n)})
		_check(ids.size() == 22 and ids == start_ids[n - 1] and deck.pins_out_of_machine() == 0, "pin inventory %d" % n)
		_check(contacts > 0 and view.elevator.pulses_sent >= 14 and view.shark.pins_passed > 0, "idle lane %d" % n)
		_check(lanes.machine_state(n) == &"running" and not hall.lane.cycles[n - 1].running, "not ready %d" % n)
	_check(all_ids.size() == 88, "expected 88 distinct mounted pins")
	_check(lanes.deliveries.size() == 2 and returned == 2 and hall.lane.ball_return.on_rack, "incomplete deliveries")
	_check(hall.lane.ball_return._spares.is_empty(), "unfinished return")
	_check(jam_tick > 0 and trip_tick > jam_tick and not lanes.second_pair.link.latched, "overload and recovery missing")
	if native:
		_check(grips.min() > 0 and stall_current > 1.7, "missing loaded drives")
	samples.sort()
	var total := 0
	for elapsed: int in samples:
		total += elapsed
	print("GS_HALL ", JSON.stringify({"frames": FRAMES, "seed": SEED_VALUE, "cpp": native,
		"rust": lanes.machine(1).monitors.native != null, "mean_us": float(total) / FRAMES,
		"p50_us": samples[FRAMES / 2], "p95_us": samples[FRAMES * 95 / 100],
		"p99_us": samples[FRAMES * 99 / 100], "lanes": counters, "distinct_pins": all_ids.size(),
		"deliveries": lanes.deliveries.size(), "returns": returned, "grip_ticks": grips,
		"jam_tick": jam_tick, "trip_tick": trip_tick, "stall_A": stall_current, "errors": problems}))
	get_tree().quit(0 if problems.is_empty() else 1)
