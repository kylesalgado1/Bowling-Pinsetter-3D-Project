extends RefCounted
## Physical state for one motor. No controller, random draws or fault codes.
## OSM 47-902735-000 pp. 2-25–26, 3-19, 5-47, 6-9–11 and 7-8.
## Current, losses, tension steps, fixture and service lives are gameplay
## assumptions. See docs/MECHANICAL_SERVICE.md for drive differences.
const FUSE_A := 8.0
const FUSE_MEMORY_S := 12.0
const EXCESS_I2T_S := 1.25
const RESET_HEAT := 0.60
const RATED_WEAR_S := 360000.0
const CONTACT_STARTS := 90000.0
const AGING_RATES := [1, 100, 1000]
const TENSION_NAMES := ["slack", "low", "normal", "high", "excessive"]
const MOUNT_SHIFT_S := 1.5
const HARDWARE_FLAGS := ["belt_removed", "bearing_removed", "brake_removed",
	"brake_stuck", "mount_loose", "table_supported"]

var native := GsPhysics.create(&"GsDrive")
var sweep: bool
var distributor: bool
var airflow := 100
var aging := 1
var heat := 0.0
var tripped := false
var wear := 0.0
var baseline := 0.0
var contact_wear := 0.0
var current_a := 0.0
var hours := 0.0
var ccw_selected := false
# A value of 1 represents a physically open fuse, never a cooling link.
var fuse_cw := 0.0
var fuse_ccw := 0.0
## Sampled by the scene from the live circuit. Rebuilt from the wiring on load.
var line_ok := true
var tension := 2
var belt_wear := 0.0
var belt_broken: bool:
	get: return belt_wear >= 1.0
var belt_removed := false
var bearing_removed := false
var brake_removed := false
var brake_stuck := false
var linkage_bound := false
var mount_loose := false
var table_supported := false
var _mount_shift := 0.0


func _init(is_sweep: bool, continuous: bool = false) -> void:
	sweep = is_sweep
	distributor = continuous


## Only an actual change in the profile's starting condition adjusts the
## installation. An unrelated F6 edit must not undo repairs or accumulated use.
func apply_profile(value: float) -> void:
	if value != baseline:
		if wear < 1.0:
			wear = clampf(maxf(wear - baseline, 0.0) + value, 0.0, 1.0)
		baseline = value


func available(ccw: bool) -> bool:
	return line_ok and not tripped and contact_wear < 1.0 and (sweep or distributor or (fuse_ccw if ccw else fuse_cw) < 1.0)


func constrained() -> bool:
	return table_supported or bearing_removed or brake_removed


func locked() -> bool:
	return brake_stuck or wear >= 1.0 or (linkage_bound and not uncoupled())


func uncoupled() -> bool:
	return belt_removed or belt_broken or tension == 0


func extra_slip() -> float:
	return (0.30 if tension == 1 else 0.0) + (0.14 if mount_loose else 0.0)


func belt_drag() -> float:
	return 0.42 if tension == 4 else (0.11 if tension == 3 else 0.0)


## A slipping transmission can still draw power. Under substantial
## over-tension it fatigues rapidly and eventually separates. A loose
## mount progressively loses adjustment only during coupled travel.
func _wear_parts(dt: float, work: float, speed: float) -> void:
	if uncoupled():
		return
	var exposure := dt * aging * work / RATED_WEAR_S
	wear = minf(1.0, wear + exposure * (1.0 + 16.0 * belt_drag()))
	var fatigue := 0.5 + extra_slip() * 20.0 + 600.0 * pow(belt_drag(), 2)
	belt_wear = minf(1.0, belt_wear + exposure * fatigue)
	if mount_loose:
		_mount_shift += dt * speed
		while _mount_shift >= MOUNT_SHIFT_S and tension > 0:
			_mount_shift -= MOUNT_SHIFT_S
			tension -= 1
		if tension == 0:
			_mount_shift = 0.0


