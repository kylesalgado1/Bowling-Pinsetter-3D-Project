class_name Scoring
extends RefCounted
## Ten-pin score sheet for one bowler and one game (Track 1; SPEC §5 Bowling gameplay, "Scoring").
##
## Source of the rules: these are ten-pin bowling regulation rules (USBC playing rules:
## strikes, spares, open frames, the 10th frame's bonus balls and fouls). They are NOT
## Brunswick facts and nothing here comes from the GS manual; no Brunswick citation applies.
##
## Pin identity: a rack is a 10-bit mask, bit i set = pin i+1 standing (the `pins_settled`
## payload in docs/EVENTS.md). The scorer tracks the actual mask so that
## record_delivery() can check pin identity, not just pin counts.
##
## The score is never faked: a frame's score is only reported (and frame_scored emitted)
## once every ball it depends on has been delivered.

## Emitted once per frame, in frame order, when that frame's score becomes final.
## Payload is exactly the docs/EVENTS.md contract: frame (1..10), the frame's own score,
## and the running total through that frame.
signal frame_scored(frame: int, frame_score: int, total: int)

const FRAME_COUNT: int = 10
const PINS_PER_RACK: int = 10
const FULL_RACK_MASK: int = (1 << PINS_PER_RACK) - 1  # 1023: all ten pins standing

const MARK_STRIKE: String = "X"
const MARK_SPARE: String = "/"
const MARK_MISS: String = "-"
const MARK_FOUL: String = "F"

# Per delivery, in delivery order. A fouled delivery is stored with pinfall 0.
var _rolls: PackedInt32Array = PackedInt32Array()
var _roll_marks: PackedStringArray = PackedStringArray()
# Index into _rolls of each started frame's first ball, and how many balls it has.
var _frame_first_roll: PackedInt32Array = PackedInt32Array()
var _frame_ball_count: PackedInt32Array = PackedInt32Array()
# Final per-frame scores and running totals; -1 until final.
var _frame_scores: PackedInt32Array = PackedInt32Array()
var _running_totals: PackedInt32Array = PackedInt32Array()
var _finalized_frames: int = 0

var _current_frame: int = 1
var _ball_in_frame: int = 1
var _standing_mask: int = FULL_RACK_MASK
# Deliveries already made on the current rack (fouled deliveries count: they are deliveries).
var _rack_deliveries: int = 0
# False after roll() removed pins by count only: the scorer then knows how many pins stand
# but not which ones. record_delivery() resynchronises it; a fresh rack makes it exact.
var _mask_exact: bool = true
var _complete: bool = false


func _init() -> void:
	reset()


## Clears the game back to frame 1, ball 1, full rack.
func reset() -> void:
	_rolls = PackedInt32Array()
	_roll_marks = PackedStringArray()
	_frame_first_roll = PackedInt32Array()
	_frame_ball_count = PackedInt32Array()
	_frame_scores = PackedInt32Array()
	_running_totals = PackedInt32Array()
	_frame_scores.resize(FRAME_COUNT)
	_running_totals.resize(FRAME_COUNT)
	_frame_scores.fill(-1)
	_running_totals.fill(-1)
	_finalized_frames = 0
	_current_frame = 1
	_ball_in_frame = 1
	_standing_mask = FULL_RACK_MASK
	_rack_deliveries = 0
	_mask_exact = true
	_complete = false


## Records a delivery by pin count. `pins` is the number of pins the ball knocked down.
## With foul = true the delivery counts as a delivery with 0 pinfall and the knocked pins are
## respotted (see _deliver). Returns false and changes nothing if pins < 0, pins exceeds the
## pins currently standing, or the game is already complete.
##
## gameplay_assumption: a count carries no pin identity, so the scorer marks the
## lowest-numbered standing pins as down and flags the rack mask as inexact; the next
## record_delivery() on this rack then only checks the pin count and resynchronises the mask.
func roll(pins: int, foul: bool = false) -> bool:
	if _complete:
		push_warning("Scoring.roll: the game is complete; delivery rejected.")
		return false
	var standing: int = pins_standing()
	if pins < 0 or pins > standing:
		push_warning("Scoring.roll: %d pins is invalid with %d standing; delivery rejected." % [pins, standing])
		return false
	var knocked_mask: int = 0
	var remaining: int = pins
	var pin_index: int = 0
	while remaining > 0 and pin_index < PINS_PER_RACK:
		var bit: int = 1 << pin_index
		if _standing_mask & bit:
			knocked_mask |= bit
			remaining -= 1
		pin_index += 1
	var partial: bool = pins > 0 and pins < standing
	_deliver(knocked_mask, foul)
	if partial and not foul and _rack_deliveries > 0:
		# The rack was not reset by this delivery, so the guessed pin identities remain.
		_mask_exact = false
	return true


