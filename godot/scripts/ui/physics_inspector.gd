extends Control
## Non-modal engineering readout. Only the short controller history is
## recorded when hidden. Inspection never adds a collider or wakes a body.
const ACCENT := UiTheme.ACCENT
const TRACE_SIZE := 48
const SHELL := UiTheme.TEXT_COLOR
const MOTOR_NAMES := {
	NexgenCycle.TABLE: "Table",
	NexgenCycle.SWEEP: "Sweep",
	PinDeck.DISTRIBUTOR_MOTOR: "Distributor",
}
var number := 1
var history: Array[String] = []
var report := UiTheme.label("", UiTheme.TEXT_COLOR, 14)
var outlines: Array[MeshInstance3D] = []
var _lane: LaneController
var _floor: BowlingLane
var _index := 0
var _last: RigidBody3D
var _sources: Array[CollisionShape3D] = []
var _velocity := Vector3.ZERO
var _spin := Vector3.ZERO
var _previous := Transform3D.IDENTITY
var _was_guided := false
var _force := Vector3.ZERO
var _peak := 0.0
var _refresh_in := 0.0
var _tick_s := 0.0
var _contacts := PackedVector3Array()
var _impulses := PackedVector3Array()
var _added_reports := false
var _frozen := false
var _slow := false
var _one_tick := 0
var _time_scale := 1.0
var _clock_label := UiTheme.label("", ACCENT, 13)
var _dot := Vector3.ZERO
var _end := Vector3.ZERO
var _aim: RigidBody3D
var _expert := false
var _card := PanelContainer.new()
const SwitchTrace := preload("res://scripts/ui/switch_trace.gd")
var trace := SwitchTrace.new()
var _title := UiTheme.label("PHYSICS     /     LIVE", ACCENT, 14)
var _keys := UiTheme.label("", ACCENT, 13)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().physics_frame.connect(_clock_edge)
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	hide()
	set_physics_process(false)
	set_process(false)
	_lane = LaneController.find(get_tree())
	_floor = get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane
	if _lane == null or _floor == null:
		return
	_lane.machine_fault_raised.connect(_fault)
	_lane.lane_started.connect(_reset)
	Config.settings_changed.connect(_settings_changed)
	_settings_changed()
	var panel := UiTheme.panel_box()
	panel.bg_color = UiTheme.PANEL_COLOR
	panel.border_color = UiTheme.PANEL_BORDER
	_card.add_theme_stylebox_override(&"panel", panel)
	_card.set_anchors_preset(PRESET_CENTER_RIGHT)
	_card.grow_horizontal = GROW_DIRECTION_BEGIN
	_card.grow_vertical = GROW_DIRECTION_BOTH
	_card.offset_right = -14.0
	_card.custom_minimum_size.x = 332
	add_child(_card)
	var stack := VBoxContainer.new()
	_card.add_child(stack)
	var header := HBoxContainer.new()
	stack.add_child(header)
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(_title)
	header.add_child(UiTheme.label("F3  CLOSE", ACCENT, 14))
	stack.add_child(HSeparator.new())
	report.add_theme_constant_override(&"line_spacing", 1)
	stack.add_child(report)
	stack.add_child(trace)
	trace.hide()
	stack.add_child(HSeparator.new())
	stack.add_child(_keys)
	stack.add_child(_clock_label)
	_set_trace(false)
	_clock_text()
	for item: Node in [_card, stack] + stack.get_children():
		(item as Control).mouse_filter = MOUSE_FILTER_IGNORE


func _set_trace(enabled: bool) -> void:
	trace.visible = enabled
	_clock_text()
	_keys.text = "F2  Lane      Shift+F3  Physics" if enabled else "F2 Lane   F7 Body   F10 Pick   Shift+F3 Timing"


func _clock_text() -> void:
	var mode := "PAUSED" if _frozen else ("SLOW" if _slow else "LIVE")
	_title.text = "SWITCH TIMING" if trace.visible else "PHYSICS     /     " + mode
	var speed := "Paused" if _frozen else ("¼ speed" if _slow else "1×")
	_clock_label.text = "%s     [ Slow     ] Step     \\ Pause / run" % speed


