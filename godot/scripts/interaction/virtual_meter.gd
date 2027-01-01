extends RefCounted
## Isolated virtual test jacks, not a pinout. Each segment resistance is
## measured between adjacent jacks. Voltages are derived from one series
## branch at a time. See docs/FIELD_SERVICE.md for the circuit assumptions.
const Circuit := LaneSimulation.ServiceCircuit
const VOLTS := 0
const OHMS := 1
const CONTINUITY := 2
const SUPPLY := 0
const PROTECTED := 1
const FEED := 2
const LEAD := 3
const DEVICE := 4
const COMMON := 5
const BEEP_LIMIT := 2.0
const POINTS := ["Source", "Fuse out", "Feed", "Lead", "Device", "Return"]
const SWITCH_POINTS := ["Source", "Sense", "Feed", "Lead", "Contact", "Return"]

var names: Array
var segments: Array[float]
var volts := 0.0
var ac := false
var fuse := ""
var _impedance := 0.0
var _shunt := false
var _test_isolated := false


## The voltage at an isolated middle section between two breaks is
## undefined. Do not assign a plausible-looking zero to a floating lead.
func potential(point: int) -> float:
	if volts == 0.0:
		return 0.0
	if _shunt and point >= LEAD:
		if point == DEVICE and is_inf(segments[LEAD]) and is_inf(segments[DEVICE]):
			return NAN
		return 0.0
	var left := resistance(SUPPLY, point)
	var right := resistance(point, COMMON)
	if is_inf(left):
		return NAN if is_inf(right) else 0.0
	if is_inf(right):
		return volts
	# Only AC operation uses running impedance. The disconnected
	# winding has a much lower DC resistance on an ohmmeter.
	if point != COMMON:
		right += _impedance
	return volts * right / (left + right)


func resistance(red: int, black: int) -> float:
	if red == black:
		return 0.0
	var total := 0.0
	# A shorted harness returns ahead of the plug. Between the device
	# and that junction, the contact and plug are then in parallel.
	if _shunt:
		if red == DEVICE or black == DEVICE:
			var plug := segments[LEAD]
			var load := segments[DEVICE]
			if plug > 0.0 and load > 0.0:
				total = INF if is_inf(plug) and is_inf(load) else 1.0 / (1.0 / plug + 1.0 / load)
		red = mini(red,LEAD)
		black = mini(black,LEAD)
	for i: int in range(mini(red, black), maxi(red, black)):
		total += segments[i]
	return total


func reading(mode: int, red: int, black: int) -> String:
	if mode == VOLTS:
		var value := potential(red) - potential(black)
		if is_nan(value):
			return "FLOAT"
		return "%.2f V AC" % absf(value) if ac else "%.2f V DC" % value
	if volts != 0.0 and not _test_isolated:
		return "LIVE"
	var ohms := resistance(red, black)
	if is_inf(ohms):
		return "OL"
	if mode == CONTINUITY:
		return "CLOSED" if ohms <= BEEP_LIMIT else "HIGH Ω"
	return "%.2f Ω" % ohms


static func fuse_name(id: StringName, even: bool, ccw: bool) -> String:
	var index := Circuit.HOLDER_COILS.find(id)
	if index >= 0:
		# OSM 3-17, CPU board DC groups B–E and F–I.
		return ("CPU F%d" % ([1,2,3,5] if even else [10,9,7,6])[index / 3])
	match id:
		&"table.motor":
			if ccw:
				return "HV F2" if even else "HV F3"
			return "HV F4" if even else "HV F1"
		Circuit.LIMITER:
			return "CPU F3" if even else "Limiter link"
		Circuit.SHARK, Circuit.DOOR:
			return "CPU F5" if even else "CPU F6"
		Circuit.TONG:
			return "CPU F1" if even else "CPU F10"
		Circuit.RELEASE:
			# 3-17 repeats the odd stroke limiter. Do not guess a fuse number.
			return "CPU F2" if even else "Release link"
	return ""