## Adapter for the pin deck's `pins_settled(standing_mask)` event (docs/EVENTS.md).
## standing_before: mask when the ball was delivered; standing_after: mask once pins settled.
## Pinfall = popcount(standing_before & ~standing_after).
## Rejects (returns false, changes nothing): masks outside 0..1023, a pin present in
## standing_after but not in standing_before, a standing_before whose pin count differs from
## pins_standing(), a standing_before that differs from expected_standing_mask() while the
## scorer knows exact pin identities, and any delivery after the game is complete.
func record_delivery(standing_before: int, standing_after: int, foul: bool = false) -> bool:
	if _complete:
		push_warning("Scoring.record_delivery: the game is complete; delivery rejected.")
		return false
	if not _is_valid_mask(standing_before) or not _is_valid_mask(standing_after):
		push_warning("Scoring.record_delivery: masks must be in 0..%d (got %d, %d); delivery rejected."
			% [FULL_RACK_MASK, standing_before, standing_after])
		return false
	if standing_after & ~standing_before:
		push_warning("Scoring.record_delivery: a pin reappeared (before %d, after %d); delivery rejected."
			% [standing_before, standing_after])
		return false
	if _popcount(standing_before) != pins_standing():
		push_warning("Scoring.record_delivery: %d pins reported standing, scorer expects %d; delivery rejected."
			% [_popcount(standing_before), pins_standing()])
		return false
	if _mask_exact and standing_before != _standing_mask:
		push_warning("Scoring.record_delivery: standing mask %d differs from expected %d; delivery rejected."
			% [standing_before, _standing_mask])
		return false
	# Counts agree: adopt the reported identities (they are the physical truth).
	_standing_mask = standing_before
	_mask_exact = true
	_deliver(standing_before & ~standing_after, foul)
	return true


## Mask of the pins that should be standing for the next delivery (1023 for a fresh rack).
## After a count-only roll() on a partial rack this is the scorer's lowest-numbered guess
## (see roll()); record_delivery() then accepts any mask with the right pin count.
func expected_standing_mask() -> int:
	return _standing_mask


## Frame of the next delivery, 1..10. Stays 10 once the game is complete.
func current_frame() -> int:
	return _current_frame


## Ball number of the next delivery within the current frame, 1..3.
## Once the game is complete this is the number of the last ball delivered in the 10th frame.
func ball_in_frame() -> int:
	return _ball_in_frame


## Which throw at the standing rack comes next: 1 at ten fresh pins, 2 after a throw at them.
## It differs from ball_in_frame() only in the 10th frame, where a strike or a spare brings a
## fresh rack and the count starts again.
func throw_on_rack() -> int:
	return mini(_rack_deliveries + 1, 2)


## Number of pins standing for the next delivery.
func pins_standing() -> int:
	return _popcount(_standing_mask)


func is_complete() -> bool:
	return _complete


## Sum of final frame scores only (frames still waiting for bonus balls are not counted).
func total() -> int:
	if _finalized_frames == 0:
		return 0
	return _running_totals[_finalized_frames - 1]


## Score of one frame (1..10), or -1 if that frame is not final yet (or out of range).
func frame_score(frame: int) -> int:
	if frame < 1 or frame > FRAME_COUNT:
		return -1
	return _frame_scores[frame - 1]


## Running total through one frame (1..10), or -1 if that frame is not final yet (or out of range).
func running_total(frame: int) -> int:
	if frame < 1 or frame > FRAME_COUNT:
		return -1
	return _running_totals[frame - 1]


## Pinfall of every delivery so far, in order (a fouled delivery is 0). Returns a copy.
func rolls() -> PackedInt32Array:
	return _rolls.duplicate()


## Score-sheet marks of one frame's deliveries: "X" strike, "/" spare, "-" no pins,
## "F" foul, otherwise the pinfall digit. A strike in frames 1-9 is the single mark ["X"].
## Empty for a frame not started yet or out of range.
func frame_marks(frame: int) -> PackedStringArray:
	var marks: PackedStringArray = PackedStringArray()
	if frame < 1 or frame > _frame_first_roll.size():
		return marks
	var first: int = _frame_first_roll[frame - 1]
	for i: int in range(first, first + _frame_ball_count[frame - 1]):
		marks.append(_roll_marks[i])
	return marks


