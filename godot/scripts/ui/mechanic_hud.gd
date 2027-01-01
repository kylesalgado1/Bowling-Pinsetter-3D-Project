class_name MechanicHud
extends Control
## The mechanic's HUD (Track 3 deliverable 7), shown in the mechanic role only. Display only: it
## has no control that repairs, clears a code or verifies anything; the action menu it owns
## (ActionMenu, F) sends interactions to InteractionSystem.perform and the core decides.
##
## Shows:
## - a compact live readout at rest. H expands the full status and assistance panels.
##   Both layouts show help for 75, BA and EL restart while step guidance is allowed.
## - a switch's current position, next action and effect when it is under the dot. Direct
##   operations belong to InteractionSystem and do not replace the repair selection.
## - an aiming dot at the centre (CrosshairDot): idle, a part or control to select (ring), something
##   to grab (grab colour), out of arm's reach (dimmed) or holding; under it a context prompt
##   ("[E] Grab pin", "[E] Select Swing shaft", "[E] Put down pin", "Too far - step closer") and,
##   for a few seconds, the reason of the last refusal (reach, a grab rule, the core's);
## - an Intermediate safety audit count and a short reminder after a skipped step.
## - an Expert safety banner at the top while the mechanic's body is inside the pinsetter's
##   working envelope and the machine is not isolated: "STOP THE PINSETTER BEFORE SERVICE" and its citation
##   on a second line; the documented step and its full citation (read from data,
##   GS-TS-47-902739-000 p.6-3, Pinsetter Clearing Procedure After Stop, step 1) are its tooltip,
##   shown when the free mouse hovers it;
## - "Machine short of pins (N missing)" while the cycle waits for holders the machine cannot fill
##   because pins are in the mechanic's hand or left outside the machine (PinDeck.pins_short);
## - with a tool in the hand, the prompt says what E does: select the part or control under the
##   dot (the tool stays in the hand), or put the tool down;
## - the hovered and the selected component (ComponentRegistry.display_name); the tool in hand with
##   the T / G hints; the mechanic's controls (MechanicUiText.controls_help);
## - the core's answer to the last interaction, with a blocked reason verbatim and prominent;
## - what the last inspect or measure observed (EventBus.observation_made);
## - safety (LaneController.is_isolated, safety_flags), the machine state and the displayed code
##   (with its meaning: an error code's title or, for PF, the power failure state's name; dark
##   without Nexgen power);
## - the GS-X lane pair: the partner lane's (lane 2) machine state, display, trouble light and
##   STOP/RUN switch, and the Safety Power Controller (main power switch, lockout, e-stop, lit LEDs),
##   all read from the core (LaneController.lane_view, safety_controller_state);
## - repair progress and the verification status: per documented procedure (its id, completed /
##   total) only while permissions.step_guidance, else only the count of validated steps (the
##   procedure ids name the documented causes, which the expert level does not hint at);
## - by assistance level, from the AssistanceFilter snapshot (lane.context_snapshot()):
##   the documented steps of the case code only while permissions.step_guidance, the suspected
##   causes only while permissions.highlight_suspects, the confirmed cause only from
##   confirmed_root_cause (the diagnostic engine's);
## - a legend of the highlight colours (HighlightService.COLORS).
## Every Brunswick fact on it is read from data (procedures, error codes, registry names).

const JamGuidance := preload("res://scripts/ui/jam_guidance.gd")
const RepairSteps := preload("res://scripts/ui/repair_steps.gd")
const PANEL_WIDTH: float = 360.0
## The panels never take more than this share of the screen height; longer content is clipped by
## a ScrollContainer (scrollable with the wheel while the cursor is free).
const PANEL_MAX_HEIGHT_SHARE: float = 0.62
## Room left at the right edge for the assistant's tab.
const RIGHT_EDGE_CLEARANCE: float = 56.0
const LEGEND: Array[Array] = [
	[&"confirmed", "Confirmed cause"],
	[&"suspected", "Suspected"],
	[&"repair_step", "Repair step"],
	[&"verified", "Verified"],
	[&"selected", "Selected"],
]
const VERIFICATION_COLORS: Dictionary = {
	&"passed": UiTheme.OK_COLOR,
	&"failed": UiTheme.FAULT_COLOR,
	&"pending": UiTheme.WARN_COLOR,
}

## How long the last refusal stays under the dot (seconds).
const REASON_SHOW_S: float = 5.0
const AUDIT_SHOW_S := 3.0
## Width of the top banners (fits between the side panels at 1280 px).
const BANNER_WIDTH: float = 440.0
const AQUA: Color = UiTheme.TEXT_COLOR

## The action menu (a modal child).
var action_menu: ActionMenu = null
## Centre of the view: the dot, the prompt under it and the last refusal's reason.
var crosshair: CrosshairDot = null
var prompt_label: Label = null
var reason_label: Label = null
var control_title: Label = null
var control_effect: Label = null
## The stop-the-pinsetter-first banner (shown only inside the envelope while not isolated).
var safety_warning: Label = null
var audit_reminder: Label
var _audit_left := 0.0
## "Machine short of pins (N missing)" (see the header).
var pins_hint_label: Label = null
var controls_label: Label = null
## Readouts (public for tests and other panels; display only).
var hovered_label: Label = null
var selected_label: Label = null
var tool_label: Label = null
var result_label: Label = null
var blocked_label: Label = null
var observation_label: Label = null
var note_label: Label = null
var safety_label: Label = null
var switches_label: Label = null
var state_label: Label = null
var code_label: Label = null
## The partner lane (lane 2 of the pair) and the Safety Power Controller (see the header).
var partner_label: Label = null
var controller_label: Label = null
var progress_box: VBoxContainer = null
var verification_label: Label = null
var guidance_box: VBoxContainer = null
var suspects_box: VBoxContainer = null
var confirmed_label: Label = null
var legend_box: VBoxContainer = null

var _dirty: bool = true
var machine_number: int = 1
var _interaction: InteractionSystem = null
var _observation: Dictionary = {}
var _scrolls: Array[ScrollContainer] = []
var _reason_until_ms: int = 0
var _kick_until_ms := 0
var _compact: PanelContainer
var _brief_lane: Label
var _brief_state: Label
var _brief_safety: Label
var _brief_tool: Label
var _jam_number := 0
var _ba_status := ""
var _jam_labels: Array[Label] = []
var _coach_label: Label
var _finding: Label
var _detail_step: Label
var _compact_jam: Label
var _prompt_panel: PanelContainer
var _markers := preload("res://scripts/ui/machine_markers.gd").new()
var sideways_label: Label
var sweep_label: Label
var inspection_button: Button
var _inspection_row: HBoxContainer
var _lean_controls: PanelContainer
var _lean_depth: ProgressBar


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_markers)
	_build_crosshair()
	_build_left()
	_build_right()
	_build_compact()
	_show_details(false)
	action_menu = ActionMenu.new()
	action_menu.name = "ActionMenu"
	add_child(action_menu)
	action_menu.chosen.connect(_on_menu_chosen)
	for bus_signal: Signal in [EventBus.machine_state_changed, EventBus.display_changed, EventBus.trouble_light_changed, EventBus.interaction_result, EventBus.repair_step_validated, EventBus.verification_changed, EventBus.stop_run_changed, EventBus.mechanic_stop_switch_changed, EventBus.controller_reset, EventBus.fault_raised, EventBus.tool_changed, EventBus.session_started, EventBus.nexgen_power_changed, EventBus.safety_controller_changed, EventBus.partner_machine_state_changed, EventBus.partner_display_changed, EventBus.partner_trouble_light_changed, EventBus.lane_input, EventBus.main_power_lockout_changed, EventBus.emergency_stop_changed, EventBus.main_power_switch_changed]:
		_connect_dirty(bus_signal)
	var controller := LaneController.find(get_tree())
	if controller != null:
		controller.machine_component_changed.connect(_on_machine_component_changed)
		for source: Signal in [controller.machine_fault_raised, controller.machine_verification_changed, controller.machine_phase_changed]:
			_connect_dirty(source)
	var controls := OperatorControls.find(get_tree())
	if controls != null:
		_connect_dirty(controls.operated)
	var hand := HandGrab.find(get_tree())
	if hand != null:
		_connect_dirty(hand.held_changed)
	EventBus.selection_changed.connect(_on_selection_changed)
	EventBus.observation_made.connect(_on_observation)
	EventBus.safety_skipped.connect(_on_safety_skipped)
	EventBus.player_role_changed.connect(_on_role_changed)
	EventBus.lane_reset.connect(_on_lane_reset)
	Config.settings_changed.connect(_mark_dirty)
	_update_visibility()


func _on_machine_component_changed(number: int, id: StringName, field: StringName, _value: Variant) -> void:
	if number == machine_number and field == ComponentStore.FIELD_SENSOR_STATE and MechanicUiText.affects_retry_hint(id):
		_mark_dirty()


