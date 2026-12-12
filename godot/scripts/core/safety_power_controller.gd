class_name SafetyPowerController
extends RefCounted
## The GS-X Safety Power Controller of a lane pair (Advanced (CE) guarding; docs/adr/0006). It
## interfaces the masking unit and rear door interlock switches and the safety photo sensor and
## controls the 3-phase power to the Nexgen box (GS-X Operation Manual 47-902005-GBR p.15). Added
## 2026-12-11 with Kyle's approval; component ids safety_controller.* in data/components.
##
## Documented behaviour (bb_om_47_902005_gbr):
## - p.15 item 2: the restart button restarts the controller, as the yellow LED indicates, after a
##   power failure or an interruption caused by an interlock sensor.
## - p.15 item 3: the emergency stop removes power from the Nexgen box and both pinsetters.
## - p.15 items 4-6: red Power On = contactors energized; yellow Ready For Restart = every interlock
##   and sensor ready and the controller ready for a restart; green Restart Photosensors = the
##   photosensor beam was interrupted (reset with the photosensor restart button).
## - p.16 items 8, 11: the main power switch off disconnects the Nexgen and disables both pinsetters
##   and the ball accelerator; the contactors disconnect power whenever the e-stop is pressed or an
##   interlock switch / sensor trips.
## - p.17: power-up: main power on -> green LED -> photosensor restart -> yellow -> restart -> red,
##   Nexgen powered. Restart after an obstructed photosensor: clear it, photosensor restart, restart.
##   Restart after an interlock: verify the interlocks (yellow), restart.
## - p.35, p.38: lock the main power switch off with a lockout device before internal work.
## Assumptions (gameplay_assumption): a button press that the LEDs do not allow does nothing (the
## refusal is in last_refusal); the lockout can only be applied with the switch off and blocks
## turning it on; turning the main power on starts with the photosensor circuit not reset (p.17 says
## the green LED illuminates after the power-up diagnostics).
##
## Like AcceleratorLink it holds no reference to a lane (no RefCounted cycle): each lane pushes its
## readings of the interlocks and the photo sensor with set_lane() (the readings come from
## SensorModel, layer 2), and reads contactors_on. A solo lane owns a one-slot controller; LanePair
## shares a two-slot one. version is bumped on every output change so the partner lane settles.

const INTERLOCK_IDS: Array[StringName] = [&"safety_controller.rear_door_interlock", &"safety_controller.masking_unit_interlock"]
const PHOTOSENSOR_ID: StringName = &"safety_controller.safety_photosensor"
const DOC_ID: String = "bb_om_47_902005_gbr"

var slots: int = 1
## Main power switch (p.16 item 8). Starts on: the simulated pinsetter starts running.
var main_power_on: bool = true
## Approved lockout device on the main power switch (p.35, p.38 step 1).
var locked_out: bool = false
## Emergency stop button pressed in (p.15 item 3; twist to deactivate, p.17).
var estop_pressed: bool = false
## The photosensor circuit has been reset (green LED off).
var photosensor_armed: bool = true
## Power contactors energized: the Nexgen box has power (red LED, p.15 item 4).
var contactors_on: bool = true
var version: int = 0
## Why the last button press or switch change was refused ("" when it was not).
var last_refusal: String = ""
var _interlocks_closed: Array[bool] = []
var _beam_clear: Array[bool] = []


func _init(slot_count: int = 1) -> void:
	slots = maxi(1, slot_count)
	for i: int in slots:
		_interlocks_closed.append(true)
		_beam_clear.append(true)


## One lane's view of the inputs: every interlock switch reads closed, the photo sensor reads open
## (beam not interrupted).
func set_lane(slot: int, interlocks_closed: bool, beam_clear: bool) -> void:
	if slot < 0 or slot >= slots:
		push_error("SafetyPowerController: no slot %d" % slot)
		return
	_interlocks_closed[slot] = interlocks_closed
	_beam_clear[slot] = beam_clear
	_update()


## Main power switch (p.16 item 8). Returns false (last_refusal set) when locked out.
func set_main_power(on: bool) -> bool:
	last_refusal = ""
	if on and locked_out:
		last_refusal = "the main power switch is locked off: remove the lockout device first (%s p.35)" % DOC_ID
		return false
	if main_power_on != on:
		main_power_on = on
		# p.17: after the power-up diagnostics the green Restart Photosensor LED illuminates.
		photosensor_armed = false
		_bump()
	_update()
	return true