func _clock_edge() -> void:
	# physics_frame runs before the scene and Jolt. Permit exactly one
	# complete physics interval, even with several ticks per render.
	if _one_tick == 2:
		get_tree().paused = false
		_one_tick = 1
	elif _one_tick == 1:
		get_tree().paused = true
		_one_tick = 0
		_refresh_in = 0.0


func _release_clock() -> void:
	if _frozen:
		get_tree().paused = false
		_frozen = false
	if _slow:
		Engine.time_scale = _time_scale
		_slow = false
	_one_tick = 0
	_clock_text()


func _exit_tree() -> void:
	_release_clock()


func _time_key(key: Key) -> bool:
	match key:
		KEY_BACKSLASH:
			_frozen = not _frozen
			_one_tick = 0
			get_tree().paused = _frozen
		KEY_BRACKETLEFT:
			if not _slow:
				_time_scale = Engine.time_scale
			_slow = not _slow
			Engine.time_scale = _time_scale * (0.25 if _slow else 1.0)
		KEY_BRACKETRIGHT:
			if _slow:
				Engine.time_scale = _time_scale
				_slow = false
			_frozen = true
			get_tree().paused = true
			_one_tick = 2
		_:
			return false
	_clock_text()
	return true


func _reset() -> void:
	_release_clock()
	history.clear()
	_aim = null
	_index = 0
	_clear()


func _settings_changed() -> void:
	var expert := Config.assistance_level == AssistanceFilter.LEVEL_EXPERT
	if _expert == expert:
		return
	_expert = expert
	# Drop the previous automatic target and report immediately, including
	# when a difficulty change happens behind an open menu.
	if expert:
		_aim = null
		_clear()
		report.text = ""
	_refresh_in = 0.0


func _fault(which: int, code: String) -> void:
	if history.size() >= TRACE_SIZE:
		history.pop_front()
	history.append("%8.2f s     Lane %02d     %s" % [_lane.clock_ms() * 0.001, which, code])


func _unhandled_input(event: InputEvent) -> void:
	if _floor == null or UiRoot.find(get_tree()).has_modal():
		return
	if visible and event is InputEventKey and event.pressed and not event.echo and _time_key(event.physical_keycode):
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"physics_inspector"):
		var timing := event is InputEventKey and (event as InputEventKey).shift_pressed
		if timing:
			_set_trace(not visible or not trace.visible)
			show()
		else:
			_set_trace(false)
			visible = not visible
		set_process(visible)
		set_physics_process(visible)
		if not visible:
			_release_clock()
			_clear()
		elif _index == 0:
			_focus_jam()
	elif visible and event.is_action_pressed(&"inspect_lane"):
		number = number % _floor.views.size() + 1
		_index = 0
		_focus_jam()
	elif visible and event.is_action_pressed(&"inspect_body"):
		var before := target()
		_aim = null
		var count := _floor.views[number - 1].deck.pins.size() + 1
		_index = (_index + 1) % count
		if target() == before:
			_index = (_index + 1) % count
	elif visible and event.is_action_pressed(&"inspect_pick"):
		_pick()
	else:
		return
	_refresh_in = 0.0
	get_viewport().set_input_as_handled()


func _focus_jam() -> void:
	if _expert:
		_aim = null
		return
	var rig := _floor.views[number - 1]
	_aim = rig.deck.transfers.stalled_pin()
	if _aim != null:
		return
	_aim = rig.deck.elevator_contact.blocking_body()
	if _aim != null:
		return
	for id: StringName in [&"shark.pin_guide", &"shark.solenoid_linkage"]:
		var pin := rig.stuck_object(id) as Pin
		if pin != null:
			_aim = pin
			return


func _pick() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var start := camera.global_position
	var ray := PhysicsRayQueryParameters3D.create(start, start - camera.global_basis.z * 35.0,
		PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN | PhysicsLayers.BALL | PhysicsLayers.LOOSE)
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(ray)
	_aim = hit.get("collider") as RigidBody3D
	if is_instance_valid(_aim):
		number = CenterBuilding.nearest_index(_aim.global_position.x) + 1