## Marks the readouts for a refresh on the next frame (signals arrive while the core is mid-event).
func _mark_dirty() -> void:
	_dirty = true


## Connects a signal of any arity to _mark_dirty (its arguments are not needed: refresh re-reads).
func _connect_dirty(source: Signal) -> void:
	var count: int = 0
	for info: Dictionary in source.get_object().get_signal_list():
		if StringName(str(info.get("name", ""))) == source.get_name():
			count = (info.get("args", []) as Array).size()
	source.connect(_mark_dirty.unbind(count) if count > 0 else _mark_dirty)


func _process(delta: float) -> void:
	if audit_reminder.visible:
		_audit_left -= delta
		if _audit_left <= 0.0:
			audit_reminder.hide()
	if _interaction == null:
		_connect_interaction()
	var changed := _dirty
	if visible and not changed and not _ba_status.is_empty():
		changed = _ba_status != MechanicUiText.ba_pair_status(LaneController.find(get_tree()), machine_number)
	if visible and (changed or _focus_number() != machine_number):
		refresh()
	if visible:
		if _jam_number != 0:
			_update_jam_hint(LaneController.find(get_tree()))
		refresh_crosshair(delta, changed)


## Hand, ladder, posture and door state can change without a diagnostic event.
## Only the live hint needs updating then, not the full assistance snapshot.
func _update_jam_hint(lane: LaneController) -> void:
	var hint := JamGuidance.next_action(lane, _jam_number) if _jam_number != 0 else ""
	if _jam_labels[0].text == hint:
		return
	# A loose ball can roll back into the return without a new case event.
	if _jam_number != 0 and lane.can_retry_ba(_jam_number):
		_mark_dirty()
	for label: Label in _jam_labels:
		label.text = hint
		label.visible = not hint.is_empty()
	_compact.reset_size.call_deferred()
	_fit_panels.call_deferred()


## The dot, the prompt, the refusal line and the safety warning (every frame: they follow the view).
func refresh_crosshair(delta := 0.0, changed := false) -> void:
	var view: Dictionary = crosshair_view()
	_markers.install_target = view.get("install_target", &"")
	_markers.door_lane = view.get("door_lane", 0)
	_markers.sync(delta, changed, view.get("sock", {}), is_visible_in_tree() and (_interaction == null or _interaction.input_enabled), machine_number)
	_guide_dot(view, _markers.coach)
	var instruction: String = _markers.coach.get("text", "")
	var has_part: bool = _markers.coach.get("part", &"") != &""
	# Prefer the live ladder/door and jam prompts until a kit is needed.
	var show_job: bool = has_part or _markers.coach.get("inspection", false)
	if not show_job and not _compact_jam.text.is_empty():
		instruction = ""
	_compact_jam.visible = not show_job and not _compact_jam.text.is_empty()
	var result: String = _markers.coach.get("result", "")
	if instruction != _coach_label.text or _finding.text != result:
		_finding.text = result
		_finding.visible = not result.is_empty()
		var repair: bool = _markers.coach.get("action") in [&"adjust", &"connect", &"replace"]
		_finding.add_theme_color_override(&"font_color", UiTheme.AMBER if repair else UiTheme.TEXT_COLOR)
		_coach_label.text = instruction
		_coach_label.visible = not instruction.is_empty()
		_detail_step.text = (result + "\n" + instruction).strip_edges()
		_detail_step.visible = _markers.coach.has("target") and not _detail_step.text.is_empty()
		_compact.reset_size.call_deferred()
		_fit_panels.call_deferred()
	var player: PlayerController = PlayerController.find(get_tree())
	var can_act := player != null and (_interaction == null or _interaction.input_enabled)
	_update_inspection(player, can_act)
	var show_route := can_act and not _inspection_row.visible
	sweep_label.text = player.sweep_prompt() if show_route else ""
	if show_route and sweep_label.text.is_empty():
		# Always show a usable climb. When the dot is on a guided repair,
		# a blocked climb warning can read like a step in that repair.
		sweep_label.text = player.descent_prompt(not view.has("guided"))
	sweep_label.visible = not sweep_label.text.is_empty()
	sideways_label.text = player.sideways_hint() if player != null else ""
	sideways_label.visible = show_route and not sweep_label.visible and not view.has("jam") and not sideways_label.text.is_empty()
	# Looking through the bar can pick a distant pin. Its reach warning
	# would contradict the nearby crossing prompt.
	if sweep_label.visible and (player.is_climbing() or (view.state == CrosshairDot.STATE_OUT_OF_REACH and not view.has("mantle"))):
		view = {"state": CrosshairDot.STATE_IDLE, "prompt": ""}
	elif not sweep_label.visible and show_route and not view.has("title") and not view.has("mantle"):
		var climb: String = player.catwalk_prompt()
		if not climb.is_empty() and (player.is_climbing() or view["state"] in [CrosshairDot.STATE_IDLE, CrosshairDot.STATE_OUT_OF_REACH]):
			view["prompt"] = climb
		elif not climb.is_empty() and view.get("installed_ladder", false):
			view["prompt"] = "%s     %s" % [climb, view["prompt"]]
	crosshair.set_state(view["state"] as StringName)
	control_title.text = str(view.get("title", ""))
	control_effect.text = str(view.get("effect", ""))
	control_title.visible = not control_title.text.is_empty()
	control_effect.visible = not control_effect.text.is_empty()
	prompt_label.text = str(view["prompt"])
	prompt_label.visible = not prompt_label.text.is_empty()
	var reason: String = _interaction.last_blocked_reason if _interaction != null else ""
	var until_ms: int = _reason_until_ms
	# A refused crawl toggle (no room to get up, crouch first) shows on the same line when it is
	# newer than the interaction's refusal.
	var show_ms: int = int(REASON_SHOW_S * 1000.0)
	if player != null and not player.crawl_refusal.is_empty() and player.crawl_refusal_ms >= _reason_until_ms - show_ms:
		reason = player.crawl_refusal
		until_ms = player.crawl_refusal_ms + show_ms
	reason_label.text = reason
	reason_label.visible = not reason.is_empty() and reason != prompt_label.text and Time.get_ticks_msec() < until_ms
	_prompt_panel.visible = (prompt_label.visible or reason_label.visible) and (_interaction == null or _interaction.input_enabled)
	var warn: bool = safety_warning_shown()
	if warn and safety_warning.text.is_empty():
		safety_warning.text = MechanicUiText.stop_first_banner()
		safety_warning.tooltip_text = MechanicUiText.stop_first_warning()
	safety_warning.visible = warn
	var short: int = pins_short()
	pins_hint_label.text = "Machine short of pins (%d missing): put back the pins taken out" % short if short > 0 else ""
	pins_hint_label.visible = short > 0
	if warn or audit_reminder.visible or short > 0:
		_place_banners()


## Match the F menu when the dot is already on the suggested part. Preserve
## normal grab, install and reach messages, including the AS plug handle.
func _guide_dot(view: Dictionary, job: Dictionary) -> void:
	if _interaction == null or view.state != CrosshairDot.STATE_INTERACT or view.has("install_target") or view.has("title"):
		return
	var aimed := _interaction.hovered_id
	if job.has("restart"):
		var serviced := ComponentRegistry.mounted_id(NexgenCycle.G, job.number)
		if aimed == serviced or serviced in ActionMenu.fittings_for(aimed):
			view.guided = true
			view.prompt = job.restart
			return
	if not job.has("target"):
		return
	var target: StringName = job.target
	# Switch A has its own route behind the cluster.
	var behind := ComponentRegistry.base_id(target) != NexgenCycle.A and target in ActionMenu.fittings_for(aimed)
	if aimed != target and not behind:
		return
	view.guided = true
	var part := RepairSteps.label(target)
	if behind and _interaction.selected_id != target:
		var cover := "sweep release" if ComponentRegistry.base_id(aimed) == &"sweep.release" else RepairSteps.label(aimed)
		view.prompt = "[F] Mounted parts → %s" % part if _interaction.selected_id == aimed else "[E] Select %s to reach %s" % [cover, part]
		return
	_markers.install_target = target
	if _interaction.selected_id != target:
		view.prompt = "[E] Select %s" % part
	elif job.action == &"measure" and _interaction.current_tool != RepairValidator.TOOL_OHMMETER:
		view.prompt = "[F] Equip ohmmeter → Measure"
	else:
		view.prompt = "[F] %s   ·   %s" % [String(job.action).capitalize(), part]