## Lockout device on the main power switch (p.35, p.38 step 1). Applying it needs the switch off.
func set_lockout(locked: bool) -> bool:
	last_refusal = ""
	if locked and main_power_on:
		last_refusal = "turn the main power switch off before locking it out (%s p.38, step 1)" % DOC_ID
		return false
	if locked_out != locked:
		locked_out = locked
		_bump()
	return true


## Emergency stop pressed in (true) or twisted out (false) (p.15 item 3, p.17).
func set_estop(pressed: bool) -> void:
	last_refusal = ""
	if estop_pressed != pressed:
		estop_pressed = pressed
		_bump()
	_update()


## Photosensor restart button (p.16 item 14, p.17): resets the photosensor circuit when the beam
## is clear and the main power is on.
func press_photosensor_restart() -> bool:
	last_refusal = ""
	if not main_power_on:
		last_refusal = "the main power switch is off (%s p.17)" % DOC_ID
		return false
	if not beam_clear():
		last_refusal = "the photo sensor beam is still interrupted: remove the source of the obstruction first (%s p.17)" % DOC_ID
		return false
	if not photosensor_armed:
		photosensor_armed = true
		_bump()
	_update()
	return true


## Blue restart button (p.15 item 2, p.17): energizes the contactors when the yellow Ready For
## Restart LED is on.
func press_restart() -> bool:
	last_refusal = ""
	if contactors_on:
		return true
	if not ready_for_restart():
		last_refusal = _not_ready_reason()
		return false
	contactors_on = true
	_bump()
	return true


func interlocks_closed() -> bool:
	return not _interlocks_closed.has(false)


func beam_clear() -> bool:
	return not _beam_clear.has(false)


## Every input in the ready-to-operate position (p.15 item 5).
func conditions_ok() -> bool:
	return main_power_on and not estop_pressed and interlocks_closed() and beam_clear()


## Yellow Ready For Restart LED (p.15 item 5).
func ready_for_restart() -> bool:
	return not contactors_on and conditions_ok() and photosensor_armed


## Green Restart Photosensors LED (p.15 item 6, p.17).
func restart_photosensors_led() -> bool:
	return main_power_on and not photosensor_armed


## {"power_on", "ready_for_restart", "restart_photosensors"}: the three LEDs.
func leds() -> Dictionary:
	return {"power_on": contactors_on, "ready_for_restart": ready_for_restart(), "restart_photosensors": restart_photosensors_led()}


func snapshot() -> Dictionary:
	return {
		"beam_clear": _beam_clear.duplicate(),
		"contactors_on": contactors_on,
		"estop_pressed": estop_pressed,
		"interlocks_closed": _interlocks_closed.duplicate(),
		"leds": leds(),
		"locked_out": locked_out,
		"main_power_on": main_power_on,
		"photosensor_armed": photosensor_armed,
		"slots": slots,
	}


## p.16 item 11: the contactors drop out whenever an input leaves its ready position; an
## interrupted beam also needs the photosensor restart (green LED, p.15 item 6).
func _update() -> void:
	if not beam_clear() and photosensor_armed:
		photosensor_armed = false
		_bump()
	if contactors_on and not conditions_ok():
		contactors_on = false
		_bump()


func _not_ready_reason() -> String:
	if not main_power_on:
		return "the main power switch is off (%s p.16, item 8)" % DOC_ID
	if estop_pressed:
		return "the emergency stop is pressed: twist it to deactivate (%s p.17)" % DOC_ID
	if not interlocks_closed():
		return "an interlock is open: close the rear door and lower the masking unit (%s p.17)" % DOC_ID
	if not beam_clear():
		return "the photo sensor beam is interrupted (%s p.17)" % DOC_ID
	if not photosensor_armed:
		return "the green Restart Photosensor LED is on: press the photosensor restart button first (%s p.17)" % DOC_ID
	return "the controller is not ready for a restart (%s p.15)" % DOC_ID


func _bump() -> void:
	version += 1