func _fuse(previous: float, ratio: float, dt: float) -> float:
	if previous >= 1.0:
		return 1.0
	var decay := exp(-dt / FUSE_MEMORY_S)
	var excess := maxf(0.0, ratio * ratio - 1.0)
	return minf(1.0, previous * decay + excess * FUSE_MEMORY_S * (1.0 - decay) / EXCESS_I2T_S)


## Exact first-order solution under constant losses. Natural convection
## continues with a blocked vent and after disconnection. A failed supply
## has no current, even when the controller still demands a stroke.
func _thermal(dt: float, relative_i: float, fan: float) -> void:
	var cooling := (0.20 + 0.80 * airflow * 0.01) * (0.48 + 0.52 * fan)
	var decay := exp(-dt * cooling / 36.0)
	var target := 0.90 * relative_i * relative_i / cooling
	heat = minf(1.0, heat * decay + target * (1.0 - decay))
	if heat >= 1.0:
		tripped = true
	elif heat <= RESET_HEAT:
		tripped = false
	if not sweep and not distributor:
		fuse_cw = _fuse(fuse_cw, 0.0 if ccw_selected else current_a / FUSE_A, dt)
		fuse_ccw = _fuse(fuse_ccw, current_a / FUSE_A if ccw_selected else 0.0, dt)


## The scene owns editable state. Copy scalars once per tick, never per substep.
func sync_native(drive: RefCounted) -> void:
	drive.set_health(heat, wear, contact_wear, current_a, hours, fuse_cw, fuse_ccw, belt_wear, _mount_shift)
	drive.set_hardware(tension, airflow, aging, tripped, ccw_selected, mount_loose, belt_removed,
		brake_stuck, constrained(), line_ok, sweep, distributor)


## GsDrive::health, in the same order as the setters above.
func accept_native(state: PackedFloat64Array) -> void:
	heat = state[0]
	wear = state[1]
	contact_wear = state[2]
	current_a = state[3]
	hours = state[4]
	fuse_cw = state[5]
	fuse_ccw = state[6]
	belt_wear = state[7]
	_mount_shift = state[8]
	tension = int(state[9])
	tripped = state[10] > 0
	ccw_selected = state[11] > 0


func rest(dt: float) -> void:
	current_a = 0.0
	if dt > 0.0 and (heat > 0.0 or fuse_cw > 0.0 or fuse_ccw > 0.0):
		if native != null:
			sync_native(native)
			accept_native(native.duty(dt, false, false, 0.0, 0.0, 0.0))
			return
		_thermal(dt, 0.0, 0.0)


## Fractions of available torque and synchronous shaft speed. Locked
## rotor current reaches 5.5 x rated. The ball accelerator uses its own
## shared overload circuit. A sweep has no table-direction fuses.
func load_step(dt: float, torque: float, speed: float, slip: float, ccw: bool) -> void:
	if dt <= 0.0:
		return
	if native != null:
		sync_native(native)
		accept_native(native.duty(dt, true, ccw, torque, speed, slip))
		return
	if not available(ccw):
		rest(dt)
		return
	var effort := clampf(torque, 0.0, 1.0)
	var rpm_ratio := clampf(speed, 0.0, 1.0)
	var relative_i := 0.42 + effort * (0.58 + 4.50 * (1.0 - rpm_ratio) * (1.0 - rpm_ratio))
	var starting := current_a == 0.0 or ccw != ccw_selected
	ccw_selected = ccw
	current_a = relative_i * (1.1 if sweep else 2.2)
	hours += dt / 3600.0
	# Travel wears bearings and belts. Current and switching cycles
	# separately erode the feed path, even with a stationary output.
	var work := rpm_ratio * (0.4 + 2.0 * effort * effort + 3.0 * slip)
	_wear_parts(dt, work, rpm_ratio)
	var contact_duty := float(starting) + dt * relative_i * relative_i / 8.0
	contact_wear = minf(1.0, contact_wear + aging * contact_duty / CONTACT_STARTS)
	_thermal(dt, relative_i, rpm_ratio)