## Training and Expert Challenge have their own top-centre panel. Keep the warning clear of it.
func _place_banners() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var challenge: Control = ui.panel("challenge_hud") if ui != null else null
	var top: float = 6.0
	if challenge != null and challenge.is_visible_in_tree():
		var panel: Control = challenge.get_node_or_null("Panel") as Control
		if panel != null:
			top += panel.get_global_rect().end.y - get_global_rect().position.y
	safety_warning.position.y = top
	audit_reminder.position.y = top
	if safety_warning.visible:
		top += safety_warning.size.y + 4.0
	elif audit_reminder.visible:
		top += audit_reminder.size.y + 4.0
	pins_hint_label.position.y = top


## Pins the waiting cycle cannot get (0 unless it waits for pins that are out of the machine).
func pins_short() -> int:
	var controller: LaneController = LaneController.find(get_tree())
	var lane: BowlingLane = controller.get_parent() as BowlingLane if controller != null else null
	if lane == null or lane.cycles.size() < machine_number:
		return 0
	var cycle := lane.cycles[machine_number - 1]
	var deck := lane.views[machine_number - 1].deck
	if not cycle.waiting_for_pins() or deck.pins_out_of_machine() == 0:
		return 0
	return deck.pins_short(cycle.waiting_holders())


## The prompt of an operator control follows the switch's actual position, including changes
## made on the remote panel. A tool reserves the mouse button for tossing.
func _control_view(id: StringName, lane: LaneController, hit: Dictionary, holding: bool) -> Dictionary:
	var hint: Dictionary = MechanicUiText.control_hint(id, lane)
	var reach: float = InteractionSystem.reach_for(hit)
	if _interaction.hit_distance(hit) > reach:
		hint["state"] = CrosshairDot.STATE_OUT_OF_REACH
		hint["prompt"] = _too_far_prompt(hit, reach)
		return hint
	var actions: PackedStringArray = PackedStringArray()
	var key: String = MechanicUiText.key_name(&"operate_machine")
	if not holding and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		key += " / Click"
	if not str(hint["action"]).is_empty():
		actions.append("[%s] %s" % [key, hint["action"]])
	if not str(hint["lockout"]).is_empty():
		actions.append("[%s] %s" % [MechanicUiText.key_name(&"toggle_lockout"), hint["lockout"]])
	if holding:
		actions.append("[%s] Select" % MechanicUiText.key_name(&"interact"))
	hint["state"] = CrosshairDot.STATE_INTERACT
	hint["prompt"] = "     ".join(actions)
	return hint


func _kick_prompt(target: Dictionary) -> Dictionary:
	var key := MechanicUiText.key_name(&"operate_machine")
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		key += " / Click"
	var prompt: String = target.refusal
	if prompt.is_empty():
		prompt = "[%s] Kick %s" % [key, "pit board" if target.board else "red plate"]
	var title := "Pit board" if target.board else "Pin feed deflector"
	var effect := "Bounce a trapped ball off the board to free pins." if target.board else "Nudge nearby pins toward the elevator."
	var last := _interaction.last_result
	if last != null and last.component_id == _interaction.hovered_id and Time.get_ticks_msec() < _kick_until_ms:
		effect = last.reason
	return {"state": CrosshairDot.STATE_OUT_OF_REACH if target.reason_id == InteractionSystem.OUT_OF_REACH else CrosshairDot.STATE_INTERACT,
		"title": "%s  ·  Lane %02d" % [title, target.number], "effect": effect, "prompt": prompt}


func _accelerator_prompt(access: AcceleratorJam, hit: Dictionary, hand: HandGrab) -> Dictionary:
	var verb := access.action(hit, hand)
	if verb == AcceleratorJam.Action.NONE:
		return {}
	if _interaction.hit_distance(hit) > access.reach(hit):
		return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": "Move closer to the rear of the accelerator."}
	var key := MechanicUiText.key_name(&"interact")
	var operate := MechanicUiText.key_name(&"operate_machine")
	var side := access.aimed_side(hit)
	var door_label := "Lane %02d" % (access.first + side)
	if verb in [AcceleratorJam.Action.OPEN, AcceleratorJam.Action.CLOSE]:
		key = operate if hand.holding_pin() else key + " / " + operate
	var why := access.action_refusal(verb, hit)
	if not why.is_empty():
		return {"state": CrosshairDot.STATE_INTERACT, "prompt": why}
	var prompt := ""
	match verb:
		AcceleratorJam.Action.OPEN:
			prompt = "Open mini door  ·  " + door_label
		AcceleratorJam.Action.CLOSE:
			prompt = "Close mini door  ·  " + door_label
		AcceleratorJam.Action.PROP:
			if access.can_prop_and_pull(hand):
				return {"state": CrosshairDot.STATE_GRAB, "prompt": "[%s] Prop mini door with pin\nOr hold left mouse and drag down to prop and pull." % key}
			prompt = "Prop mini door with pin  ·  Blocks restart"
		AcceleratorJam.Action.REMOVE_PROP:
			prompt = "Remove pin blocking mini door"
		AcceleratorJam.Action.PULL_BALL, AcceleratorJam.Action.PULL_PIN:
			if verb == AcceleratorJam.Action.PULL_BALL and access.needs_drag(access.pull_target(hit)):
				var offer := MechanicUiText.drag_offer(access, side)
				if access.action_refusal(AcceleratorJam.Action.CLOSE, hit).is_empty():
					offer += "    [%s] Close" % operate
				return {"state": CrosshairDot.STATE_GRAB, "prompt": offer}
			prompt = "Pull out jammed " + access.object_name() if verb == AcceleratorJam.Action.PULL_PIN else "Pick Up Ball"
			if access.door_propped(side):
				prompt += "  ·  Pin blocks door"
			elif access.action_refusal(access.door_action(hit), hit).is_empty():
				prompt += "    [%s] %s mini door  ·  %s" % [operate, "Close" if access.door_open(side) else "Open", door_label]
			if verb == AcceleratorJam.Action.PULL_PIN and access.wedged_pin() != null:
				prompt += "\n" + MechanicUiText.PIN_DRAG_OFFER
	return {"state": CrosshairDot.STATE_GRAB, "prompt": "[%s] %s" % [key, prompt]}


