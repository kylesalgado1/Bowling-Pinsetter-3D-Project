extends RefCounted
## Gameplay prompts only. The repair validator, safety controller and service
## objects own the checks. A dark display or RESET does not close a case.

const Locator := preload("res://scripts/highlighting/fault_locator.gd")


static func case_lane(lane: LaneController, focus: int) -> int:
	var partner := focus + 1 if focus % 2 else focus - 1
	if lane.is_case_open(focus):
		if _el_restart_pending(lane, focus) or _show_j1(lane, focus):
			return focus
		if lane.case_code(focus) not in ["75", "BA"]:
			return 0
		# On a shared trip only one side records the repair and evidence.
		if lane.case_code(focus) == "BA" and lane.is_case_open(partner) and lane.case_code(partner) == "BA" and not lane.confirmed_root_cause(partner).is_empty():
			return partner
		return focus
	if _el_restart_pending(lane, partner) or _show_j1(lane, partner):
		return partner # The rear power controls belong to the odd lane.
	if lane.is_case_open(partner) and lane.case_code(partner) in ["75", "BA"]:
		return partner
	return focus if _ba_unfinished(lane, focus) else 0


## Restarted with the pin inside. Once the pin is out of a stopped lane, the
## door, the ladder and the start key are still to come.
static func _ba_unfinished(lane: LaneController, number: int) -> bool:
	return MechanicUiText.ba_pin_left(lane, number) \
		or (MechanicUiText.ba_unverified(lane, number) and lane.machine_state(number) != &"running")


static func _el_restart_pending(lane: LaneController, number: int) -> bool:
	return lane.is_case_open(number) and lane.case_code(number) == "EL" \
		and lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING


static func _show_j1(lane: LaneController, number: int) -> bool:
	return Config.assistance_level == &"beginner" and lane.is_case_open(number) and lane.case_code(number) == "J1"


static func next_action(lane: LaneController, number: int) -> String:
	if lane == null or not (lane.is_case_open(number) or _ba_unfinished(lane, number)):
		return ""
	var first := 3 if number > 2 else 1
	var hand := HandGrab.find(lane.get_tree())
	var key := MechanicUiText.key_name(&"interact")
	var operate := MechanicUiText.key_name(&"operate_machine")
	var retry := "SET or RESET to retry. " if lane.can_request_restart(number) and not MechanicUiText.retry_code(lane, number).is_empty() else ""
	if lane.case_code(number) == "J1":
		if not _show_j1(lane, number):
			return ""
		var title := "J1   ·   Lane %02d   ·   Setting table\n" % number
		var rig := lane.machine_view(number)
		var stuck := rig.stuck_object(&"table.swing_shaft") if rig != null else null
		if stuck != null and stuck.get_meta(StuckObject.META_KIND, "") == "pin":
			return title + retry + "Look under the back-left corner by the 7 pin. [%s] Pull the angled pin." % key
		if lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING or not lane.j1_detected(number):
			if hand != null and hand.is_holding():
				return title + "[%s] Put the %s down clear of the table." % [key, MechanicUiText.held_name(hand)]
			return title + restart(lane, first, number, operate)
		return title + retry + "TS1 is closed."
	if _el_restart_pending(lane, number):
		var title := "EL   ·   Lane %02d   ·   Pin count switch %s\n" % [number, lane.sensor_reading(&"shark.pin_count_switch", number)]
		if hand != null and hand.is_holding():
			return title + "[%s] Put the %s down clear of the guides." % [key, MechanicUiText.held_name(hand)]
		return title + restart(lane, first, number, operate)
	if lane.case_code(number) == "75":
		var title := "75   ·   Lane %02d   ·   " % number
		var rig := lane.machine_view(number)
		var staged := rig != null and rig.stuck_object(NexgenCycle.SWEEP) != null
		var resisted := lane.machine(number).cycle.guard_resisted
		if not resisted and (lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING or (rig != null and not staged)):
			title += "Sweep clear\n"
			if hand != null and hand.is_holding():
				if hand.held is BowlingBall:
					return title + "[%s] Put the ball on the pit belt, or down clear of the sweep." % key
				return title + "[%s] Put the %s down away from the sweep." % [key, MechanicUiText.held_name(hand)]
			if lane.verification_status(number) != DiagnosticEngine.STATUS_PENDING and Locator.circuits_suspected(lane, number):
				# Which parts to test is a repair hint. Expert has none.
				return title + "Nothing blocks the bar." + ("" if Config.assistance_level == &"expert" else " Test the release solenoid, the G switch and their wiring.")
			return title + restart(lane, first, number, operate)
		var ball := resisted and rig != null and rig.guard_probe.contact_body is BowlingBall
		var under := "ball" if ball else "pin"
		if staged:
			under = rig.code_visuals.held_up_by()
		title += "%s under sweep\n" % under.capitalize() + retry
		if lane.enforces_safety() and not lane.is_isolated(number):
			return title + "[%s] Set lane %02d to STOP at the rear box or catwalk." % [operate, number]
		if ball:
			return title + "[%s] Grab the ball. Carry it clear of the bar and put it on the pit belt." % key
		if rig != null and rig.code_visuals.sweep_held():
			return title + "Sweep raised. [%s] Pull the %s by aiming at the %s or the bar." % [key, under, under]
		var player := PlayerController.find(lane.get_tree())
		var approach := "Face the bar across the lane. "
		if player != null and not player.is_prone():
			var taps := "again" if player.crawl_on_next_tap() else "twice"
			approach = "Press [%s] %s to crawl under the front catwalk. " % [MechanicUiText.key_name(&"crouch"), taps]
		return title + approach + "[%s] Lift the sweep bar or grab the exposed %s." % [key, under]
	var cases: Array[int] = []
	for side: int in [first, first + 1]:
		if lane.is_case_open(side) and lane.case_code(side) == "BA":
			cases.append(side)
	var restarted := cases.is_empty()
	if restarted:
		for side: int in [first, first + 1]:
			if _ba_unfinished(lane, side):
				cases.append(side)
	if cases.is_empty():
		return ""
	var affected := "Lane %02d" % cases[0] if cases.size() == 1 else "Lanes %02d/%02d" % cases
	var action := _return_action(lane, first, cases, hand, key, operate)
	if lane.can_retry_ba(number) and lane.can_request_restart(number) and MechanicUiText.return_blocked(lane, number) and (hand == null or not hand.is_holding()):
		action += "\n" + MechanicUiText.ba_retry_effect(lane, number)
	var status := "Return overheated" if lane.machine_pair(first).link.thermal_open() else "Ball return"
	if restarted:
		return ("Pin still in the accelerator" if MechanicUiText.ba_pin_left(lane, cases[0]) else "Pin out") + "   ·   %s\n" % affected + action
	return "BA   ·   %s   ·   %s\n" % [affected, status] + action


