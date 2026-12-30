extends GutTest
## Tests for Scoring (Track 1 Part B.1). Ten-pin regulation rules (USBC), not Brunswick facts.

const FULL: int = 1023

var _s: Scoring


func before_each() -> void:
	_s = Scoring.new()


func _play(pins: Array[int]) -> void:
	for p: int in pins:
		assert_true(_s.roll(p), "roll(%d) should be accepted" % p)


func _gutter_nine_frames() -> void:
	for i: int in range(18):
		assert_true(_s.roll(0))


func _marks(frame: int) -> Array[String]:
	var out: Array[String] = []
	for m: String in _s.frame_marks(frame):
		out.append(m)
	return out


# Snapshot of observable state, for "rejected without state change" checks.
func _state() -> Dictionary:
	var scores: Array[int] = []
	for f: int in range(1, 11):
		scores.append(_s.frame_score(f))
	return {
		"frame": _s.current_frame(),
		"ball": _s.ball_in_frame(),
		"standing": _s.pins_standing(),
		"mask": _s.expected_standing_mask(),
		"complete": _s.is_complete(),
		"total": _s.total(),
		"rolls": Array(_s.rolls()),
		"scores": scores,
	}


# --- Whole games -------------------------------------------------------------------------------

func test_fresh_game_state() -> void:
	assert_eq(_s.current_frame(), 1)
	assert_eq(_s.ball_in_frame(), 1)
	assert_eq(_s.pins_standing(), 10)
	assert_eq(_s.expected_standing_mask(), FULL)
	assert_false(_s.is_complete())
	assert_eq(_s.total(), 0)
	assert_eq(_s.frame_score(1), -1)
	assert_eq(_s.running_total(1), -1)
	assert_eq(_s.rolls().size(), 0)
	assert_eq(_s.frame_marks(1).size(), 0)


func test_perfect_game_300() -> void:
	for i: int in range(12):
		assert_true(_s.roll(10))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 300)
	for f: int in range(1, 11):
		assert_eq(_s.frame_score(f), 30)
		assert_eq(_s.running_total(f), 30 * f)
	assert_eq(_marks(1), ["X"] as Array[String])
	assert_eq(_marks(10), ["X", "X", "X"] as Array[String])
	assert_false(_s.roll(0), "13th ball must be rejected")


func test_gutter_game_0() -> void:
	for i: int in range(20):
		assert_true(_s.roll(0))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 0)
	assert_eq(_marks(1), ["-", "-"] as Array[String])
	assert_eq(_marks(10), ["-", "-"] as Array[String])
	assert_eq(_s.ball_in_frame(), 2)


func test_all_five_spares_150() -> void:
	for i: int in range(21):
		assert_true(_s.roll(5))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 150)
	for f: int in range(1, 11):
		assert_eq(_s.frame_score(f), 15)
	assert_eq(_marks(3), ["5", "/"] as Array[String])
	assert_eq(_marks(10), ["5", "/", "5"] as Array[String])


func test_all_nine_zero_90() -> void:
	for i: int in range(10):
		_play([9, 0])
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 90)
	assert_eq(_marks(4), ["9", "-"] as Array[String])
	assert_eq(_s.rolls().size(), 20)


func test_alternating_strike_spare_200() -> void:
	for i: int in range(5):
		_play([10, 5, 5])  # frame 2k+1 strike, frame 2k+2 spare
	_play([10])  # 10th frame was a spare (5/), bonus ball a strike
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 200)
	for f: int in range(1, 11):
		assert_eq(_s.frame_score(f), 20, "frame %d" % f)
	assert_eq(_marks(9), ["X"] as Array[String])
	assert_eq(_marks(10), ["5", "/", "X"] as Array[String])