## What the dot shows now: state, prompt and, for a control, a title and effect.
func crosshair_view() -> Dictionary:
	var hand: HandGrab = HandGrab.find(get_tree())
	var interact_key: String = MechanicUiText.key_name(&"interact")
	var hit: Dictionary = _interaction.hovered_hit if _interaction != null else {}
	if hit.has("collider") and not is_instance_valid(hit["collider"]):
		hit = {}
	if hand != null and not hand.is_holding() and not hit.is_empty():
		hit = _interaction.shark_grab_target(hit)
	var mechanic: PlayerController = PlayerController.find(get_tree())
	if mechanic != null and mechanic.mantle_progress() >= 0.0:
		var direction := "Climbing down" if mechanic.descending_catwalk() else "Climbing up"
		return {"state": CrosshairDot.STATE_IDLE, "prompt": direction, "mantle": true}
	if hand != null and hand.drag_lane() > 0:
		return {"state": CrosshairDot.STATE_HOLDING, "prompt": MechanicUiText.drag_status(hand), "jam": true}
	if hand != null and hand.held is InteractionSystem.ReturnPlunger:
		var offer := (hand.held as InteractionSystem.ReturnPlunger).offer(hit)
		if offer.is_empty():
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": "Aim at the floor hatch by the ball rack    [%s] Return plunger" % interact_key}
		if offer.has("reason"):
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": offer.reason, "jam": true}
		if offer.get("close", false):
			return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] Close floor hatch" % interact_key, "jam": true}
		if offer.open:
			return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] Open floor hatch on lane %02d" % [interact_key, offer.lane], "jam": true}
		return {"state": CrosshairDot.STATE_HOLDING, "prompt": InteractionSystem.ReturnPlunger.hint(offer.ball), "jam": true}
	var control: StringName = InteractionSystem.aimed_control(hit, hand)
	if not control.is_empty():
		var lane: LaneController = LaneController.find(get_tree())
		if lane != null:
			return _control_view(control, lane, hit, hand != null and hand.is_holding())
	if hand != null and hand.held_kind == HandGrab.KIND_SPARE:
		var name_in_hand := MechanicUiText.held_name(hand)
		var returning := InteractionSystem.at_shelf(hit)
		var target := InteractionSystem.spare_target(hand, hit)
		if returning or not target.is_empty():
			if _interaction.hit_distance(hit) > InteractionSystem.HAND_REACH_M:
				return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": _too_far_prompt(hit, InteractionSystem.HAND_REACH_M)}
			var verb := "Return" if returning else "Install"
			return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] %s %s" % [interact_key, verb, name_in_hand], "install_target": target}
		return {"state": CrosshairDot.STATE_IDLE, "prompt": "%s   ·   [%s] Fit at matching part or return at shelf" % [name_in_hand, interact_key]}
	var access := AcceleratorJam.target(hit)
	if access != null and hand != null:
		var prompt := _accelerator_prompt(access, hit, hand)
		if not prompt.is_empty():
			prompt["jam"] = true
			if access.in_service_reach() and (access.door_open() or prompt.state == CrosshairDot.STATE_GRAB):
				prompt["door_lane"] = access.first + access.aimed_side(hit)
			return prompt
	if hand != null and hand.is_holding():
		if hand.held is ElevatorRearGuard:
			var guard := hand.held as ElevatorRearGuard
			var install := guard.aims_at_mount(mechanic, hit)
			var action := "Reinstall rear elevator guard" if install else "Lay guard on clear floor"
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": "[%s] %s" % [interact_key, action]}
		if hand.held is RearLadder:
			var ladder: RearLadder = hand.held as RearLadder
			var install: bool = ladder.can_install_from(PlayerController.find(get_tree()))
			var action: String = "Install %s" if install else "Lay down %s behind the grating"
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": "[%s] %s" % [interact_key, action % ladder.carry_name()]}
		var put_down: String = "[%s] Put down %s   [%s] Toss" % [interact_key, MechanicUiText.held_name(hand), MechanicUiText.key_name(&"toss")]
		if hand.held is Pin and (hand.held as Pin).shark_return:
			var source := hand.held.get_parent() as PinDeck
			if source != null and source.shark_pins().size() == 1:
				put_down = "[%s] Drop   [%s] Toss   ·   One pin still jammed" % [interact_key, MechanicUiText.key_name(&"toss")]
		if hand.holding_pin():
			var rig := CameraRig.find(get_tree())
			if rig == null or not rig.is_focusing():
				put_down += "   [Right-drag] Rotate   [Scroll] In / out"
		var sock := hand.sock_offer()
		if not sock.is_empty():
			var keys := MechanicUiText.sock_keys(get_tree())
			var side := "left" if sock.side < 0.0 else "right"
			var feed := "%s to feed %s sock chute" % [keys, side]
			if sock.get("active", false):
				feed = "Aligning pin  ·  Cancel with %s" % keys
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": feed + "\n" + put_down, "sock": sock}
		if hand.held_kind == HandGrab.KIND_TOOL and InteractionSystem.selects_while_holding(hit):
			var reach_tool: float = InteractionSystem.reach_for(hit)
			if _interaction.hit_distance(hit) > reach_tool:
				return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": _too_far_prompt(hit, reach_tool)}
			var what: String = ComponentRegistry.display_name(hit.get("component_id", &"")) if not StringName(hit.get("component_id", &"")).is_empty() else HandGrab.item_name(hit)
			return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] Select %s   (%s in hand)" % [interact_key, what, MechanicUiText.held_name(hand)]}
		return {"state": CrosshairDot.STATE_HOLDING, "prompt": put_down}
	if mechanic != null:
		var mantle: Dictionary = mechanic.mantle_offer(hit)
		if mantle.has("blocked"):
			return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": mantle["blocked"], "mantle": true}
		if not mantle.is_empty():
			return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] Climb Up" % interact_key, "mantle": true}
	if hit.is_empty():
		return {"state": CrosshairDot.STATE_IDLE, "prompt": ""}
	var kick := _interaction.kick_target(hit, hand)
	if not kick.is_empty():
		return _kick_prompt(kick)
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	var grabbable: bool = hand != null and hand.is_grabbable(hit)
	if mechanic != null and mechanic.inspection is PlayerController.PitInspection and not grabbable \
			and ComponentRegistry.base_id(component) in [&"ball_return.transport_band", &"lane.pit", PairReturn.PIT_BOARD]:
		return {"state": CrosshairDot.STATE_IDLE, "prompt": "Aim at a loose ball or pin   [Click] Grab"}
	var tool: StringName = InteractionSystem.tool_of_prop(prop)
	if not grabbable and component.is_empty() and tool == InteractionSystem.NO_TOOL:
		return {"state": CrosshairDot.STATE_IDLE, "prompt": ""}
	var reach: float = InteractionSystem.reach_for(hit)
	if _interaction.hit_distance(hit) > reach:
		# Pulling the last pin exposes the guide beneath it. There is
		# nothing left to crouch for while waiting for the restart.
		if not grabbable and ComponentRegistry.base_id(component) in SharkDrive.GRAB_SURFACES:
			var lane := LaneController.find(get_tree())
			var number := maxi(1, ComponentRegistry.instance_lane(component))
			if lane != null and not lane.enforces_safety() and lane.case_code(number) == "EL" \
					and lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING:
				return {"state": CrosshairDot.STATE_IDLE, "prompt": ""}
		var stray := AcceleratorJam.for_stray(hit.get("collider") as Node)
		var why := stray.stray_refusal(hit.collider) if stray != null else ""
		return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": _too_far_prompt(hit, reach) if why.is_empty() else why}
	var sweep := MachineCodeVisuals.sweep_target(get_tree(), hit)
	if sweep != null:
		return {"state": CrosshairDot.STATE_GRAB, "jam": true, "prompt": sweep.sweep_prompt(hit)}
	if grabbable:
		var verb: String = "Pick up" if HandGrab.kind_of(hit) == HandGrab.KIND_TOOL else "Grab"
		if _interaction.click_grabs(hit):
			interact_key = "Click"
		var prompt: String = "[%s] %s %s" % [interact_key, verb, HandGrab.item_name(hit)]
		var part: Node3D = HandGrab.carriable_of(hit.get("collider") as Node)
		var stray := AcceleratorJam.for_stray(hit.get("collider") as Node)
		if stray != null and stray.stray_refusal(hit.collider).is_empty():
			prompt += "\n" + MechanicUiText.PIN_DRAG_OFFER
		if part is ElevatorRearGuard:
			verb = "Remove" if HandGrab.kind_of(hit) == HandGrab.KIND_WORK else "Pick up"
			prompt = "[%s] %s rear elevator guard" % [interact_key, verb]
		elif part is RearLadder:
			verb = "Remove" if (part as RearLadder).is_home() else "Pick Up"
			prompt = "[%s] %s %s" % [interact_key, verb, (part as RearLadder).carry_name()]
		elif hit.get("collider") is Pin and HandGrab.kind_of(hit) == HandGrab.KIND_STUCK:
			var deck := (hit.collider as Pin).get_parent() as PinDeck
			if deck != null:
				prompt += "   ·   Two pins jammed" if deck.shark_pins().size() > 1 else "   ·   Last pin"
		elif HandGrab.kind_of(hit) == HandGrab.KIND_BALL:
			prompt = "[%s] Pick Up Ball" % interact_key
		var refusal: String = hand.refusal(hit)
		if not refusal.is_empty():
			if hit.get("collider") is BowlingBall:
				return {"state": CrosshairDot.STATE_INTERACT, "prompt": refusal}
			prompt += "  (%s)" % refusal
		return {"state": CrosshairDot.STATE_GRAB, "prompt": prompt, "installed_ladder": part is RearLadder and (part as RearLadder).is_home()}
	if component != &"" and not OperatorControls.is_operable(component) and ComponentRegistry.entry(component).get("kind") == "control":
		var selected: bool = component == _interaction.selected_id
		return {"state": CrosshairDot.STATE_INTERACT, "title": ComponentRegistry.display_name(component),
			"effect": "Inspection only. This control has no simulated action.",
			"prompt": "[%s] Actions" % MechanicUiText.key_name(&"action_menu") if selected else "[%s] Select" % interact_key}
	if component == _interaction.selected_id:
		var prompt_selected: String = "[%s] Actions on %s" % [MechanicUiText.key_name(&"action_menu"), ComponentRegistry.display_name(component)]
		var parent: StringName = _interaction.selectable_parent(component)
		if not parent.is_empty():
			prompt_selected += "   [%s] Select %s" % [interact_key, ComponentRegistry.display_name(parent)]
		return {"state": CrosshairDot.STATE_INTERACT, "prompt": prompt_selected}
	return {"state": CrosshairDot.STATE_INTERACT, "prompt": "[%s] Select %s" % [interact_key, ComponentRegistry.display_name(component)]}