func target() -> RigidBody3D:
	if is_instance_valid(_aim):
		return _aim
	if _index > 0:
		return _floor.views[number - 1].deck.pins[_index - 1]
	if number > 1:
		for body: Node in get_tree().get_nodes_in_group(BowlingBall.GROUP):
			var ball := body as BowlingBall
			if ball != null and CenterBuilding.nearest_index(ball.global_position.x) == number - 1:
				return ball
		return _floor.views[number - 1].deck.pins[0]
	return _floor.ball


func _clear() -> void:
	if _added_reports and is_instance_valid(_last) and _last.max_contacts_reported == 6:
		_last.max_contacts_reported = 0
	_added_reports = false
	_contacts.clear()
	_impulses.clear()
	for shell: MeshInstance3D in outlines:
		shell.queue_free()
	outlines.clear()
	_sources.clear()
	_last = null
	_force = Vector3.ZERO
	_peak = 0.0


func _outline(node: Node3D, tint: Color) -> void:
	if node == null:
		return
	for part: Node in node.find_children("*", "CollisionShape3D", true, false):
		var shape := part as CollisionShape3D
		if shape.disabled or shape.shape == null:
			continue
		var shell := MeshInstance3D.new()
		shell.mesh = shape.shape.get_debug_mesh()
		shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ink := StandardMaterial3D.new()
		ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ink.no_depth_test = true
		ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ink.albedo_color = Color(tint, 0.35)
		shell.material_override = ink
		add_child(shell)
		outlines.append(shell)
		_sources.append(shape)


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	_tick_s = delta
	var body := target()
	if not is_instance_valid(body):
		return
	if body != _last:
		_clear()
		_last = body
		_velocity = body.linear_velocity
		_previous = body.global_transform
		_was_guided = body.freeze
		_outline(body, SHELL)
		_outline(_floor.views[number - 1].sweep_contact, UiTheme.AMBER)
	if get_tree().paused:
		return
	_contacts.clear()
	_impulses.clear()
	if not body.freeze:
		if body.max_contacts_reported == 0:
			body.max_contacts_reported = 6
			_added_reports = true
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		if state != null:
			for index: int in state.get_contact_count():
				_contacts.append(state.get_contact_local_position(index))
				_impulses.append(state.get_contact_impulse(index))
	elif _added_reports:
		if body.max_contacts_reported == 6:
			body.max_contacts_reported = 0
		_added_reports = false
	# Finite difference at the COM includes contact impulses and gravity.
	# The physics server does not integrate a guided pin or ball. Measure
	# its carrier motion at the COM, without reporting spurious forces.
	_force = Vector3.ZERO
	if body.freeze:
		_velocity = (body.global_transform * body.center_of_mass - _previous * body.center_of_mass) / delta
		var turn := (body.global_basis * _previous.basis.inverse()).get_rotation_quaternion()
		if turn.w < 0.0:
			turn = -turn
		_spin = turn.get_axis() * (turn.get_angle() / delta) if turn.w < 1.0 else Vector3.ZERO
	else:
		if not _was_guided:
			_force = body.mass * (body.linear_velocity - _velocity) / delta
		_velocity = body.linear_velocity
		_spin = body.angular_velocity
	_previous = body.global_transform
	_was_guided = body.freeze
	_peak = maxf(_peak, _force.length())


func _process(delta: float) -> void:
	if not is_instance_valid(_last):
		return
	_card.visible = not UiRoot.find(get_tree()).has_modal()
	_card.pivot_offset = Vector2(_card.size.x, _card.size.y * 0.5)
	_card.scale = Vector2.ONE * minf(1.0, (size.y - 24.0) / maxf(1.0,_card.size.y))
	for i: int in outlines.size():
		var shape := _sources[i]
		outlines[i].visible = _card.visible and is_instance_valid(shape) and not shape.disabled
		if outlines[i].visible:
			outlines[i].global_transform = shape.global_transform
	if not _card.visible:
		queue_redraw()
		return
	_dot = _last.to_global(_last.center_of_mass)
	_end = _dot + _velocity.limit_length(6.0) * 0.13
	queue_redraw()
	# The inspector itself keeps updating during pause.
	_refresh_in -= delta
	if _refresh_in <= 0.0:
		_refresh_in = 0.1
		_refresh()