func service(part: StringName) -> String:
	match part:
		&"mechanical":
			if bearing_removed:
				return "Fit the bearing at the machine."
			if wear == 0.0:
				return "No mechanical wear on this drive."
			wear = 0.0
		&"electrical":
			if int(contact_wear >= 1.0) + int(fuse_cw >= 1.0) + int(fuse_ccw >= 1.0) > 1:
				return "Use [F] at the machine to test and repair each link separately."
			if fuse_cw < 1.0 and fuse_ccw < 1.0 and contact_wear < 1.0:
				return "The feed and fuses have continuity. Check heat and mechanical load."
			if contact_wear >= 1.0:
				contact_wear = 0.0
			if fuse_cw >= 1.0:
				fuse_cw = 0.0
			if fuse_ccw >= 1.0:
				fuse_ccw = 0.0
		_:
			return "Choose mechanical or electrical service."
	return ""


## Service controls depend on what is installed. Refitting a part
## preserves its condition, including any wear on a removed part.
func workshop_actions() -> Dictionary:
	var actions := {}
	if not sweep and not distributor:
		if not table_supported:
			return {"secure_table": "Secure virtual table"}
		if not (bearing_removed or brake_removed or uncoupled()):
			actions.release_table = "Release table support"
	var label := "belt pair" if distributor else "belt"
	if belt_removed:
		actions.fit_belt = "Refit original " + label
		actions.new_belt = "Fit new " + label
	else:
		if not belt_broken:
			if tension > 0:
				actions.lower_tension = "Reduce belt tension"
			if tension < 4:
				actions.raise_tension = "Increase belt tension"
		actions.remove_belt = "Remove " + label
	if mount_loose:
		actions.tighten_mount = "Tighten mount"
	else:
		actions.loosen_mount = "Loosen mount"
	if bearing_removed:
		actions.fit_bearing = "Refit original bearing"
		actions.new_bearing = "Fit new bearing"
	else:
		actions.remove_bearing = "Remove bearing"
	if not distributor:
		if linkage_bound:
			actions.free_linkage = "Repair drive linkage"
		if brake_removed:
			actions.fit_brake = "Refit original brake"
			actions.new_brake = "Fit new brake"
		else:
			actions.remove_brake = "Remove brake"
	return actions


func workshop_faults() -> Dictionary:
	var faults := {"loose_mount": "Loose mount"}
	if not belt_removed:
		faults.break_belt = "Broken belt"
		faults.slack_belt = "Slack belt"
	if not bearing_removed:
		faults.worn_bearing = "Worn bearing"
		faults.seized_bearing = "Seized bearing"
	if not distributor:
		faults.bind_linkage = "Binding drive linkage"
	if not distributor and not brake_removed:
		faults.stuck_brake = "Stuck brake"
	return faults


## The caller checks reach, lane STOP and Sandbox-only fault staging.
func workshop(action: String) -> String:
	if not workshop_actions().has(action) and not workshop_faults().has(action):
		return "That operation is unavailable in the current assembly."
	match action:
		"secure_table": table_supported = true
		"release_table": table_supported = false
		"lower_tension": tension -= 1
		"raise_tension": tension += 1
		"tighten_mount":
			mount_loose = false
			_mount_shift = 0.0
		"loosen_mount", "loose_mount": mount_loose = true
		"remove_belt":
			belt_removed = true
			tension = 0
			mount_loose = true
			_mount_shift = 0.0
		"fit_belt", "new_belt":
			belt_removed = false
			if action == "new_belt":
				belt_wear = 0.0
		"remove_bearing": bearing_removed = true
		"fit_bearing", "new_bearing":
			bearing_removed = false
			if action == "new_bearing":
				wear = 0.0
		"remove_brake": brake_removed = true
		"fit_brake", "new_brake":
			brake_removed = false
			if action == "new_brake":
				brake_stuck = false
		"break_belt": belt_wear = 1.0
		"slack_belt": tension = 0
		"worn_bearing": wear = maxf(wear, 0.94)
		"seized_bearing": wear = 1.0
		"stuck_brake": brake_stuck = true
		"bind_linkage": linkage_bound = true
		"free_linkage": linkage_bound = false
		_: return "Unknown operation."
	return ""