func test_mixed_game_known_total() -> void:
	# 10, 7/, 9-, X, 0-8, 8/, F6, X, X, X81 -> 20,19,9,18,8,10,6,30,28,19 = 167
	_play([10, 7, 3, 9, 0, 10, 0, 8, 8, 2])
	assert_true(_s.roll(4, true))
	_play([6, 10, 10, 10, 8, 1])
	assert_true(_s.is_complete())
	var expected: Array[int] = [20, 19, 9, 18, 8, 10, 6, 30, 28, 19]
	var running: int = 0
	for f: int in range(1, 11):
		running += expected[f - 1]
		assert_eq(_s.frame_score(f), expected[f - 1], "frame %d" % f)
		assert_eq(_s.running_total(f), running, "running %d" % f)
	assert_eq(_s.total(), 167)
	assert_eq(_marks(7), ["F", "6"] as Array[String])
	assert_eq(_marks(10), ["X", "8", "1"] as Array[String])


# --- 10th frame cases (frames 1-9 gutter) -----------------------------------------------------

func _tenth(pins: Array[int], expected_total: int, expected_marks: Array[String]) -> void:
	_gutter_nine_frames()
	assert_eq(_s.current_frame(), 10)
	_play(pins)
	assert_true(_s.is_complete(), "game complete after %s" % [pins])
	assert_eq(_s.total(), expected_total)
	assert_eq(_s.frame_score(10), expected_total)
	assert_eq(_marks(10), expected_marks)
	assert_false(_s.roll(0), "no ball after the game is complete")


func test_tenth_strike_strike_strike() -> void:
	_tenth([10, 10, 10], 30, ["X", "X", "X"])


func test_tenth_strike_strike_count() -> void:
	_tenth([10, 10, 7], 27, ["X", "X", "7"])


func test_tenth_strike_then_spare() -> void:
	_tenth([10, 7, 3], 20, ["X", "7", "/"])


func test_tenth_strike_then_open() -> void:
	_tenth([10, 7, 2], 19, ["X", "7", "2"])


func test_tenth_strike_then_gutter_gutter() -> void:
	_tenth([10, 0, 0], 10, ["X", "-", "-"])


func test_tenth_spare_then_strike() -> void:
	_tenth([7, 3, 10], 20, ["7", "/", "X"])


func test_tenth_spare_then_count() -> void:
	_tenth([7, 3, 2], 12, ["7", "/", "2"])


func test_tenth_gutter_spare() -> void:
	_tenth([0, 10, 4], 14, ["-", "/", "4"])


func test_tenth_open_ends_after_two_balls() -> void:
	_tenth([7, 2], 9, ["7", "2"])
	assert_eq(_s.rolls().size(), 20)


func test_tenth_rack_state_between_balls() -> void:
	_gutter_nine_frames()
	_play([10])
	assert_eq(_s.ball_in_frame(), 2)
	assert_eq(_s.pins_standing(), 10, "fresh rack after a 10th-frame strike")
	_play([6])
	assert_eq(_s.ball_in_frame(), 3)
	assert_eq(_s.pins_standing(), 4, "third ball faces the leave after X n")
	assert_false(_s.is_complete())
	assert_eq(_s.frame_score(10), -1, "10th frame not final until its last ball")


func test_the_throw_at_the_rack_starts_again_with_ten_new_pins() -> void:
	assert_eq(_s.throw_on_rack(), 1)
	_play([3])
	assert_eq(_s.throw_on_rack(), 2)
	_play([7])
	assert_eq(_s.throw_on_rack(), 1, "a spare ends the frame")
	_play([10])
	assert_eq(_s.throw_on_rack(), 1, "a strike too")
	_play([0])
	assert_eq(_s.throw_on_rack(), 2, "a gutter ball is a throw")
	_play([0])
	assert_true(_s.roll(4, true))
	assert_eq(_s.throw_on_rack(), 2, "a foul counts as the first throw at the ten pins that are set again")
	_play([10])
	assert_eq(_s.throw_on_rack(), 1)