## "Too far": low and close below a standing mechanic, the hint is to crouch; below a crouched one,
## to crawl.
func _too_far_prompt(hit: Dictionary, reach: float) -> String:
	var player: PlayerController = PlayerController.find(get_tree())
	var ladder: RearLadder = HandGrab.carriable_of(hit.get("collider") as Node) as RearLadder
	if player != null and ladder != null and ladder.state == RearLadder.State.DETACHED:
		if player.is_prone():
			return "[%s] Stand to Pick Up Ladder" % MechanicUiText.key_name(&"crouch")
		if not player.is_crouched():
			return "[%s] Crouch to Pick Up Ladder" % MechanicUiText.key_name(&"crouch")
		return "Step closer to Pick Up Ladder"
	if player != null and player.eye != null and hit.has("position") and not player.is_crouched():
		var to: Vector3 = (hit["position"] as Vector3) - player.eye.global_position
		var low_and_close: bool = Vector2(to.x, to.z).length() < reach * 0.8 and -to.y > reach * 0.6
		if low_and_close:
			return "Too low - crouch [%s]" % MechanicUiText.key_name(&"crouch")
	elif player != null and player.eye != null and hit.has("position") and not player.is_prone():
		# Crouched and still too high above it: lying down (crawl) brings the eye lower.
		var below: Vector3 = (hit["position"] as Vector3) - player.eye.global_position
		if Vector2(below.x, below.z).length() < reach * 0.8 and -below.y > reach * 0.6:
			var taps: String = "again" if player.crawl_on_next_tap() else "twice"
			return "Too low - tap [%s] %s to crawl" % [MechanicUiText.key_name(&"crouch"), taps]
	return "Too far - step closer"


## True while the stop-first warning is due: the mechanic's body is in the pinsetter's envelope and
## the core says the machine is not isolated.
func safety_warning_shown() -> bool:
	var player: PlayerController = PlayerController.find(get_tree())
	var lane: LaneController = LaneController.find(get_tree())
	return player != null and lane != null and lane.enforces_safety() \
		and player.in_pinsetter_envelope() and not lane.is_isolated(player.nearest_machine_number())


## Follow a selection while the hands are working, even if the player
## looks away. With no selection the dot or nearest lane sets the readout.
func _focus_number() -> int:
	var player := PlayerController.find(get_tree())
	if player != null and player.inspection != null:
		return player.inspection.lane_number
	var id: StringName = &""
	if _interaction != null:
		id = _interaction.hovered_id if _interaction.selected_id.is_empty() else _interaction.selected_id
	if id.is_empty():
		return player.nearest_machine_number() if player != null else 1
	var number := maxi(1, ComponentRegistry.instance_lane(id))
	var base := String(ComponentRegistry.base_id(id))
	if base.begins_with("ball_accelerator.") or (base.begins_with("nexgen.") and not OperatorControls.is_operable(id)):
		var lane := LaneController.find(get_tree())
		if lane != null:
			return (3 if number > 2 else 1) + int(lane.route(id).lane)
	return number


## Re-reads everything shown from the public accessors and the AssistanceFilter snapshot.
func refresh() -> void:
	_dirty = false
	_refresh_interaction()
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	machine_number = _focus_number()
	_jam_number = JamGuidance.case_lane(lane, machine_number)
	_ba_status = MechanicUiText.ba_pair_status(lane, machine_number)
	_brief_lane.text = "MECHANIC    /    LANE %02d" % machine_number
	var first := 3 if machine_number > 2 else 1
	var flags: Dictionary = lane.safety_flags(machine_number)
	var isolated: bool = lane.is_isolated(machine_number)
	var powered := not lane.machine(machine_number).safety.nexgen_power_off
	var code: String = lane.displayed_code(machine_number) if powered else ""
	var status_text := MechanicUiText.machine_status(lane, machine_number)
	_brief_state.text = "%02d · " % machine_number + status_text
	if not code.is_empty() and not status_text.begins_with(code + " "):
		_brief_state.text += "   ·   " + code
	_brief_state.add_theme_color_override(&"font_color", UiTheme.TEXT_COLOR if code.is_empty() else UiTheme.FAULT_COLOR)
	_refresh_safety(lane, isolated, flags.main_power_locked_out)
	var hand := HandGrab.find(get_tree())
	if hand != null and hand.is_holding() and hand.held_kind != HandGrab.KIND_TOOL:
		var name_in_hand := MechanicUiText.held_name(hand)
		_brief_tool.text = "Holding   ·   " + (name_in_hand if hand.held_kind == HandGrab.KIND_SPARE else name_in_hand.capitalize())
	elif _interaction != null:
		var tool := "Tool   ·   None" if _interaction.current_tool.is_empty() else String(_interaction.current_tool).capitalize()
		_brief_tool.text = tool + "    [T / G]"
	switches_label.text = "%s: %s\n%s: %s" % [
		ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP), "OFF (STOP)" if bool(flags.get("mechanic_stop_switch_off", false)) else "ON (RUN)",
		ComponentRegistry.display_name(OperatorControls.STOP_RUN), "STOP" if bool(flags.get("stop_run_at_stop", false)) else "RUN",
	]
	state_label.text = "Machine %02d · %s" % [machine_number, status_text]
	code_label.text = "Display: %s" % MechanicUiText.display_line(code, powered, lane.machine(machine_number).monitors.load_ms)
	partner_label.text = partner_text(lane, machine_number)
	controller_label.text = MechanicUiText.safety_controller_line(lane.safety_controller_state(first))
	var snapshot: Dictionary = lane.context_snapshot({}, machine_number)
	_refresh_progress(lane, snapshot)
	var status: StringName = lane.verification_status(machine_number)
	verification_label.text = "Verification: %s" % String(status)
	verification_label.add_theme_color_override(&"font_color", VERIFICATION_COLORS.get(status, UiTheme.DIM_TEXT_COLOR) as Color)
	if status == DiagnosticEngine.STATUS_FAILED and MechanicUiText.ba_return_clear(lane, machine_number):
		verification_label.text = "Last verification failed · Awaiting restart"
		verification_label.add_theme_color_override(&"font_color", UiTheme.DIM_TEXT_COLOR)
	_refresh_assistance(lane, snapshot)
	_fit_panels.call_deferred()


## STOP allows simulated work while the circuits can still have voltage.
## Report an optional lockout only when the player actually applied it.
func _refresh_safety(lane: LaneController, isolated: bool, locked: bool) -> void:
	var strict := lane.enforces_safety()
	var audit := lane.audits_safety()
	var color := UiTheme.DIM_TEXT_COLOR
	safety_label.text = "Service stop: %s" % ("yes" if isolated else ("NO" if strict else "no"))
	_brief_safety.text = ""
	if not audit:
		audit_reminder.hide()
	if strict:
		_brief_safety.text = "STOPPED" if isolated else "STOP REQUIRED"
		color = AQUA if isolated else UiTheme.WARN_COLOR
	if locked:
		_brief_safety.text = "LOCKED OUT"
		safety_label.text += "    ·    LOCKED OUT"
		color = AQUA
	if audit:
		_brief_safety.text = "Safety audit · %d skipped" % lane.safety_skips()
		safety_label.text += "\n" + _brief_safety.text
	_brief_safety.add_theme_color_override(&"font_color", color)
	safety_label.add_theme_color_override(&"font_color", color)


## The partner lane's line: its machine state, display, trouble light and STOP/RUN switch.
static func partner_text(lane: LaneController, number: int = 1) -> String:
	var first := 3 if number > 2 else 1
	var view: Dictionary = lane.lane_view(1 if number == first else 0, first)
	return "Lane %d (pair): %s, display %s, trouble light %s, %s %s" % [
		int(view["lane_number"]), MechanicUiText.machine_status(lane, int(view["lane_number"])),
		MechanicUiText.display_line(str(view["displayed_code"]), bool(view["nexgen_powered"]), lane.machine(int(view["lane_number"])).monitors.load_ms),
		"ON" if bool(view["trouble_light"]) else "off",
		ComponentRegistry.display_name(OperatorControls.STOP_RUN), "STOP" if bool(view["stop_run_at_stop"]) else "RUN",
	]


## True while the HUD shows the step guidance (the snapshot permits it and a case has steps).
func shows_step_guidance() -> bool:
	return guidance_box.visible and guidance_box.get_child_count() > 0


func shows_suspects() -> bool:
	return suspects_box.visible and suspects_box.get_child_count() > 0


func _refresh_interaction() -> void:
	var interaction: InteractionSystem = _interaction
	if interaction == null:
		return
	hovered_label.text = "Looking at: %s" % _hover_text(interaction.hovered_id, interaction.hovered_prop)
	selected_label.text = "Selected: %s" % (ComponentRegistry.display_name(interaction.selected_id) if not interaction.selected_id.is_empty() else "nothing")
	tool_label.text = "Tool: %s   (T / G: change tool, %d available)" % [_tool_text(interaction.current_tool), interaction.tools().size()]
	var result: InteractionResult = interaction.last_result
	if result == null:
		result_label.text = "Last action: none"
		result_label.add_theme_color_override(&"font_color", UiTheme.DIM_TEXT_COLOR)
	else:
		var verdict: String = "allowed"
		if not result.allowed:
			verdict = "BLOCKED"
		elif result.validated:
			verdict = "allowed, step validated"
		result_label.text = "Last action: %s on %s: %s" % [String(result.interaction), ComponentRegistry.display_name(result.component_id), verdict]
		result_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if result.allowed else UiTheme.FAULT_COLOR)
	blocked_label.text = interaction.last_blocked_reason
	blocked_label.visible = not interaction.last_blocked_reason.is_empty()
	if _observation.is_empty():
		observation_label.text = ""
		observation_label.visible = false
	else:
		var lines: PackedStringArray = PackedStringArray()
		lines.append("Observed (%s, %s):" % [ComponentRegistry.display_name(StringName(str(_observation["component_id"]))), str(_observation["interaction"])])
		var observed: Dictionary = _observation["observed"]
		var fields: Array = observed.keys()
		fields.sort()
		for field: Variant in fields:
			lines.append("  %s: %s" % [str(field), MechanicUiText.value_text(observed[field])])
		observation_label.text = "\n".join(lines)
		observation_label.visible = true