func _draw() -> void:
	var camera := get_viewport().get_camera_3d()
	if not is_instance_valid(_last) or camera == null or not _card.visible or camera.is_position_behind(_dot):
		return
	var xy := camera.unproject_position(_dot)
	if not camera.is_position_behind(_end):
		draw_line(xy, camera.unproject_position(_end), SHELL, 2.0, true)
	Ink.disc(self, xy, 5.0, UiTheme.INK_COLOR)
	Ink.disc(self, xy, 3.0, UiTheme.AMBER)
	for index: int in _contacts.size():
		var point := _contacts[index]
		if camera.is_position_behind(point):
			continue
		var start := camera.unproject_position(point)
		Ink.disc(self, start, 4.0, Color("ff9979"))
		var tip := point + _impulses[index].limit_length(3.0) * 0.08
		if not camera.is_position_behind(tip):
			draw_line(start, camera.unproject_position(tip), Color("ff9979"), 2.0, true)


## Show the oldest running request. Equal ages follow controller priority.
static func _holder_wait(monitors: ControllerMonitors) -> String:
	var holder := ""
	var oldest := -1
	for spot: int in range(1, 11):
		var code := "%02d" % spot
		if monitors.is_armed(code):
			var age := monitors.elapsed_ms(code)
			if age > oldest:
				oldest = age
				holder = code
	if holder.is_empty():
		return ""
	return "Holder %s    Waiting    %.1f / %d s" % [holder, oldest * 0.001, monitors.load_ms / 1000]


func _refresh() -> void:
	var rig := _floor.views[number - 1]
	var sim := _lane.machine(number)
	var link := sim.accelerator
	var code := _lane.displayed_code(number)
	var state := "Guided" if _last.freeze else ("Sleeping" if _last.sleeping else "Free")
	if _last is BowlingBall and not _last.freeze:
		state = (_last as BowlingBall).motion_phase()
	var text := PackedStringArray()
	text.append("LANE %02d    %s    %s" % [number, String(sim.state()).to_upper().replace("_", " "), code])
	var engine := "Rust" if sim.monitors.native != null else "GDScript"
	var timing := "Manual" if sim.monitors.manual_timing else "Training"
	var mechanics := "C++" if rig.driver.shaft.native != null else "GDScript"
	text.append("Controller    %s    /    %s    ·    %s" % [engine, timing, mechanics])
	if not sim.power.interlocks_closed():
		text.append("Pair interlock open    /    IL reference")
	if trace.visible:
		var end_ms := sim.clock_ms if sim.contact_stop_ms < 0 else sim.contact_stop_ms
		trace.update_trace(sim.contact_history, end_ms)
		text.append("A / SM ≤ 2%    G / OOR ≥ 98% travel")
		text.append("Detect   B 42–46   C 48–52   D 54–58%")
		text.append("Set       D 23–27   C 48–52   B 73–77%")
		text.append("%s    %.3f s" % ["Live" if sim.contact_stop_ms < 0 else "Stopped at", end_ms * 0.001])
	else:
		_body_lines(text, state)
	_drive_lines(text, rig, sim)
	var motor_issue := "" if _expert else _motor_lines(text)
	if trace.visible:
		report.text = "\n".join(text)
		return
	text.append("Table   %.0f mm     Guard contact   %.2f s" % [rig.table_depth() * 1000.0, rig.guard_probe.held_s])
	text.append("Elevator    %s     EC   %.2f s" % ["On" if rig.elevator.is_turning() else "Off", sim.monitors.elapsed_ms("EJ") * 0.001])
	var returning := "Return    %s" % ("On" if link.energized() else "Off")
	if not _expert:
		returning += "    Stall %.2f s    Heat %.0f%%" % [int(link.snapshot().stall_ms) * 0.001, link.heat_fraction() * 100.0]
	text.append(returning)
	if rig.elevator.physics != null:
		var lift := rig.elevator
		var line := "Chain %.2f m/s" % lift.chain_speed
		if not _expert:
			line += "   Peak %.0f N" % lift.physics.peak_tension(lift.advance)
		text.append(line + "   Belt %.2f m/s" % lift.belt_speed)
	if link.drum != null:
		text.append("BA   %.2f m/s    %.0f rpm    %.1f A" % [link.belt_speed, link.drum_rpm, link.drum_current])
		if link.grip_n > 0.0 and not _expert:
			text.append("Belt force   %.1f N     Nip   %.1f mm" % [link.grip_n,link.compression_m * 1000.0])
	text.append("Holders    %d/10    Above    %d/10    In feed    %d" % [rig.deck.loaded_count(), rig.deck.waiting_count(), rig.deck.pins_on_path()])
	var wait_line := _holder_wait(sim.monitors)
	if not wait_line.is_empty():
		text.append(wait_line)
	var readings := PackedStringArray()
	for i: int in NexgenCycle.TRACE_CONTACTS.size():
		var id := NexgenCycle.TRACE_CONTACTS[i]
		readings.append("%s %d" % [SwitchTrace.LABELS[i], int(_lane.sensor_reading(id, number) == "closed")])
	text.append("Closed    " + "    ".join(readings.slice(0, 5)))
	text.append("    ".join(readings.slice(5)))
	var timer := "EL   %.2f s" % (sim.monitors.elapsed_ms("EL") * 0.001)
	if not _expert:
		timer = "Conditions    %s     " % _evidence(rig, sim, motor_issue) + timer
	text.append(timer)
	text.append("DETECTION HISTORY")
	if history.is_empty():
		text.append("No stops recorded")
	for line: String in history.slice(maxi(0, history.size() - clampi(27 - text.size(), 0, 3))):
		text.append(line)
	text.append("Controller + events   %d µs      %d active bodies" % [
		_lane.dispatch_us, int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))])
	text.append("Step %.2f ms    CPU %.2f ms    %d FPS" % [_tick_s * 1000.0,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, Engine.get_frames_per_second()])
	report.text = "\n".join(text)


