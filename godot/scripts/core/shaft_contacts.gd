extends RefCounted
## Calibrated virtual windows shared with native/src/motion.rs.
## See docs/GS_MOTION_SOURCES.md. No elapsed clip durations or codes.
const DETECT := 0
const SET := 1
const SWEEP := 2
const GUARD := 3
const LIFT := 4
const TONG_CHECK := 256


static func axis(action: StringName) -> int:
	match action:
		&"lower_to_detect": return DETECT
		&"lower_to_set", &"respot": return SET
		&"sweep_once": return SWEEP
		&"lower_guard": return GUARD
		_: return LIFT


static func contacts(cpu: RefCounted, drive: int, phase: int, travel: int) -> int:
	if cpu != null:
		return cpu.live_contacts(drive, phase, travel)
	if drive == SWEEP:
		return 16 if travel <= 20 else 0
	if drive >= GUARD:
		return 32 if travel >= 980 else 0
	var result := int(travel <= 20) | (int(drive == DETECT and travel >= 980) << 7)
	if phase >= (540 if drive == DETECT else 730):
		result |= TONG_CHECK
	var b := 420 if drive == DETECT else 730
	var d := 540 if drive == DETECT else 230
	if phase >= b and phase < b + 40:
		result |= 2
	if phase >= 480 and phase < 520:
		result |= 4
	if phase >= d and phase < d + 40:
		result |= 8
	return result


## Low three bits select the switch. Bit 3 means a closure is due.
static func overdue(cpu: RefCounted, drive: int, phase: int, travel: int) -> int:
	if cpu != null:
		return cpu.overdue_contact(drive, phase, travel)
	var mask := contacts(null, drive, phase, travel)
	if drive == SWEEP:
		return 4 if mask & 16 and phase < 500 else 12
	if drive >= GUARD:
		return 13 if drive == GUARD else 5
	if mask & 1 and phase < 500:
		return 0
	for index: int in [1, 2, 3]:
		if mask & (1 << index):
			return index
	if phase < (420 if drive == DETECT else 230):
		return 9 if drive == DETECT else 11
	if phase < 480:
		return 10
	if phase < (540 if drive == DETECT else 730):
		return 11 if drive == DETECT else 9
	return 8