func _refresh_progress(lane: LaneController, snapshot: Dictionary) -> void:
	_clear(progress_box)
	var case_code: String = lane.case_code(machine_number)
	if case_code.is_empty():
		progress_box.add_child(_small("Repair progress: no case", UiTheme.DIM_TEXT_COLOR))
		return
	if MechanicUiText.ba_return_clear(lane, machine_number):
		var wait := MechanicUiText.ba_reset_wait(lane, machine_number)
		progress_box.add_child(_small("BA · Return clear · " + ("Awaiting restart" if wait.is_empty() else wait), UiTheme.OK_COLOR))
		return
	var permissions: Dictionary = snapshot.get("permissions", {}) as Dictionary
	if not bool(permissions.get("step_guidance", false)):
		var count: int = (snapshot.get("completed_steps", []) as Array).size()
		var total_line: Label = _small("Repair progress (%s): %d documented step(s) validated" % [case_code, count], UiTheme.OK_COLOR if count > 0 else UiTheme.DIM_TEXT_COLOR)
		total_line.name = "ProgressTotal"
		progress_box.add_child(total_line)
		return
	progress_box.add_child(_small("Repair progress (%s):" % case_code, UiTheme.TEXT_COLOR))
	for value: Variant in snapshot.get("repair_progress", []) as Array:
		var entry: Dictionary = value
		var completed: int = int(entry.get("completed", 0))
		var total: int = int(entry.get("total", 0))
		var line: Label = _small("  %s: %d/%d" % [str(entry.get("procedure_id", "")), completed, total], UiTheme.OK_COLOR if total > 0 and completed >= total else UiTheme.DIM_TEXT_COLOR)
		line.name = "Progress_%s" % str(entry.get("procedure_id", ""))
		progress_box.add_child(line)


func _refresh_assistance(lane: LaneController, snapshot: Dictionary) -> void:
	var permissions: Dictionary = snapshot.get("permissions", {}) as Dictionary
	var case_code: String = lane.case_code(machine_number)
	var return_clear := case_code == "BA" and (not lane.is_case_open(machine_number) or MechanicUiText.ba_return_clear(lane, machine_number))
	# The shared controls belong to the odd lane even when working on its partner.
	var access := permissions
	if _jam_number != 0 and _jam_number != machine_number:
		access = lane.context_snapshot({}, _jam_number)["permissions"]
	if not access.get("step_guidance", false):
		_jam_number = 0
	if _jam_number == 0:
		_update_jam_hint(lane)
	# The confirmed cause: only the diagnostic engine's (snapshot confirmed_root_cause).
	var confirmed: Variant = snapshot.get("confirmed_root_cause")
	if confirmed is Dictionary:
		var cause: Dictionary = confirmed
		var code: String = str(cause.get("code", ""))
		var cause_id: String = str(cause.get("cause_id", ""))
		var description: String = MechanicUiText.cause_description(code, cause_id)
		# After the verified restart the case is closed: the same cause is shown as repaired (green,
		# as HighlightService turns its outline green), never still as a red fault.
		var repaired: bool = not lane.is_case_open(machine_number) and lane.verification_status(machine_number) == &"passed"
		var heading := "Repaired and verified" if repaired else "Confirmed cause"
		var color := UiTheme.OK_COLOR if repaired else UiTheme.FAULT_COLOR
		if return_clear and not repaired:
			heading = "Cause at stop"
			color = UiTheme.DIM_TEXT_COLOR
		confirmed_label.text = "%s (%s): %s\nParts: %s" % [heading, code, description if not description.is_empty() else cause_id, MechanicUiText.component_names(lane.cause_component_ids(code, cause_id))]
		confirmed_label.add_theme_color_override(&"font_color", color)
		confirmed_label.visible = true
	else:
		confirmed_label.text = ""
		confirmed_label.visible = false
	# Suspects: only while the level highlights them.
	_clear(suspects_box)
	var suspects: Array = snapshot.get("suspected_causes", []) as Array
	suspects_box.visible = not return_clear and bool(permissions.get("highlight_suspects", false)) and not suspects.is_empty() and lane.is_case_open(machine_number)
	if suspects_box.visible:
		suspects_box.add_child(_small("Suspected causes:", UiTheme.WARN_COLOR))
		for value: Variant in suspects:
			var suspect: Dictionary = value
			var code: String = str(suspect.get("code", ""))
			var cause_id: String = str(suspect.get("cause_id", ""))
			var description: String = MechanicUiText.cause_description(code, cause_id)
			var line: Label = _small("  %s: %s (%s)" % [code, description if not description.is_empty() else cause_id, MechanicUiText.component_names(suspect.get("component_ids", []))], UiTheme.WARN_COLOR)
			line.name = "Suspect_%s" % cause_id
			suspects_box.add_child(line)
	# Step guidance: only while the level permits it.
	_clear(guidance_box)
	var procedures: Array = lane.procedures(case_code) if not case_code.is_empty() else []
	guidance_box.visible = not return_clear and bool(permissions.get("step_guidance", false)) and not procedures.is_empty()
	if guidance_box.visible:
		_build_guidance(case_code, procedures, lane.completed_steps(machine_number))


func _build_guidance(case_code: String, procedures: Array, completed: Array) -> void:
	var done: Dictionary = {}
	for value: Variant in completed:
		var step: Dictionary = value
		done["%s/%s" % [str(step.get("procedure_id", "")), str(step.get("step_id", ""))]] = true
	guidance_box.add_child(_small("Service reference · %s" % case_code, UiTheme.TEXT_COLOR))
	if case_code == "EJ":
		guidance_box.add_child(_small(MechanicUiText.GAME_STOP_NOTE, UiTheme.DIM_TEXT_COLOR))
	for value: Variant in procedures:
		var procedure: Dictionary = value
		var procedure_id: String = str(procedure.get("procedure_id", ""))
		guidance_box.add_child(_small("%s" % str(procedure.get("title", procedure_id)), UiTheme.TEXT_COLOR))
		for step_value: Variant in procedure.get("steps", []):
			var step: Dictionary = step_value
			var step_id: String = str(step.get("step_id", ""))
			var is_done: bool = done.has("%s/%s" % [procedure_id, step_id])
			var line: Label = _small("  [%s] %d. %s" % ["x" if is_done else " ", int(step.get("order", 0)), str(step.get("description", ""))], UiTheme.OK_COLOR if is_done else UiTheme.INFO_COLOR)
			line.name = "Step_%s_%s" % [procedure_id, step_id]
			guidance_box.add_child(line)
			var tool: Variant = step.get("tool")
			guidance_box.add_child(_small("      %s, %s, tool: %s" % [ComponentRegistry.display_name(StringName(str(step.get("target_component_id", "")))), str(step.get("interaction_type", "")), str(tool) if tool != null else "none"], UiTheme.DIM_TEXT_COLOR))
			guidance_box.add_child(_small("      Source: %s" % MechanicUiText.citation(step.get("source")), UiTheme.DIM_TEXT_COLOR))


func _hover_text(component: StringName, prop: StringName) -> String:
	if not component.is_empty():
		return ComponentRegistry.display_name(component)
	if not prop.is_empty():
		var tool: StringName = InteractionSystem.tool_of_prop(prop)
		if not tool.is_empty():
			return "%s (%s: pick up)" % [_tool_text(tool), MechanicUiText.key_name(&"interact")]
		return String(prop).replace("_", " ")
	return "nothing"


func _tool_text(tool: StringName) -> String:
	return "bare hands" if tool.is_empty() else String(tool)


func _connect_interaction() -> void:
	_interaction = get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem
	if _interaction == null:
		return
	_interaction.hovered_changed.connect(_on_hovered)
	_interaction.interaction_performed.connect(_on_performed)
	_interaction.interaction_blocked.connect(_on_blocked)
	_dirty = true


func _on_hovered(_component: StringName, _prop: StringName) -> void:
	if _interaction != null and visible:
		hovered_label.text = "Looking at: %s" % _hover_text(_interaction.hovered_id, _interaction.hovered_prop)