func _evidence(rig: PinsetterView, sim: LaneSimulation, motor_issue: String) -> String:
	var evidence := "%d active" % sim.faults.active_faults.size()
	if sim.cycle.lift_bound:
		evidence = "Lift resisted"
	elif sim.cycle.resisted_drive != &"":
		evidence = "Drive stalled at home" if sim.cycle.live_phase <= 20 else "Drive stalled"
	elif sim.cycle.guard_resisted:
		evidence = "Guard blocked"
	elif rig.deck.elevator_contact.blocking_body() != null:
		evidence = "Elevator blocked"
	elif _lane.elevator_pin_cleared(number):
		evidence = "Pin clear · Guard off" if sim.elevator_guard_off() else "Pin clear"
	elif not rig.deck.shark_pins().is_empty():
		evidence = "Guide blocked"
	elif sim.accelerator.blocked():
		evidence = "Return blocked"
	elif not motor_issue.is_empty():
		evidence = motor_issue
	elif Config.reveal_root_cause and not sim.faults.active_faults.is_empty():
		evidence = "  ".join(sim.faults.active_codes())
	return evidence


func _body_lines(text: PackedStringArray, state: String) -> void:
	text.append("%s    %.2f kg    %s" % [_last.name, _last.mass, state])
	text.append("COM    %.2f, %.2f, %.2f m" % [_dot.x, _dot.y, _dot.z])
	text.append("Speed   %.2f m/s      Spin   %.1f rad/s" % [_velocity.length(), _spin.length()])
	var blocked_by := ""
	if _last is Pin and not _expert:
		var deck := _floor.views[number - 1].deck
		var pin := _last as Pin
		if deck.transfers.stalled_pin() == pin:
			blocked_by = deck.transfers.blocking_body(pin)
		if deck.belts.solver != null:
			for pit: bool in [true, false]:
				var span := deck.belts.maximum(pit)
				text.append("%s sag  %.1f mm    %.0f N    Slip  %.2f m/s" % [
					"Pit" if pit else "Feed", span.x * 1000.0, span.y, span.w])
		var pair := deck.jaws.jaw(pin.spot)
		if pair != null:
			var left := "L*" if pair.blocked(0) else "L"
			var right := "R*" if pair.blocked(1) else "R"
			text.append("Jaw %02d   %s %.1f / %s %.1f mm   %.1f / %.1f N" % [
				pin.spot, left, pair.opening(0) * 1000.0, right, pair.opening(1) * 1000.0,
				pair.force_n(0), pair.force_n(1)])
	if not blocked_by.is_empty():
		text.append("Transfer contact   " + blocked_by)
	text.append("Net force   %s" % ("held" if _last.freeze else "%.1f N     Peak   %.1f N" % [_force.length(), _peak]))
	var impulse := 0.0
	for vector: Vector3 in _impulses:
		impulse += vector.length()
	text.append("Contacts   %d      Impulse   %.3f N·s" % [_contacts.size(), impulse])