func test_the_throw_at_the_rack_in_the_tenth_frame() -> void:
	_gutter_nine_frames()
	assert_eq(_s.throw_on_rack(), 1)
	_play([10])
	assert_eq(_s.ball_in_frame(), 2)
	assert_eq(_s.throw_on_rack(), 1, "a strike brings ten new pins")
	_play([6])
	assert_eq(_s.throw_on_rack(), 2)
	_s.reset()
	_gutter_nine_frames()
	_play([6])
	assert_eq(_s.throw_on_rack(), 2)
	_play([4])
	assert_eq(_s.throw_on_rack(), 1, "a spare too")


func test_tenth_spare_gives_fresh_rack() -> void:
	_gutter_nine_frames()
	_play([4, 6])
	assert_eq(_s.ball_in_frame(), 3)
	assert_eq(_s.pins_standing(), 10)


func test_tenth_strike_then_foul_then_spare() -> void:
	_gutter_nine_frames()
	_play([10])
	assert_true(_s.roll(3, true))
	assert_eq(_s.pins_standing(), 10, "foul ball's pins are respotted")
	_play([10])
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 20)
	assert_eq(_marks(10), ["X", "F", "/"] as Array[String])


func test_tenth_strike_then_foul_then_count() -> void:
	_gutter_nine_frames()
	_play([10])
	assert_true(_s.roll(0, true))
	_play([6])
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 16)
	assert_eq(_marks(10), ["X", "F", "6"] as Array[String])


func test_tenth_foul_on_spare_bonus_ball() -> void:
	_gutter_nine_frames()
	_play([7, 3])
	assert_true(_s.roll(10, true))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 10)
	assert_eq(_marks(10), ["7", "/", "F"] as Array[String])


func test_tenth_foul_on_last_strike_bonus_ball() -> void:
	_gutter_nine_frames()
	_play([10, 10])
	assert_true(_s.roll(10, true))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 20)
	assert_eq(_marks(10), ["X", "X", "F"] as Array[String])


func test_tenth_first_ball_foul_then_all_ten_is_spare() -> void:
	_gutter_nine_frames()
	assert_true(_s.roll(8, true))
	assert_eq(_s.pins_standing(), 10)
	_play([10])
	assert_eq(_s.ball_in_frame(), 3, "spare earns the bonus ball")
	_play([5])
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 15)
	assert_eq(_marks(10), ["F", "/", "5"] as Array[String])


func test_tenth_open_with_second_ball_foul_ends_game() -> void:
	_gutter_nine_frames()
	_play([6])
	assert_true(_s.roll(4, true))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 6)
	assert_eq(_marks(10), ["6", "F"] as Array[String])


func test_ninth_strike_bonus_includes_tenth_foul_as_zero() -> void:
	for i: int in range(16):
		_play([0])
	_play([10])  # frame 9 strike
	assert_true(_s.roll(5, true))  # 10th ball 1 foul: 0, respotted
	_play([4])  # 10th ball 2: open
	assert_true(_s.is_complete())
	assert_eq(_s.frame_score(9), 14)
	assert_eq(_s.frame_score(10), 4)
	assert_eq(_s.total(), 18)


# --- Rejections --------------------------------------------------------------------------------

func test_reject_too_many_pins_in_frame() -> void:
	_play([7])
	var before: Dictionary = _state()
	assert_false(_s.roll(4))
	assert_eq(_state(), before)
	assert_true(_s.roll(3))


func test_reject_more_than_ten() -> void:
	var before: Dictionary = _state()
	assert_false(_s.roll(11))
	assert_false(_s.roll(11, true))
	assert_eq(_state(), before)


func test_reject_negative() -> void:
	var before: Dictionary = _state()
	assert_false(_s.roll(-1))
	assert_false(_s.roll(-1, true))
	assert_eq(_state(), before)


func test_reject_after_completion() -> void:
	for i: int in range(20):
		_play([1])
	assert_true(_s.is_complete())
	var before: Dictionary = _state()
	assert_false(_s.roll(0))
	assert_false(_s.roll(0, true))
	assert_false(_s.record_delivery(FULL, FULL))
	assert_eq(_state(), before)
	assert_eq(_s.total(), 20)