# Applies one validated delivery. knocked_mask must be a subset of _standing_mask.
func _deliver(knocked_mask: int, foul: bool) -> void:
	if _frame_first_roll.size() < _current_frame:
		_frame_first_roll.append(_rolls.size())
		_frame_ball_count.append(0)
	var frame_index: int = _current_frame - 1
	var first_on_rack: bool = _rack_deliveries == 0
	var pinfall: int = 0
	var cleared_rack: bool = false
	var mark: String
	if foul:
		# USBC foul rule (regulation, not Brunswick): a foul delivery counts as a delivery,
		# the bowler is credited with 0 pins, and any pins it knocked down are respotted, so
		# the next ball of the frame faces the same pins this ball faced. _standing_mask is
		# therefore left unchanged.
		mark = MARK_FOUL
	else:
		pinfall = _popcount(knocked_mask)
		_standing_mask &= ~knocked_mask
		cleared_rack = _standing_mask == 0
		if cleared_rack:
			# All ten pins down with the rack's first delivery is a strike; with its second
			# delivery (including after a respotted foul) it is a spare.
			mark = MARK_STRIKE if first_on_rack else MARK_SPARE
		elif pinfall == 0:
			mark = MARK_MISS
		else:
			mark = str(pinfall)
	_rolls.append(pinfall)
	_roll_marks.append(mark)
	_frame_ball_count[frame_index] += 1
	_rack_deliveries += 1

	var balls: int = _frame_ball_count[frame_index]
	var frame_over: bool
	if _current_frame < FRAME_COUNT:
		# Frames 1-9 end on a strike or after two deliveries.
		frame_over = cleared_rack or balls == 2
	else:
		# 10th frame: a strike or spare within the first two balls earns a third ball;
		# otherwise the frame (and game) ends after two balls.
		if balls == 3:
			frame_over = true
		elif balls == 2:
			frame_over = not _tenth_frame_has_mark()
		else:
			frame_over = false

	if frame_over:
		if _current_frame == FRAME_COUNT:
			_complete = true
		else:
			_current_frame += 1
			_ball_in_frame = 1
			_new_rack()
	else:
		_ball_in_frame = balls + 1
		if cleared_rack:
			# 10th frame only: a fresh rack after each strike and after a spare.
			_new_rack()
	_finalize_ready_frames()


# True if the 10th frame's first two deliveries contain a strike or a spare.
func _tenth_frame_has_mark() -> bool:
	var first: int = _frame_first_roll[FRAME_COUNT - 1]
	for i: int in range(first, first + mini(_frame_ball_count[FRAME_COUNT - 1], 2)):
		if _roll_marks[i] == MARK_STRIKE or _roll_marks[i] == MARK_SPARE:
			return true
	return false


func _new_rack() -> void:
	_standing_mask = FULL_RACK_MASK
	_rack_deliveries = 0
	_mask_exact = true


# Finalizes, in order, every frame whose bonus balls have all been delivered, emitting
# frame_scored for each one.
func _finalize_ready_frames() -> void:
	while _finalized_frames < _frame_first_roll.size():
		var frame_index: int = _finalized_frames
		var score: int = _compute_frame_score(frame_index)
		if score < 0:
			return
		var previous: int = 0 if frame_index == 0 else _running_totals[frame_index - 1]
		_frame_scores[frame_index] = score
		_running_totals[frame_index] = previous + score
		_finalized_frames += 1
		frame_scored.emit(frame_index + 1, score, previous + score)


# Final score of a frame, or -1 if it still needs deliveries.
func _compute_frame_score(frame_index: int) -> int:
	var first: int = _frame_first_roll[frame_index]
	var balls: int = _frame_ball_count[frame_index]
	if frame_index == FRAME_COUNT - 1:
		# The 10th frame is the sum of its own balls, final when the game is complete.
		if not _complete:
			return -1
		return _sum_rolls(first, balls)
	var frame_done: bool = frame_index < _current_frame - 1
	if not frame_done:
		return -1
	if _roll_marks[first] == MARK_STRIKE:
		# Strike: 10 plus the next two deliveries.
		return _bonus_or_pending(first + 1, 2)
	if balls == 2 and _roll_marks[first + 1] == MARK_SPARE:
		# Spare: 10 plus the next delivery.
		return _bonus_or_pending(first + 2, 1)
	return _sum_rolls(first, balls)


func _bonus_or_pending(from_roll: int, count: int) -> int:
	if _rolls.size() < from_roll + count:
		return -1
	return PINS_PER_RACK + _sum_rolls(from_roll, count)


func _sum_rolls(from_roll: int, count: int) -> int:
	var sum: int = 0
	for i: int in range(from_roll, from_roll + count):
		sum += _rolls[i]
	return sum


static func _is_valid_mask(mask: int) -> bool:
	return mask >= 0 and mask <= FULL_RACK_MASK


static func _popcount(mask: int) -> int:
	var count: int = 0
	var value: int = mask
	while value != 0:
		value &= value - 1
		count += 1
	return count