func _drive_lines(text: PackedStringArray, rig: PinsetterView, sim: LaneSimulation) -> void:
	var drive := rig.driver.shaft
	var motions := rig.driver.active_motions()
	var stroke := "Idle"
	if not motions.is_empty():
		var motion: Dictionary = motions[0]
		for candidate: Dictionary in motions:
			if NexgenCycle.measured_stroke(candidate.component_id, candidate.action):
				motion = candidate
				break
		stroke = str(motion.action).capitalize()
		if NexgenCycle.measured_stroke(motion.component_id, motion.action):
			stroke += "    Travel %.1f%%" % (rig.stroke_probe.position(motion.action) * 0.1)
		else:
			stroke += "    %d%%" % roundi(100.0 * float(motion.time) / maxf(0.001, float(motion.to)))
	text.append("Stroke    " + stroke)
	if not sim.cycle.reverse_contact.is_empty():
		var reason := "Reversing" if sim.cycle.reversing() else ("C reached" if sim.cycle.reverse_ms < 1500 else "Time limit")
		text.append("%s    %.3f / 1.500 s" % [reason, sim.cycle.reverse_ms * 0.001])
	elif not _expert and not rig.driver.drive_fault.is_empty():
		text.append(_lane.drive_fault_status(number))
	text.append("Shaft    %s     %.1f rpm     %.1f Nm" % [drive.motor if drive.running else "Braked", drive.rpm, drive.torque_nm])
	if drive.running and drive.native != null:
		text.append("Rotor  %.0f rpm     Brake  %.1f N·m" % [drive.motor_rpm,drive.brake_nm])
	text.append("Load   %.1f kg     Drag   %.1f Nm     Slip   %.1f%%" % [drive.payload_kg, drive.drag_nm, drive.slip * 100.0])
	if not sim.cycle.live_action.is_empty():
		var direction := "Braked" if rig.driver.paused or drive.braking else ("Reverse" if sim.cycle.reversing() else "Driven")
		for item: Dictionary in motions:
			if item.action == sim.cycle.live_action and item.component_id in [NexgenCycle.TABLE, NexgenCycle.SWEEP] and item.action != &"lower_guard" and item.action != &"raise_waiting":
				text.append("Shaft phase    %.1f%%      %s" % [100.0 * float(item.time) / maxf(0.001, item.to), direction])
				break


func _motor_lines(text: PackedStringArray) -> String:
	var issue := ""
	for component: StringName in MOTOR_NAMES:
		var condition := _lane.drive_condition(number, component)
		if condition.is_empty():
			continue
		var motor: String = MOTOR_NAMES[component]
		var status := "%.1f A" % condition.current_a
		if condition.warning:
			# Multiple simultaneous issues are listed in full on F9.
			if condition.faulted:
				status = String(condition.status).get_slice(" · ", 0)
				if issue.is_empty():
					issue = motor + (" cooling" if status == "Cooling" else " fault")
			status += "  F9"
		text.append("%s    %s    Heat %.0f%%    Wear %.1f%%" % [motor, status,
			condition.heat * 100.0, condition.wear * 100.0])
	return issue