func test_tenth_second_ball_after_strike_may_knock_ten() -> void:
	_gutter_nine_frames()
	_play([10])
	assert_eq(_s.pins_standing(), 10)
	assert_true(_s.roll(10))
	assert_eq(_s.ball_in_frame(), 3)


func test_tenth_third_ball_limited_by_leave_after_strike() -> void:
	_gutter_nine_frames()
	_play([10, 7])
	var before: Dictionary = _state()
	assert_false(_s.roll(4))
	assert_eq(_state(), before)
	assert_true(_s.roll(3))
	assert_eq(_s.total(), 20)


func test_tenth_second_ball_limited_after_open_first_ball() -> void:
	_gutter_nine_frames()
	_play([7])
	assert_false(_s.roll(4))
	assert_true(_s.roll(3))
	assert_eq(_s.ball_in_frame(), 3)


# --- Fouls -------------------------------------------------------------------------------------

func test_first_ball_foul_respots_and_counts_zero() -> void:
	assert_true(_s.roll(7, true))
	assert_eq(_s.current_frame(), 1)
	assert_eq(_s.ball_in_frame(), 2)
	assert_eq(_s.pins_standing(), 10, "pins knocked down by a foul ball are respotted")
	assert_eq(_s.expected_standing_mask(), FULL)
	assert_eq(Array(_s.rolls()), [0])
	_play([10])  # all ten on the second delivery: spare, not strike
	assert_eq(_marks(1), ["F", "/"] as Array[String])
	assert_eq(_s.frame_score(1), -1, "spare waits for its bonus ball")
	_play([5])
	assert_eq(_s.frame_score(1), 15)


func test_first_ball_foul_with_ten_down_is_not_a_strike() -> void:
	assert_true(_s.roll(10, true))
	assert_eq(_s.current_frame(), 1)
	assert_eq(_s.pins_standing(), 10)
	_play([3, 4])
	assert_eq(_s.frame_score(1), 3)
	assert_eq(_marks(1), ["F", "3"] as Array[String])


func test_second_ball_foul_ends_frame_with_first_ball_count() -> void:
	_play([7])
	assert_true(_s.roll(2, true))
	assert_eq(_s.current_frame(), 2)
	assert_eq(_s.frame_score(1), 7)
	assert_eq(_marks(1), ["7", "F"] as Array[String])
	assert_eq(_s.pins_standing(), 10)


func test_foul_validates_pins_against_standing() -> void:
	_play([7])
	var before: Dictionary = _state()
	assert_false(_s.roll(4, true))
	assert_eq(_state(), before)


func test_strike_bonus_after_foul_is_zero_for_that_ball() -> void:
	_play([10])
	assert_true(_s.roll(9, true))
	_play([10])  # spare in frame 2 (F then all ten)
	assert_eq(_s.frame_score(1), 20)
	assert_eq(_s.frame_score(2), -1)


# --- record_delivery adapter -------------------------------------------------------------------

func test_record_delivery_happy_path() -> void:
	# Frame 1: pins 1,2,3 down (bits 0..2), then pins 4 and 10 down.
	assert_true(_s.record_delivery(FULL, FULL & ~0b0000000111))
	assert_eq(_s.pins_standing(), 7)
	assert_eq(_s.expected_standing_mask(), FULL & ~0b0000000111)
	var leave: int = FULL & ~0b0000000111
	assert_true(_s.record_delivery(leave, leave & ~0b1000001000))
	assert_eq(Array(_s.rolls()), [3, 2])
	assert_eq(_s.frame_score(1), 5)
	assert_eq(_s.current_frame(), 2)
	assert_eq(_s.expected_standing_mask(), FULL, "fresh rack for the next frame")
	# Frame 2: strike via masks.
	assert_true(_s.record_delivery(FULL, 0))
	assert_eq(_marks(2), ["X"] as Array[String])
	assert_eq(_s.current_frame(), 3)