## Legacy EJ exercises live in the component store. The local tension
## control cannot reseat a legacy loose belt or replace a damaged motor.
func inspection(legacy_loose: bool = false, legacy_broken: bool = false) -> String:
	var belt := "frayed" if belt_wear >= 0.75 else "intact"
	if belt_broken:
		belt = "split"
	if belt_removed:
		belt += " · removed"
	elif not belt_broken and not (distributor and legacy_loose):
		belt += " · tension " + TENSION_NAMES[tension]
	var bearing := "smooth"
	if wear >= 1.0:
		bearing = "seized"
	elif wear >= 0.85:
		bearing = "rough, with play"
	elif wear >= 0.5:
		bearing = "slight play"
	if bearing_removed:
		bearing += " · removed"
	var lines := PackedStringArray([("Belt pair " if distributor else "Belt ") + belt,
		"Mount loose" if mount_loose else "Mount secure", "Bearing " + bearing])
	if distributor and legacy_loose:
		lines.append("Loose at pulley. Select the distributor belt and use [F] → Adjust.")
	if distributor and legacy_broken:
		lines.append("Motor broken. Select the distributor motor and use [F] → Replace.")
	if not distributor:
		var brake := "Brake stuck" if brake_stuck else "Brake releases"
		lines.append(brake + (" · removed" if brake_removed else ""))
		if linkage_bound:
			lines.append("Linkage binds under load")
	if table_supported:
		lines.append("Table support engaged")
	return "  /  ".join(lines)


func report(number: int) -> Dictionary:
	var cw := "F1" if number % 2 == 1 else "F4"
	var ccw := "F3" if number % 2 == 1 else "F2"
	var supply := "Sweep feed" if sweep else "%s CW  ·  %s CCW" % [cw, ccw]
	if distributor:
		supply = "Distributor feed"
	var state := "Running" if current_a > 0.0 else "Ready"
	var guidance := ""
	var issues := PackedStringArray()
	if wear >= 1.0:
		issues.append("Bearing seized")
	if contact_wear >= 1.0:
		issues.append("Feed open")
	if fuse_cw >= 1.0:
		issues.append(cw + " open")
	if fuse_ccw >= 1.0:
		issues.append(ccw + " open")
	if tripped:
		issues.append("Cooling")
	if not line_ok:
		issues.append("No supply")
	if constrained() or uncoupled() or brake_stuck or linkage_bound:
		issues.append("No output")
	if not issues.is_empty():
		state = " · ".join(issues)
		if not line_ok or constrained() or uncoupled() or brake_stuck or linkage_bound:
			guidance = "At STOP, select the motor and open [F] → Field service to inspect it."
		elif wear >= 1.0:
			guidance = "At STOP, use Service drive to replace the bearing."
		elif contact_wear >= 1.0 or fuse_cw >= 1.0 or fuse_ccw >= 1.0:
			guidance = "Check the load. At STOP, use Repair circuit."
		else:
			guidance = "Let heat fall to 60%, then restart with SET or RESET."
	elif mount_loose or tension != 2 or belt_wear >= 0.75:
		guidance = "At STOP, inspect drive hardware with [F] → Field service."
	elif heat >= 0.8:
		guidance = "Motor hot. Allow time to cool between cycles."
	elif wear >= 0.85:
		guidance = "Heavy wear. Service the drive before it binds."
	elif contact_wear >= 0.85:
		guidance = "Heavy wear at the motor feed contacts."
	return {"heat": heat, "wear": wear, "current_a": current_a, "airflow": airflow,
		"aging": aging, "hours": hours, "circuits": supply, "status": state,
		"warning": not guidance.is_empty(), "faulted": not issues.is_empty(), "service": guidance,
		"contact_wear": contact_wear, "fuse_cw": fuse_cw, "fuse_ccw": fuse_ccw}