func _on_performed(result: InteractionResult) -> void:
	_kick_until_ms = Time.get_ticks_msec() + 1200 if result.interaction == InteractionSystem.KICK and result.allowed else 0
	if result.reason_id == &"kick_cooldown":
		_reason_until_ms = Time.get_ticks_msec() + int(PinDeck.KICK_RECOVERY_S * 1000)
	note_label.text = ""
	_dirty = true


func _on_blocked(_component: StringName, _interaction_kind: StringName, _reason: String) -> void:
	_reason_until_ms = Time.get_ticks_msec() + int(REASON_SHOW_S * 1000.0)
	_dirty = true


func _on_selection_changed(component_id: StringName) -> void:
	if component_id.is_empty() and action_menu.visible:
		action_menu.close()
	_dirty = true


func _on_observation(component_id: StringName, interaction: StringName, observed: Dictionary) -> void:
	_observation = {"component_id": String(component_id), "interaction": String(interaction), "observed": observed.duplicate(true)}
	_dirty = true


func _on_safety_skipped(number: int, reason: String) -> void:
	audit_reminder.text = "Safety audit · Lane %02d\n%s" % [number, reason]
	_audit_left = AUDIT_SHOW_S
	audit_reminder.show()
	_dirty = true


func _on_role_changed(_role: StringName) -> void:
	_update_visibility()


func _on_lane_reset() -> void:
	action_menu.close()
	audit_reminder.hide()
	_observation = {}
	note_label.text = ""
	_dirty = true


func _on_menu_chosen(_kind: StringName, message: String) -> void:
	note_label.text = message
	_dirty = true


func _update_visibility() -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	var mechanic: bool = player == null or player.role == PlayerController.ROLE_MECHANIC
	if not mechanic and action_menu.visible:
		action_menu.close()
	visible = mechanic
	_dirty = true


func _unhandled_input(event: InputEvent) -> void:
	if not visible or event.is_echo():
		return
	if event.is_action_pressed(&"mechanic_details"):
		var root_ui: UiRoot = UiRoot.find(get_tree())
		if root_ui == null or not root_ui.has_modal():
			_show_details(_compact.visible)
			get_viewport().set_input_as_handled()
		return
	if not event.is_action_pressed(&"action_menu"):
		return
	if action_menu.visible:
		action_menu.close()
		get_viewport().set_input_as_handled()
		return
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null and ui.has_modal():
		return
	note_label.text = action_menu.open()
	get_viewport().set_input_as_handled()


# --- Layout -------------------------------------------------------------------------------------

func details_open() -> bool:
	return is_visible_in_tree() and not _compact.visible


func _show_details(show_details: bool) -> void:
	_compact.visible = not show_details
	for scroll: ScrollContainer in _scrolls:
		(scroll.get_parent() as Control).visible = show_details
	if show_details:
		_fit_panels.call_deferred()