func test_record_delivery_foul_respots_exact_mask() -> void:
	var leave: int = FULL & ~0b0000010000  # pin 5 down
	assert_true(_s.record_delivery(FULL, leave))
	assert_true(_s.record_delivery(leave, 0, true))
	assert_eq(Array(_s.rolls()), [1, 0])
	assert_eq(_s.current_frame(), 2)
	assert_true(_s.record_delivery(FULL, FULL & ~0b11, true))
	assert_eq(_s.expected_standing_mask(), FULL, "foul pins respotted")
	assert_eq(_s.pins_standing(), 10)


func test_record_delivery_full_game_perfect() -> void:
	for i: int in range(12):
		assert_true(_s.record_delivery(FULL, 0))
	assert_true(_s.is_complete())
	assert_eq(_s.total(), 300)


func test_record_delivery_rejects_masks_out_of_range() -> void:
	var before: Dictionary = _state()
	assert_false(_s.record_delivery(-1, 0))
	assert_false(_s.record_delivery(1024, 0))
	assert_false(_s.record_delivery(FULL, -1))
	assert_false(_s.record_delivery(FULL, 1024))
	assert_eq(_state(), before)


func test_record_delivery_rejects_reappearing_pin() -> void:
	var leave: int = FULL & ~0b1  # pin 1 down
	assert_true(_s.record_delivery(FULL, leave))
	var before: Dictionary = _state()
	assert_false(_s.record_delivery(leave, leave | 0b1), "pin 1 cannot stand up again")
	assert_false(_s.record_delivery(leave, 0b1), "pin 1 cannot reappear while others fall")
	assert_eq(_state(), before)


func test_record_delivery_rejects_count_mismatch() -> void:
	var leave: int = FULL & ~0b111  # 7 standing
	assert_true(_s.record_delivery(FULL, leave))
	var before: Dictionary = _state()
	assert_false(_s.record_delivery(FULL, 0), "scorer expects 7 standing, not 10")
	assert_false(_s.record_delivery(leave & ~0b1000, 0), "6 standing is also a mismatch")
	assert_eq(_state(), before)


func test_record_delivery_rejects_wrong_pin_identity() -> void:
	var leave: int = FULL & ~0b111  # pins 1-3 down
	assert_true(_s.record_delivery(FULL, leave))
	var before: Dictionary = _state()
	var other_leave: int = FULL & ~0b1110000000  # same count, pins 8-10 down instead
	assert_false(_s.record_delivery(other_leave, 0))
	assert_eq(_state(), before)
	assert_true(_s.record_delivery(leave, 0))
	assert_eq(_marks(1), ["3", "/"] as Array[String])


func test_record_delivery_rejects_after_completion() -> void:
	for i: int in range(20):
		assert_true(_s.record_delivery(FULL, FULL))
	assert_true(_s.is_complete())
	var before: Dictionary = _state()
	assert_false(_s.record_delivery(FULL, 0))
	assert_eq(_state(), before)


func test_record_delivery_after_count_roll_checks_count_and_resyncs() -> void:
	_play([3])  # identities unknown: any 7-pin mask is accepted
	assert_eq(_s.pins_standing(), 7)
	var leave: int = FULL & ~0b1110000000  # pins 8-10 actually down
	assert_false(_s.record_delivery(FULL, leave), "count mismatch still rejected")
	assert_true(_s.record_delivery(leave, leave & ~0b1))
	assert_eq(_s.frame_score(1), 4)


func test_record_delivery_resyncs_mask_within_tenth_frame() -> void:
	_gutter_nine_frames()
	assert_true(_s.record_delivery(FULL, 0))  # strike
	var leave: int = FULL & ~0b0000001111  # 4 down
	assert_true(_s.record_delivery(FULL, leave))
	assert_eq(_s.expected_standing_mask(), leave)
	assert_false(_s.record_delivery(FULL & ~0b1111000000, 0), "same count, wrong pins")
	assert_true(_s.record_delivery(leave, 0))
	assert_eq(_marks(10), ["X", "4", "/"] as Array[String])
	assert_eq(_s.total(), 20)


# --- frame_scored signal ------------------------------------------------------------------------