static func _return_action(lane: LaneController, first: int, cases: Array[int], hand: HandGrab, key: String, operate: String) -> String:
	var pair := lane.machine_pair(first)
	var service := lane.service_for(first)
	var ladder := RearLadder.for_gap(lane.get_tree(), first)
	var strict := lane.enforces_safety()
	var repaired := false
	var cable := false
	for number: int in [first, first + 1]:
		if lane.case_code(number) != "BA":
			continue
		if number not in cases:
			# The side that performed a shared repair may already have restarted.
			if not pair.link.latched and lane.verification_status(number) == DiagnosticEngine.STATUS_PASSED:
				repaired = true
			continue
		# An early restart fails verification but preserves the validated repair.
		if not lane.completed_steps(number).is_empty():
			repaired = true
		if lane.confirmed_root_cause(number).get("cause_id") == "as_cable":
			cable = true
	if hand != null and hand.drag_lane() > 0:
		return MechanicUiText.drag_status(hand)
	if hand != null and hand.is_holding() and hand.held is BowlingBall:
		return "[%s] Put down ball   [%s] Toss" % [key, MechanicUiText.key_name(&"toss")]
	if service != null and service.door_open():
		if hand != null and hand.is_holding():
			if hand.holding_pin():
				if service.can_prop_and_pull(hand):
					return "Aim at the ball and drag down to prop the door and pull. Remove the pin before restart."
				return "Aim away and press [%s] to put the pin down. A propped door blocks restart." % key
			return "[%s] Put the %s down clear of the door." % [key, MechanicUiText.held_name(hand)]
		var target := service.door_target()
		if target != null:
			var why := service.action_refusal(AcceleratorJam.Action.PULL_BALL if target is BowlingBall else AcceleratorJam.Action.PULL_PIN)
			if not why.is_empty():
				return why
			if target is BowlingBall:
				return MechanicUiText.drag_offer(service) if service.needs_drag(target) else "[%s] Pick up the stopped ball." % key
			if service.waiting_ball() != null:
				return "[%s] Pull out the jammed %s to free the ball." % [key, service.object_name()]
			var pull := "[%s] Pull out the jammed %s." % [key, service.object_name()]
			return pull + "\n" + MechanicUiText.PIN_DRAG_OFFER if service.wedged_pin() != null else pull
		if service.door_propped():
			return "Unsafe to restart. [%s] Remove the pin blocking the mini door." % key
		return "[%s] Close the mini door before restarting." % operate
	var jammed := MechanicUiText.return_blocked(lane, first)
	var practice := lane.can_retry_ba(cases[0])
	if (practice or repaired) and not jammed:
		if hand != null and hand.is_holding() and hand.held != ladder:
			return "[%s] Put the %s down clear of the return." % [key, MechanicUiText.held_name(hand)]
		if strict and ladder != null and not ladder.is_home():
			if not ladder.carried and service != null and service.waiting_ball() != null and service.ball_stop_reason().is_empty():
				return "[%s] Open the mini door for the waiting ball, or refit the ladder to let it return on restart." % operate
			var action := "[%s] Reinstall the ladder at its mount." if ladder.carried else "[%s] Pick up the ladder to refit it at the rear."
			return action % key
		var waiting := ""
		if not strict and service != null and service.waiting_ball() != null and service.action_refusal(AcceleratorJam.Action.PULL_BALL).is_empty():
			waiting = "[%s] Open the mini door for the waiting ball, or let it return on restart.\n" % operate
		if practice:
			# Use the eligible lane first. The other side might still have a
			# switch at STOP even though both share the same return.
			for number: int in cases:
				if lane.can_request_restart(number):
					return waiting + "Return clear. " + restart(lane, first, number, operate)
			return waiting + "Return clear. " + restart(lane, first, cases[0], operate)
		if pair.link.latched:
			if not pair.link.reset_switches_off():
				return waiting + _stop_return(pair, first, operate)
			var target := "both switches" if pair.link.trip_slot < 0 else "lane %02d" % (first + pair.link.trip_slot)
			return waiting + "Keep %s at STOP for %d s more." % [target, ceili(pair.link.next_deadline_ms() / 1000.0)]
		# Once the latch clears, only the open cases still need a restart.
		for number: int in cases:
			var switches := lane.machine(number).safety
			if switches.stop_run_at_stop or switches.mechanic_stop_switch_off or MechanicUiText.needs_pf_acknowledgement(lane, number):
				return waiting + restart(lane, first, number, operate)
		return waiting + restart(lane, first, cases[0], operate)
	var owner := service.owner_number() if service != null else first
	if strict and not pair.link.all_stopped():
		for side: int in [first, first + 1]:
			if not lane.machine(side).safety.stopped_for_service():
				return "[%s] Set lane %02d to STOP at the rear box or catwalk. Both lanes share this accelerator." % [operate, side]
		return "Wait for the shared accelerator to stop."
	if cable or not jammed:
		var menu := MechanicUiText.key_name(&"action_menu")
		var diagnosis := "No blockage detected. [%s] AS cable inspection" % menu
		if cable:
			diagnosis = "AS cable fault. [%s] Reconnect plug   [%s] Cable options" % [key, menu]
		if service != null and service.door_target() is BowlingBall:
			var step := service.ball_stop_reason()
			if step.is_empty():
				step = service.service_refusal()
			if step.is_empty():
				step = "[%s] Open the mini door to retrieve the waiting ball." % operate
			return step + "\n" + diagnosis
		return diagnosis
	var ball_first := service.door_target() is BowlingBall
	if ball_first:
		var step := service.ball_stop_reason()
		if not step.is_empty():
			return step
	if ladder != null and ladder.is_home():
		if not ball_first and not service.blocked():
			return "[%s] Grab the exposed %s on lane %02d. Remove the rear ladder for more reach." % [key, service.object_name(), owner]
		return "[%s] Take the red rear ladder off its mount to reach the channel." % key
	if ladder != null and ladder.carried:
		return "Turn away from the mount. [%s] Set the ladder down behind the grating." % key
	var why := service.service_refusal()
	if not why.is_empty():
		return why
	var inside := "Then drag the ball down and sideways through the opening."
	if service.stuck_pin() != null:
		if ball_first:
			inside = "Drag the nearest ball first. Clear all balls in front of the %s." % service.object_name()
		else:
			inside = "Remove the jammed %s first." % service.object_name()
	return "Aim at either mini door and press [%s] or [%s] to open it.\n" % [key, operate] + inside