func capture() -> Dictionary:
	var hardware := {"tension": tension, "belt_wear": belt_wear, "shift": _mount_shift}
	var changed := tension != 2 or belt_wear > 0.0 or linkage_bound
	if linkage_bound:
		hardware.linkage_bound = true
	for key: String in HARDWARE_FLAGS:
		hardware[key] = get(key)
		changed = changed or hardware[key]
	if not changed and hours == 0.0 and airflow == 100 and aging == 1 and baseline == 0.0 and wear == 0.0 \
			and heat == 0.0 and contact_wear == 0.0 and fuse_cw == 0.0 and fuse_ccw == 0.0:
		return {}
	var data := {"heat": heat, "tripped": tripped, "airflow": airflow, "aging": aging,
		"wear": wear, "baseline": baseline, "contact_wear": contact_wear, "current_a": current_a,
		"hours": hours, "ccw_selected": ccw_selected, "fuse_cw": fuse_cw, "fuse_ccw": fuse_ccw}
	if changed:
		data.hardware = hardware
	return data


static func _valid_hardware(data: Variant, is_sweep: bool, continuous: bool) -> bool:
	if not data is Dictionary or data.size() != HARDWARE_FLAGS.size() + 3 + int(data.has("linkage_bound")):
		return false
	if data.has("linkage_bound") and (continuous or not data.linkage_bound is bool):
		return false
	for key: String in HARDWARE_FLAGS:
		if not data.get(key) is bool:
			return false
	for key: String in ["tension", "belt_wear", "shift"]:
		var n: Variant = data.get(key)
		if not (n is int or n is float) or not is_finite(n) or n < 0:
			return false
	if data.tension >= TENSION_NAMES.size() or data.tension != int(data.tension) or data.belt_wear > 1:
		return false
	if data.shift >= MOUNT_SHIFT_S or (not data.mount_loose and data.shift != 0):
		return false
	if data.belt_removed and data.tension != 0:
		return false
	if continuous and (data.brake_removed or data.brake_stuck):
		return false
	if is_sweep or continuous:
		return not data.table_supported
	return data.table_supported or not (data.belt_removed or data.bearing_removed or data.brake_removed)


static func valid(data: Variant, is_sweep: bool, continuous: bool = false) -> bool:
	if not data is Dictionary:
		return false
	if data.is_empty():
		return true
	if data.size() != 12 + int(data.has("hardware")) or not data.get("tripped") is bool or not data.get("ccw_selected") is bool:
		return false
	if data.has("hardware") and not _valid_hardware(data.hardware, is_sweep, continuous):
		return false
	for key: String in ["heat", "wear", "baseline", "contact_wear", "fuse_cw", "fuse_ccw", "hours", "current_a", "airflow", "aging"]:
		var n: Variant = data.get(key)
		var maximum: float = {"hours": 1.0e8, "current_a": 13.0, "airflow": 100, "aging": 1000}.get(key, 1.0)
		if not (n is int or n is float) or not is_finite(n) or n < 0 or n > maximum:
			return false
	if data.airflow != int(data.airflow) or data.aging != int(data.aging) or int(data.aging) not in AGING_RATES:
		return false
	if (is_sweep or continuous) and (data.ccw_selected or data.fuse_cw > 0 or data.fuse_ccw > 0):
		return false
	return data.heat > RESET_HEAT if data.tripped else data.heat < 1.0


func restore(data: Dictionary) -> void:
	if data.is_empty():
		return
	airflow = int(data.airflow)
	aging = int(data.aging)
	heat = data.heat
	tripped = data.tripped
	wear = data.wear
	baseline = data.baseline
	contact_wear = data.contact_wear
	current_a = data.current_a
	hours = data.hours
	ccw_selected = data.ccw_selected
	fuse_cw = data.fuse_cw
	fuse_ccw = data.fuse_ccw
	if data.has("hardware"):
		linkage_bound = data.hardware.get("linkage_bound", false)
		tension = int(data.hardware.tension)
		belt_wear = data.hardware.belt_wear
		_mount_shift = data.hardware.shift
		for key: String in HARDWARE_FLAGS:
			set(key, data.hardware[key])