func test_frame_scored_emitted_ten_times_in_order() -> void:
	watch_signals(_s)
	_play([10, 7, 3, 9, 0, 10, 0, 8, 8, 2])
	assert_true(_s.roll(4, true))
	_play([6, 10, 10, 10, 8, 1])
	assert_signal_emit_count(_s, "frame_scored", 10)
	var expected: Array[int] = [20, 19, 9, 18, 8, 10, 6, 30, 28, 19]
	var running: int = 0
	for i: int in range(10):
		running += expected[i]
		assert_eq(get_signal_parameters(_s, "frame_scored", i), [i + 1, expected[i], running],
			"emission %d" % i)


func test_frame_scored_waits_for_bonus_balls() -> void:
	watch_signals(_s)
	_play([10])
	assert_signal_not_emitted(_s, "frame_scored")
	_play([10])
	assert_signal_not_emitted(_s, "frame_scored")
	_play([4])
	assert_signal_emit_count(_s, "frame_scored", 1)
	assert_eq(get_signal_parameters(_s, "frame_scored", 0), [1, 24, 24])
	_play([5])  # frame 3 open (4,5) finalizes frames 2 and 3 in order
	assert_signal_emit_count(_s, "frame_scored", 3)
	assert_eq(get_signal_parameters(_s, "frame_scored", 1), [2, 19, 43])
	assert_eq(get_signal_parameters(_s, "frame_scored", 2), [3, 9, 52])


func test_frame_scored_perfect_game_payloads() -> void:
	watch_signals(_s)
	for i: int in range(12):
		_play([10])
	assert_signal_emit_count(_s, "frame_scored", 10)
	for i: int in range(10):
		assert_eq(get_signal_parameters(_s, "frame_scored", i), [i + 1, 30, 30 * (i + 1)])


func test_frame_scored_not_emitted_on_rejected_roll() -> void:
	_play([7])
	watch_signals(_s)
	assert_false(_s.roll(5))
	assert_signal_not_emitted(_s, "frame_scored")


# --- reset ---------------------------------------------------------------------------------------

func test_reset_restores_fresh_game() -> void:
	for i: int in range(12):
		_play([10])
	assert_true(_s.is_complete())
	_s.reset()
	assert_eq(_s.current_frame(), 1)
	assert_eq(_s.ball_in_frame(), 1)
	assert_eq(_s.pins_standing(), 10)
	assert_eq(_s.expected_standing_mask(), FULL)
	assert_false(_s.is_complete())
	assert_eq(_s.total(), 0)
	assert_eq(_s.rolls().size(), 0)
	for f: int in range(1, 11):
		assert_eq(_s.frame_score(f), -1)
		assert_eq(_s.running_total(f), -1)
		assert_eq(_s.frame_marks(f).size(), 0)
	watch_signals(_s)
	for i: int in range(20):
		_play([4])
	assert_eq(_s.total(), 80)
	assert_signal_emit_count(_s, "frame_scored", 10)


func test_reset_mid_frame_clears_partial_rack() -> void:
	_play([6])
	_s.reset()
	assert_eq(_s.pins_standing(), 10)
	assert_true(_s.roll(10))
	assert_eq(_s.current_frame(), 2)


# --- Queries -------------------------------------------------------------------------------------

func test_rolls_returns_copy() -> void:
	_play([3, 4])
	var r: PackedInt32Array = _s.rolls()
	r[0] = 9
	assert_eq(Array(_s.rolls()), [3, 4])


func test_out_of_range_frame_queries() -> void:
	assert_eq(_s.frame_score(0), -1)
	assert_eq(_s.frame_score(11), -1)
	assert_eq(_s.running_total(0), -1)
	assert_eq(_s.running_total(11), -1)
	assert_eq(_s.frame_marks(0).size(), 0)
	assert_eq(_s.frame_marks(11).size(), 0)


func test_running_total_only_counts_final_frames() -> void:
	_play([3, 4, 10, 2])
	assert_eq(_s.running_total(1), 7)
	assert_eq(_s.running_total(2), -1)
	assert_eq(_s.total(), 7)