static func _stop_return(pair: LanePair, first: int, operate: String) -> String:
	var target := "both lanes"
	if pair.link.trip_slot >= 0:
		target = "lane %02d" % (first + pair.link.trip_slot)
	else:
		for i: int in 2:
			if pair.lane(i).safety.stop_run_at_stop:
				target = "lane %02d" % (first + 1 - i)
	return "[%s] Set %s to STOP using the rear or catwalk NEXGEN switch." % [operate, target]


static func restart(lane: LaneController, first: int, number: int, operate: String) -> String:
	var power := lane.machine_pair(first).power
	if power.locked_out:
		return "Leave the machine. [%s] Remove lockout at the rear MAIN POWER switch." % MechanicUiText.key_name(&"toggle_lockout")
	if not power.main_power_on:
		return "[%s] Turn MAIN POWER ON at the rear safety panel." % operate
	if power.estop_pressed:
		return "[%s] Release the emergency stop on the safety panel." % operate
	if not power.beam_clear():
		return "Move clear of the photosensor beam at the front of the lanes."
	if not power.interlocks_closed():
		return "A rear door or masking unit interlock is open."
	if power.restart_photosensors_led():
		return "[%s] Press PHOTO RESTART below the rear controls on lane %02d." % [operate, first]
	if power.ready_for_restart():
		return "[%s] Press the blue RESTART button on the rear safety panel." % operate
	if lane.can_request_restart(number):
		return "[%s] Press SET or RESET for lane %02d at the rear box or catwalk." % [operate, number]
	if MechanicUiText.needs_pf_acknowledgement(lane, number):
		return "[%s] Lane %02d · %s" % [operate, number, lane.set_blocker(number)]
	if lane.machine(number).safety.mechanic_stop_switch_off:
		return "[%s] Switch lane %02d to REAR RUN below RESET." % [operate, number]
	if lane.machine(number).safety.stop_run_at_stop:
		return "[%s] Switch lane %02d from STOP to RUN at the rear box or catwalk." % [operate, number]
	return lane.set_blocker(number)