func sample(lane: LaneController, number: int, id: StringName, ccw: bool = false) -> void:
	var sim := lane.machine(number)
	var circuit := sim.service
	# In-game test jacks automatically isolate the resistance path at
	# STOP. Voltage probes still see the actual powered signal. AS and
	# the odd-side header also carry the common accelerator signal.
	_test_isolated = sim.safety.stopped_for_service()
	if id in [Circuit.AS_LEAD, Circuit.P1]:
		_test_isolated = sim.accelerator.all_stopped()
	var driver := lane.machine_view(number).driver
	var energized := sim.power.contactors_on
	var running := energized and sim.state_machine.drive_command() and not driver.paused
	var source := 5.0 if energized else 0.0
	var feed := Circuit.CONTACT
	var protection := 470.0
	var load := Circuit.CONTACT
	var wire := circuit.wire_ohms(id)
	var plug := circuit.socket_ohms(id)
	var field := str(sim.store.get_field(id, ComponentStore.FIELD_ELECTRICAL))
	fuse = fuse_name(id, number % 2 == 0, ccw)
	ac = id in Circuit.MOTORS
	names = SWITCH_POINTS
	_impedance = 0.0
	_shunt = false
	if ac:
		names = POINTS if not fuse.is_empty() else ["Source","Relay","Feed","Lead","Motor","Return"]
		var motor := driver.distributor_condition
		var demand := sim.sensors.distributor_energized
		if id == &"table.motor":
			motor = driver.table_condition
			var detect := driver.is_active(NexgenCycle.TABLE, &"lower_to_detect")
			var active := detect or driver.is_active(NexgenCycle.TABLE, &"respot") or driver.is_active(NexgenCycle.TABLE, &"lower_to_set")
			demand = active and ccw == (detect != sim.cycle.reversing())
		elif id == &"sweep.motor":
			motor = driver.sweep_condition
			demand = driver.is_active(NexgenCycle.SWEEP, &"sweep_once")
		var exercise := driver.drive_fault
		if exercise.get("active", false) and exercise.kind == &"power_loss" and exercise.component == (NexgenCycle.SWEEP if motor.sweep else NexgenCycle.TABLE) and not motor.distributor:
			feed = INF
		if motor.contact_wear >= 1.0:
			feed = INF
		if is_finite(feed):
			feed += 0.35 * motor.contact_wear
		protection = INF if (motor.fuse_ccw if ccw else motor.fuse_cw) >= 1.0 else 0.02
		source = 230.0 if running and demand and not motor.constrained() else 0.0
		load = 9.2 if motor.sweep else 4.6
		if motor.tripped or circuit.terminal_open(id):
			load = INF
		elif motor.current_a > 0.0 and source > 0.0:
			_impedance = maxf(0.0, source / motor.current_a - load)
	elif Circuit.is_coil(id):
		names = POINTS
		protection = INF if circuit.fuse_open(id) else 0.02
		var demand := driver.is_active(NexgenCycle.SWEEP, &"lower_guard")
		var holder := Circuit.HOLDER_COILS.find(id)
		if holder >= 0:
			demand = lane.machine_view(number).deck.holder_demand(holder + 1)
		elif id == Circuit.LIMITER:
			var t := driver.motion_time(NexgenCycle.TABLE, &"lower_to_set")
			demand = t >= 0.0 and t < MotionDriver.LIMITER_PULSE_S
		elif id == Circuit.SHARK:
			demand = sim.shark_right()
		elif id == Circuit.DOOR:
			var service := lane.service_for(number)
			demand = service != null and service.door_demand(number)
		elif id == Circuit.TONG:
			demand = false
			for motion: Dictionary in driver.active_motions():
				var phase := float(motion.time) / maxf(0.001, motion.to)
				if motion.action == "lower_to_detect":
					demand = phase >= PinsetterCycle.DETECT_B and phase <= PinsetterCycle.DETECT_D
				elif motion.action == "respot" or (motion.action == "lower_to_set" and motion.moves_tongs):
					demand = phase >= PinsetterCycle.RESPOT_D and phase <= PinsetterCycle.RESPOT_B
		source = 26.0 if running and demand else 0.0
		load = INF if circuit.terminal_open(id) else (26.0 if holder >= 0 else 12.0)
		if is_finite(load) and circuit.has_defect(id,"short_coil"):
			load = 0.0
	elif id == Circuit.AS_LEAD:
		var odd := lane.machine_pair(number).lane(0).service
		feed = odd.socket_ohms(Circuit.P1) + odd.wire_ohms(Circuit.P1)
		if sim.accelerator.thermal_open() or sim.store.get_field(&"ball_accelerator.motor", ComponentStore.FIELD_ELECTRICAL) == "overloaded":
			load = INF
	elif Circuit.is_switch(id):
		if id in Circuit.RIGHT:
			feed = circuit.socket_ohms(circuit.header()) + circuit.wire_ohms(circuit.header())
		var closed := sim.sensors.bare_contact(id)
		if id == Circuit.EC:
			closed = lane.machine_view(number).elevator.at_switch()
		if not circuit.contact(id, closed) or circuit.terminal_open(id):
			load = INF
		_shunt = circuit.shorted_harness(id)
	if field == "shorted":
		load = 0.0
	volts = source
	segments = [protection, feed, wire, plug, load]
