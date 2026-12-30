extends RefCounted
## Unscored work for unattended lanes. Timing selects when to request a real
## cycle. The cycle, distributor and ball return own their own opportunities.
const INTERVAL_MS := 24000
const RETRY_MS := 3000
var due: Array[int] = []
var detect_next: Array[bool] = []


func reset(now: int) -> void:
	due.clear()
	detect_next.clear()
	for i: int in 4:
		due.append(now + 5000 + i * 5000)
		detect_next.append(false)


func advance(floor_scene: BowlingLane) -> void:
	var now := floor_scene.controller.clock_ms()
	for i: int in due.size():
		if now < due[i]:
			continue
		var refusal := cycle(floor_scene, i + 1, true)
		due[i] = now + (INTERVAL_MS if refusal.is_empty() else RETRY_MS)


static func _check(floor_scene: BowlingLane, number: int) -> String:
	if floor_scene == null or number < 1 or number > floor_scene.cycles.size():
		return "Select a lane in the bowling center."
	var cycle_node := floor_scene.cycles[number - 1]
	if cycle_node.running or cycle_node.guard_down or cycle_node.deck.is_watching() or cycle_node.view.table_blocked():
		return "Wait for lane %02d to finish its cycle." % number
	if floor_scene.controller.is_case_open(number):
		return "Clear the existing fault first."
	if number == 1 and not floor_scene.ball_return.on_rack:
		return "Wait for the ball to return."
	return ""


func cycle(floor_scene: BowlingLane, number: int, automatic: bool) -> String:
	var refusal := _check(floor_scene, number)
	if not refusal.is_empty():
		return refusal
	var lane := floor_scene.controller
	if lane.machine_state(number) != &"running":
		return "Lane %02d must be running." % number
	if number == 1:
		var player := PlayerController.find(floor_scene.get_tree())
		if automatic and (player == null or player.role != PlayerController.ROLE_MECHANIC or not lane.deliveries.is_empty()):
			return "Lane 01 is reserved for the bowler."
	var i := number - 1
	var stroke := floor_scene.cycles[i]
	var mask := stroke.deck.standing_mask()
	if detect_next[i] and mask != 0:
		stroke.view.manual_cycle = true
		stroke.run_cycle(mask, true, true)
		detect_next[i] = false
	else:
		if automatic and not stroke.deck.rack_ready():
			return "Waiting for the distributor."
		refusal = floor_scene.request_set(number)
		if not refusal.is_empty():
			return refusal
		detect_next[i] = true
	if number > 1:
		floor_scene.ball_return.feed_spare(number)
	due[i] = lane.clock_ms() + INTERVAL_MS
	return ""


## An explicit diagnostic rack samples the live pin positions and switch
## changes. The player must restart the machine after the test.
static func detector_test(floor_scene: BowlingLane, number: int) -> String:
	var refusal := _check(floor_scene, number)
	if not refusal.is_empty():
		return refusal
	var lane := floor_scene.controller
	var mask := floor_scene.cycles[number - 1].deck.standing_mask()
	if mask == 0:
		return "Set a rack before the detector test."
	if lane.machine_state(number) not in [&"running", &"stopped_by_operator"]:
		return "Clear the lane before testing."
	if not lane.begin_detector_test(number):
		return "The controller refused the detector test."
	lane.opportunity(number, &"diagnostic", {"standing_mask": mask})
	lane.machine_input(number, &"pins_settled", {"standing_mask": mask})
	# A good rack returns to STOP. Leave a missed contact under observation
	# until its deadline, when the controller raises the diagnostic code.
	if lane.machine_state(number) == &"machine_cycling_diagnostics" and lane.machine(number).cycle.missed_pin == 0:
		lane.machine_input(number, &"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": true})
	return ""


func snapshot() -> Dictionary:
	return {"due": due.duplicate(), "detect_next": detect_next.duplicate()}


static func valid(state: Variant) -> bool:
	if not state is Dictionary or not state.get("due") is Array or not state.get("detect_next") is Array:
		return false
	if state.due.size() != 4 or state.detect_next.size() != 4:
		return false
	for i: int in 4:
		var ms: Variant = state.due[i]
		if not (ms is int or ms is float) or ms < 0 or int(ms) != ms or not state.detect_next[i] is bool:
			return false
	return true


func restore(state: Dictionary) -> void:
	for i: int in 4:
		due[i] = int(state.due[i])
		detect_next[i] = state.detect_next[i]