func _build_compact() -> void:
	_compact = PanelContainer.new()
	_compact.name = "MachineStatus"
	_compact.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_compact)
	_compact.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, UiTheme.MARGIN)
	var stack: VBoxContainer = VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override(&"separation", 3)
	_compact.add_child(stack)
	var head: HBoxContainer = HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override(&"separation", 24)
	stack.add_child(head)
	_brief_lane = UiTheme.label("", AQUA, UiTheme.SMALL_FONT_SIZE)
	head.add_child(_brief_lane)
	_brief_safety = UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	_brief_safety.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_brief_safety.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(_brief_safety)
	_brief_state = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	stack.add_child(_brief_state)
	_finding = _add(stack, "RepairFinding", UiTheme.TEXT_COLOR)
	_finding.custom_minimum_size.x = 320
	_finding.hide()
	_compact_jam = _add_jam_label(stack)
	_coach_label = _add(stack, "RepairNextAction", AQUA)
	_coach_label.custom_minimum_size.x = 320
	_coach_label.hide()
	_brief_tool = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	stack.add_child(_brief_tool)
	var hints: Label = UiTheme.label("[%s] Guide   [%s] Operate   [%s] Details   [%s] Light   [%s] Unstuck" % [
		MechanicUiText.key_name(&"repair_guide"), MechanicUiText.key_name(&"operate_machine"), MechanicUiText.key_name(&"mechanic_details"),
		MechanicUiText.key_name(&"flashlight"), MechanicUiText.key_name(&"unstuck")
	], UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	stack.add_child(hints)


func _update_inspection(player: PlayerController, can_act: bool) -> void:
	var active := player != null and player.inspection != null
	var action := ""
	if can_act and _interaction != null:
		if active:
			action = "Exit view"
		elif _interaction.inspection_offer(_interaction.hovered_hit) != null:
			action = "Inspect deeper"
		elif _interaction.pit_inspection_offer(_interaction.hovered_hit) != 0:
			action = "Look over cushion"
	_inspection_row.visible = not action.is_empty()
	if not _inspection_row.visible:
		return
	_lean_controls.visible = active
	if active:
		_lean_depth.value = player.inspection.depth
	inspection_button.text = "[%s]  %s" % [MechanicUiText.key_name(&"close_up"), action]
	inspection_button.mouse_filter = Control.MOUSE_FILTER_IGNORE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Control.MOUSE_FILTER_STOP


func _press_inspection() -> void:
	if _interaction != null and _interaction.input_enabled and _interaction.toggle_close_up():
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _build_inspection(below: VBoxContainer, backdrop: InkBox) -> void:
	_inspection_row = HBoxContainer.new()
	_inspection_row.name = "AcceleratorInspection"
	_inspection_row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_inspection_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspection_row.visible = false
	below.add_child(_inspection_row)
	_lean_controls = PanelContainer.new()
	_lean_controls.add_theme_stylebox_override(&"panel", backdrop)
	_lean_controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspection_row.add_child(_lean_controls)
	var motion := HBoxContainer.new()
	motion.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lean_controls.add_child(motion)
	motion.add_child(UiTheme.label("[%s] Back out" % MechanicUiText.key_name(&"move_back"), AQUA, 14))
	_lean_depth = ProgressBar.new()
	_lean_depth.custom_minimum_size = Vector2(80.0, 6.0)
	_lean_depth.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_lean_depth.max_value = 1.0
	_lean_depth.step = 0.001
	_lean_depth.show_percentage = false
	for style: StringName in [&"background", &"fill"]:
		var box := InkBox.new()
		box.bg_color = AQUA if style == &"fill" else UiTheme.PANEL_BORDER
		_lean_depth.add_theme_stylebox_override(style, box)
	motion.add_child(_lean_depth)
	motion.add_child(UiTheme.label("[%s] Lean in" % MechanicUiText.key_name(&"move_forward"), AQUA, 14))
	inspection_button = Button.new()
	inspection_button.name = "InspectDeeper"
	inspection_button.theme = UiTheme.recommended_action()
	inspection_button.focus_mode = Control.FOCUS_NONE
	inspection_button.pressed.connect(_press_inspection)
	_inspection_row.add_child(inspection_button)


func _build_crosshair() -> void:
	var center: CenterContainer = CenterContainer.new()
	center.name = "Crosshair"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	crosshair = CrosshairDot.new()
	crosshair.name = "Dot"
	center.add_child(crosshair)
	# Dock the readout below the machine so the next control remains visible under the dot.
	var below: VBoxContainer = VBoxContainer.new()
	below.name = "Prompt"
	below.mouse_filter = Control.MOUSE_FILTER_IGNORE
	below.alignment = BoxContainer.ALIGNMENT_END
	add_child(below)
	below.anchor_left = 0.0
	below.anchor_right = 1.0
	below.anchor_top = 0.5
	below.anchor_bottom = 1.0
	below.offset_left = 0.0
	below.offset_right = 0.0
	below.offset_bottom = -24.0
	below.offset_top = CrosshairDot.SIZE_PX * 0.5 + 6.0
	# Keep route status separate from the current switch, part or ladder.
	sideways_label = UiTheme.label("", AQUA, UiTheme.SMALL_FONT_SIZE + 1)
	sideways_label.name = "SidewaysMovement"
	sideways_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	sideways_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var backdrop: InkBox = InkBox.new()
	backdrop.bg_color = UiTheme.PANEL_COLOR
	backdrop.set_content_margin_all(5.0)
	backdrop.content_margin_left = 12.0
	backdrop.content_margin_right = 12.0
	sideways_label.add_theme_stylebox_override(&"normal", backdrop)
	sideways_label.visible = false
	below.add_child(sideways_label)
	sweep_label = sideways_label.duplicate() as Label
	sweep_label.name = "SweepCrossing"
	below.add_child(sweep_label)
	_build_inspection(below, backdrop)
	_prompt_panel = PanelContainer.new()
	_prompt_panel.name = "ActionHint"
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.custom_minimum_size.x = 432.0
	_prompt_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_prompt_panel.visible = false
	below.add_child(_prompt_panel)
	var info: VBoxContainer = VBoxContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_theme_constant_override(&"separation", 3)
	_prompt_panel.add_child(info)
	control_title = UiTheme.label("", AQUA)
	control_effect = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE + 1)
	prompt_label = UiTheme.label("", UiTheme.TEXT_COLOR)
	prompt_label.name = "PromptText"
	reason_label = UiTheme.label("", UiTheme.FAULT_COLOR, UiTheme.FONT_SIZE - 1)
	reason_label.name = "ReasonText"
	for label: Label in [control_title, control_effect, prompt_label, reason_label]:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		info.add_child(label)
	# Between the side panels (they leave about 480 px free at 1280 wide).
	# A compact banner at the top centre (between the side panels), never over the view's middle:
	# one line, the citation under it; the full step is its tooltip.
	safety_warning = _centered_label("SafetyWarning", UiTheme.FAULT_COLOR, UiTheme.SMALL_FONT_SIZE)
	safety_warning.autowrap_mode = TextServer.AUTOWRAP_OFF
	safety_warning.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	safety_warning.clip_text = true
	safety_warning.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	safety_warning.grow_horizontal = Control.GROW_DIRECTION_BOTH
	safety_warning.offset_left = -BANNER_WIDTH * 0.5
	safety_warning.offset_right = BANNER_WIDTH * 0.5
	safety_warning.offset_top = 6.0
	var banner_style: InkBox = InkBox.new()
	banner_style.bg_color = UiTheme.PANEL_COLOR
	banner_style.border_color = UiTheme.FAULT_COLOR
	banner_style.border = [4, 0, 0, 0]
	banner_style.set_content_margin_all(4.0)
	safety_warning.add_theme_stylebox_override(&"normal", banner_style)
	safety_warning.add_theme_color_override(&"font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	safety_warning.add_theme_constant_override(&"outline_size", 4)
	safety_warning.visible = false
	# Hoverable with a free mouse, for its tooltip (the documented step).
	safety_warning.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(safety_warning)
	audit_reminder = _centered_label("SafetyAudit", UiTheme.AMBER, UiTheme.SMALL_FONT_SIZE)
	audit_reminder.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	audit_reminder.grow_horizontal = Control.GROW_DIRECTION_BOTH
	audit_reminder.offset_left = -BANNER_WIDTH * 0.5
	audit_reminder.offset_right = BANNER_WIDTH * 0.5
	audit_reminder.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(audit_reminder)
	pins_hint_label = _centered_label("PinsShort", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	pins_hint_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	pins_hint_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	pins_hint_label.offset_left = -BANNER_WIDTH * 0.5
	pins_hint_label.offset_right = BANNER_WIDTH * 0.5
	pins_hint_label.offset_top = 52.0
	add_child(pins_hint_label)


func _centered_label(label_name: String, color: Color, font_size: int) -> Label:
	var label: Label = UiTheme.label("", color, font_size)
	label.name = label_name
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override(&"font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	label.add_theme_constant_override(&"outline_size", 4)
	label.visible = false
	return label


func _build_left() -> void:
	var box: VBoxContainer = _panel("Status", Control.PRESET_TOP_LEFT)
	box.add_child(UiTheme.label("Mechanic    [%s] Hide details" % MechanicUiText.key_name(&"mechanic_details"), AQUA, UiTheme.FONT_SIZE))
	hovered_label = _add(box, "Hovered", UiTheme.TEXT_COLOR)
	selected_label = _add(box, "Selected", UiTheme.TEXT_COLOR)
	tool_label = _add(box, "Tool", UiTheme.DIM_TEXT_COLOR)
	controls_label = _small(MechanicUiText.controls_help(), UiTheme.DIM_TEXT_COLOR)
	controls_label.name = "Controls"
	box.add_child(controls_label)
	box.add_child(HSeparator.new())
	result_label = _add(box, "Result", UiTheme.DIM_TEXT_COLOR)
	blocked_label = _add(box, "Blocked", UiTheme.FAULT_COLOR)
	blocked_label.add_theme_font_size_override(&"font_size", UiTheme.TITLE_FONT_SIZE)
	blocked_label.visible = false
	note_label = _add(box, "Note", UiTheme.WARN_COLOR)
	box.add_child(HSeparator.new())
	# Safety, machine and verification before the observations: the panel is height-capped, and
	# these must stay in view without scrolling.
	safety_label = _add(box, "Safety", UiTheme.WARN_COLOR)
	state_label = _add(box, "MachineState", UiTheme.TEXT_COLOR)
	code_label = _add(box, "DisplayedCode", UiTheme.TEXT_COLOR)
	verification_label = _add(box, "Verification", UiTheme.DIM_TEXT_COLOR)
	progress_box = VBoxContainer.new()
	progress_box.name = "Progress"
	progress_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(progress_box)
	switches_label = _add(box, "Switches", UiTheme.DIM_TEXT_COLOR)
	partner_label = _add(box, "PartnerLane", UiTheme.DIM_TEXT_COLOR)
	controller_label = _add(box, "SafetyController", UiTheme.DIM_TEXT_COLOR)
	box.add_child(HSeparator.new())
	observation_label = _add(box, "Observation", UiTheme.TEXT_COLOR)
	observation_label.visible = false


func _build_right() -> void:
	var box: VBoxContainer = _panel("Assistance", Control.PRESET_TOP_RIGHT)
	_detail_step = _add(box, "CurrentRepairStep", AQUA)
	_detail_step.hide()
	_add_jam_label(box)
	confirmed_label = _add(box, "Confirmed", UiTheme.FAULT_COLOR)
	confirmed_label.visible = false
	suspects_box = VBoxContainer.new()
	suspects_box.name = "Suspects"
	suspects_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(suspects_box)
	legend_box = VBoxContainer.new()
	legend_box.name = "Legend"
	legend_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(legend_box)
	legend_box.add_child(_small("Highlight colours:", UiTheme.DIM_TEXT_COLOR))
	var legend_flow: HFlowContainer = HFlowContainer.new()
	legend_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend_box.add_child(legend_flow)
	for item: Array in LEGEND:
		var row: HBoxContainer = HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var swatch: ColorRect = ColorRect.new()
		swatch.custom_minimum_size = Vector2(14.0, 14.0)
		swatch.color = HighlightService.COLORS.get(item[0], UiTheme.TEXT_COLOR) as Color
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(swatch)
		var name_label: Label = _small(str(item[1]), UiTheme.TEXT_COLOR)
		# A wrapping label in an HBox needs the row's width, or it wraps one letter per line.
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.add_child(name_label)
		legend_flow.add_child(row)
	# The steps come last: the longest section, so it cannot push the legend off the screen.
	guidance_box = VBoxContainer.new()
	guidance_box.name = "Guidance"
	guidance_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(guidance_box)


func _add_jam_label(box: VBoxContainer) -> Label:
	var label := _add(box, "JamNextAction", AQUA)
	label.custom_minimum_size.x = 300.0
	label.visible = false
	_jam_labels.append(label)
	return label


## A display-only panel anchored to a corner; returns its content box.
func _panel(panel_name: String, preset: Control.LayoutPreset) -> VBoxContainer:
	var panel: PanelContainer = PanelContainer.new()
	panel.name = panel_name
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	add_child(panel)
	panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, UiTheme.MARGIN)
	if preset == Control.PRESET_TOP_RIGHT:
		panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		panel.offset_right = -RIGHT_EDGE_CLEARANCE
		panel.offset_left = panel.offset_right - PANEL_WIDTH
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(scroll)
	var box: VBoxContainer = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	_scrolls.append(scroll)
	return box


## Sizes each panel's scroll area to its content, up to PANEL_MAX_HEIGHT_SHARE of the screen.
func _fit_panels() -> void:
	var cap: float = get_viewport_rect().size.y * PANEL_MAX_HEIGHT_SHARE
	for scroll: ScrollContainer in _scrolls:
		var content: Control = scroll.get_child(0) as Control
		var wanted: float = content.get_combined_minimum_size().y if content != null else 0.0
		scroll.custom_minimum_size = Vector2(PANEL_WIDTH - 2.0 * UiTheme.MARGIN, minf(wanted, cap))
		var panel: Control = scroll.get_parent() as Control
		panel.reset_size()


func _add(box: VBoxContainer, label_name: String, color: Color) -> Label:
	var label: Label = _small("", color)
	label.name = label_name
	label.add_theme_font_size_override(&"font_size", UiTheme.FONT_SIZE - 1)
	box.add_child(label)
	return label


func _small(text: String, color: Color) -> Label:
	var label: Label = UiTheme.label(text, color, UiTheme.SMALL_FONT_SIZE)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _clear(box: Container) -> void:
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()
