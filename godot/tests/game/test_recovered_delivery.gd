extends GutTest
## Center Operations permits a new delivery while a loaded stroke finishes.

var _mode: StringName


func before_each() -> void:
	_mode = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_CENTER_OPERATIONS)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)


func test_delivery_during_recovery_runs_once_after_the_guard_returns() -> void:
	var lane := BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	var controller := lane.controller
	controller.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 781)
	assert_eq(lane.request_set(1), "")
	await wait_physics_frames(12)
	var save: Dictionary = JSON.parse_string(JSON.stringify(controller.to_save()))
	assert_true(controller.load_save(save))
	assert_true(lane.view.driver.is_active(NexgenCycle.SWEEP, &"lower_guard"))
	assert_true(lane.cycle.running)
	assert_true(lane.bowler.can_throw())
	# A first-ball gutter needs detection and a respot of the full rack.
	watch_signals(EventBus)
	EventBus.ball_released.emit(&"ball_14lb", 14.0)
	EventBus.ball_detected.emit()
	EventBus.pins_settled.emit(PinsetterCycle.FULL_RACK)
	assert_eq(controller.deliveries.size(), 1)
	assert_true(await wait_until(lane.cycle.is_ready, 15.0, "recovered guard and queued cycle"))
	assert_eq(lane.cycle.last_kind, "respot")
	assert_signal_emit_count(EventBus, "ready_to_bowl", 1)
	assert_signal_emit_count(EventBus, "delivery_recorded", 1)
	assert_eq(lane.deck.standing_mask(), controller.scoring.expected_standing_mask())
	assert_false(lane.view.manual_cycle)
