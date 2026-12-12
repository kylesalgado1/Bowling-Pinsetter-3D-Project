class_name MechanicHud
extends Control
## The mechanic's HUD (Track 3 deliverable 7), shown in the mechanic role only. Display only: it
## has no control that repairs, clears a code or verifies anything; the action menu it owns
## (ActionMenu, F) sends interactions to InteractionSystem.perform and the core decides.
##
## Shows:
## - a compact live readout at rest. H expands the full status and assistance panels.
## - a switch's current position, next action and effect when it is under the dot. Direct
##   operations belong to InteractionSystem and do not replace the repair selection.
## - an aiming dot at the centre (CrosshairDot): idle, a part or control to select (ring), something
##   to grab (grab colour), out of arm's reach (dimmed) or holding; under it a context prompt
##   ("[E] Grab pin", "[E] Select Swing shaft", "[E] Put down pin", "Too far - step closer") and,
##   for a few seconds, the reason of the last refusal (reach, a grab rule, the core's);
## - a safety banner at the top of the screen while the mechanic's body is inside the pinsetter's
##   working envelope and the machine is not isolated: "STOP THE PINSETTER FIRST" and its citation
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
## Width of the top banners (fits between the side panels at 1280 px).
const BANNER_WIDTH: float = 440.0
const AQUA: Color = Color("71e7d6")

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
var _interaction: InteractionSystem = null
var _observation: Dictionary = {}
var _scrolls: Array[ScrollContainer] = []
var _reason_until_ms: int = 0
var _compact: PanelContainer
var _brief_state: Label
var _brief_safety: Label
var _brief_tool: Label
var _prompt_panel: PanelContainer
var sideways_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	EventBus.selection_changed.connect(_on_selection_changed)
	EventBus.observation_made.connect(_on_observation)
	EventBus.player_role_changed.connect(_on_role_changed)
	EventBus.lane_reset.connect(_on_lane_reset)
	Config.settings_changed.connect(_mark_dirty)
	_update_visibility()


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


func _process(_delta: float) -> void:
	if _interaction == null:
		_connect_interaction()
	if _dirty and visible:
		refresh()
	if visible:
		refresh_crosshair()


## The dot, the prompt, the refusal line and the safety warning (every frame: they follow the view).
func refresh_crosshair() -> void:
	var view: Dictionary = crosshair_view()
	var player: PlayerController = PlayerController.find(get_tree())
	sideways_label.text = player.sideways_hint() if player != null else ""
	sideways_label.visible = not sideways_label.text.is_empty() and (_interaction == null or _interaction.input_enabled)
	if player != null and not view.has("title") and not view.has("mantle"):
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
	reason_label.visible = not reason.is_empty() and Time.get_ticks_msec() < until_ms
	_prompt_panel.visible = (prompt_label.visible or reason_label.visible) and (_interaction == null or _interaction.input_enabled)
	var warn: bool = safety_warning_shown()
	if warn and safety_warning.text.is_empty():
		safety_warning.text = MechanicUiText.stop_first_banner()
		safety_warning.tooltip_text = MechanicUiText.stop_first_warning()
	safety_warning.visible = warn
	var short: int = pins_short()
	pins_hint_label.text = "Machine short of pins (%d missing): put back the pins taken out" % short if short > 0 else ""
	pins_hint_label.visible = short > 0
	if warn or short > 0:
		_place_banners()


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
	pins_hint_label.position.y = top + (safety_warning.size.y + 4.0 if safety_warning.visible else 0.0)


## Pins the waiting cycle cannot get (0 unless it waits for pins that are out of the machine).
func pins_short() -> int:
	var controller: LaneController = LaneController.find(get_tree())
	var lane: BowlingLane = controller.get_parent() as BowlingLane if controller != null else null
	if lane == null or lane.cycle == null or lane.deck == null or not lane.cycle.waiting_for_pins():
		return 0
	if lane.deck.pins_out_of_machine() == 0:
		return 0
	return lane.deck.pins_short(lane.cycle.waiting_holders())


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


## What the dot shows now: state, prompt and, for a control, a title and effect.
func crosshair_view() -> Dictionary:
	var hand: HandGrab = HandGrab.find(get_tree())
	var interact_key: String = MechanicUiText.key_name(&"interact")
	var hit: Dictionary = _interaction.hovered_hit if _interaction != null else {}
	if hit.has("collider") and not is_instance_valid(hit["collider"]):
		hit = {}
	var mechanic: PlayerController = PlayerController.find(get_tree())
	if mechanic != null and mechanic.mantle_progress() >= 0.0:
		return {"state": CrosshairDot.STATE_IDLE, "prompt": "Climbing up", "mantle": true}
	var control: StringName = InteractionSystem.aimed_control(hit, hand)
	if not control.is_empty():
		var lane: LaneController = LaneController.find(get_tree())
		if lane != null:
			return _control_view(control, lane, hit, hand != null and hand.is_holding())
	if hand != null and hand.is_holding():
		if hand.held is RearLadder:
			var ladder: RearLadder = hand.held as RearLadder
			var install: bool = ladder.can_install_from(PlayerController.find(get_tree()))
			var action: String = "Install %s" if install else "Lay down %s behind the grating"
			return {"state": CrosshairDot.STATE_HOLDING, "prompt": "[%s] %s" % [interact_key, action % ladder.carry_name()]}
		if hand.held is BowlingBall:
			var controller: LaneController = LaneController.find(get_tree())
			if controller != null and controller.accelerator != null and controller.accelerator.lodged(hand.held as BowlingBall):
				return {"state": CrosshairDot.STATE_HOLDING, "prompt": "[%s] Set ball on clear rear floor" % interact_key}
		var put_down: String = "[%s] Put down %s   [%s] Toss" % [interact_key, MechanicUiText.held_name(hand), MechanicUiText.key_name(&"toss")]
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
	var component: StringName = hit.get("component_id", &"")
	var prop: StringName = hit.get("prop_id", &"")
	var grabbable: bool = hand != null and hand.is_grabbable(hit)
	var tool: StringName = InteractionSystem.tool_of_prop(prop)
	if not grabbable and component.is_empty() and tool == InteractionSystem.NO_TOOL:
		return {"state": CrosshairDot.STATE_IDLE, "prompt": ""}
	var reach: float = InteractionSystem.reach_for(hit)
	if _interaction.hit_distance(hit) > reach:
		return {"state": CrosshairDot.STATE_OUT_OF_REACH, "prompt": _too_far_prompt(hit, reach)}
	if grabbable:
		var verb: String = "Pick up" if HandGrab.kind_of(hit) == HandGrab.KIND_TOOL else "Grab"
		var prompt: String = "[%s] %s %s" % [interact_key, verb, HandGrab.item_name(hit)]
		var part: Node3D = HandGrab.carriable_of(hit.get("collider") as Node)
		if part is RearLadder:
			verb = "Remove" if (part as RearLadder).is_home() else "Pick Up"
			prompt = "[%s] %s %s" % [interact_key, verb, (part as RearLadder).carry_name()]
		elif HandGrab.kind_of(hit) == HandGrab.KIND_BALL:
			prompt = "[%s] Pick Up Ball" % interact_key
		var refusal: String = hand.refusal(hit)
		if not refusal.is_empty():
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
		if not player.is_crouched() or player.is_prone():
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
			return "Too low - crawl [%s]" % MechanicUiText.key_name(&"crawl")
	return "Too far - step closer"


## True while the stop-first warning is due: the mechanic's body is in the pinsetter's envelope and
## the core says the machine is not isolated.
func safety_warning_shown() -> bool:
	var player: PlayerController = PlayerController.find(get_tree())
	var lane: LaneController = LaneController.find(get_tree())
	return player != null and lane != null and player.in_pinsetter_envelope() and not lane.is_isolated()


## Re-reads everything shown from the public accessors and the AssistanceFilter snapshot.
func refresh() -> void:
	_dirty = false
	_refresh_interaction()
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	var flags: Dictionary = lane.safety_flags()
	var isolated: bool = lane.is_isolated()
	var code: String = lane.displayed_code() if lane.nexgen_powered() else ""
	_brief_state.text = MechanicUiText.state_name(lane.machine_state()) + ("   ·   " + code if not code.is_empty() else "")
	_brief_state.add_theme_color_override(&"font_color", UiTheme.TEXT_COLOR if code.is_empty() else UiTheme.WARN_COLOR)
	_brief_safety.text = "ISOLATED" if isolated else "NOT ISOLATED"
	_brief_safety.add_theme_color_override(&"font_color", AQUA if isolated else UiTheme.WARN_COLOR)
	if _interaction != null:
		_brief_tool.text = _tool_text(_interaction.current_tool).replace("_", " ").capitalize() + "    [T / G]"
	safety_label.text = "Isolated: %s" % ("yes" if isolated else "NO")
	safety_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if isolated else UiTheme.WARN_COLOR)
	switches_label.text = "%s: %s\n%s: %s" % [
		ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP), "OFF" if bool(flags.get("mechanic_stop_switch_off", false)) else "ON",
		ComponentRegistry.display_name(OperatorControls.STOP_RUN), "STOP" if bool(flags.get("stop_run_at_stop", false)) else "RUN",
	]
	state_label.text = "Machine: %s" % MechanicUiText.state_name(lane.machine_state())
	code_label.text = "Display: %s" % MechanicUiText.display_line(lane.displayed_code(), lane.nexgen_powered())
	partner_label.text = partner_text(lane)
	controller_label.text = MechanicUiText.safety_controller_line(lane.safety_controller_state())
	var snapshot: Dictionary = lane.context_snapshot()
	_refresh_progress(lane, snapshot)
	var status: StringName = lane.verification_status()
	verification_label.text = "Verification: %s" % String(status)
	verification_label.add_theme_color_override(&"font_color", VERIFICATION_COLORS.get(status, UiTheme.DIM_TEXT_COLOR) as Color)
	_refresh_assistance(lane, snapshot)
	_fit_panels.call_deferred()


## The partner lane's line: its machine state, display, trouble light and STOP/RUN switch.
static func partner_text(lane: LaneController) -> String:
	var view: Dictionary = lane.lane_view(LaneController.PARTNER)
	return "Lane %d (pair): %s, display %s, trouble light %s, %s %s" % [
		int(view["lane_number"]), MechanicUiText.state_name(view["machine_state"] as StringName),
		MechanicUiText.display_line(str(view["displayed_code"]), bool(view["nexgen_powered"])),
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
	var case_code: String = lane.case_code()
	if case_code.is_empty():
		progress_box.add_child(_small("Repair progress: no case", UiTheme.DIM_TEXT_COLOR))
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
	var case_code: String = lane.case_code()
	# The confirmed cause: only the diagnostic engine's (snapshot confirmed_root_cause).
	var confirmed: Variant = snapshot.get("confirmed_root_cause")
	if confirmed is Dictionary:
		var cause: Dictionary = confirmed
		var code: String = str(cause.get("code", ""))
		var cause_id: String = str(cause.get("cause_id", ""))
		var description: String = MechanicUiText.cause_description(code, cause_id)
		# After the verified restart the case is closed: the same cause is shown as repaired (green,
		# as HighlightService turns its outline green), never still as a red fault.
		var repaired: bool = not lane.is_case_open() and lane.verification_status() == &"passed"
		confirmed_label.text = "%s (%s): %s\nParts: %s" % ["Repaired and verified" if repaired else "Confirmed cause", code, description if not description.is_empty() else cause_id, MechanicUiText.component_names(lane.cause_component_ids(code, cause_id))]
		confirmed_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if repaired else UiTheme.FAULT_COLOR)
		confirmed_label.visible = true
	else:
		confirmed_label.text = ""
		confirmed_label.visible = false
	# Suspects: only while the level highlights them.
	_clear(suspects_box)
	var suspects: Array = snapshot.get("suspected_causes", []) as Array
	suspects_box.visible = bool(permissions.get("highlight_suspects", false)) and not suspects.is_empty() and lane.is_case_open()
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
	guidance_box.visible = bool(permissions.get("step_guidance", false)) and not procedures.is_empty()
	if guidance_box.visible:
		_build_guidance(case_code, procedures, lane.completed_steps())


func _build_guidance(case_code: String, procedures: Array, completed: Array) -> void:
	var done: Dictionary = {}
	for value: Variant in completed:
		var step: Dictionary = value
		done["%s/%s" % [str(step.get("procedure_id", "")), str(step.get("step_id", ""))]] = true
	guidance_box.add_child(_small("Documented repair steps for %s:" % case_code, UiTheme.INFO_COLOR))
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


func _on_performed(_result: InteractionResult) -> void:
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


func _on_role_changed(_role: StringName) -> void:
	_update_visibility()


func _on_lane_reset() -> void:
	action_menu.close()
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
	head.add_child(UiTheme.label("MECHANIC    /    LANE 01", AQUA, UiTheme.SMALL_FONT_SIZE))
	_brief_safety = UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	_brief_safety.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_brief_safety.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(_brief_safety)
	_brief_state = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	stack.add_child(_brief_state)
	_brief_tool = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	stack.add_child(_brief_tool)
	var hints: Label = UiTheme.label("[%s] Operate     [%s] Details     [%s] Light" % [
		MechanicUiText.key_name(&"operate_machine"), MechanicUiText.key_name(&"mechanic_details"), MechanicUiText.key_name(&"flashlight")
	], UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	stack.add_child(hints)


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
	var backdrop: StyleBoxFlat = StyleBoxFlat.new()
	backdrop.bg_color = Color(0.025, 0.075, 0.105, 0.88)
	backdrop.set_corner_radius_all(5)
	backdrop.set_content_margin_all(5.0)
	backdrop.content_margin_left = 12.0
	backdrop.content_margin_right = 12.0
	sideways_label.add_theme_stylebox_override(&"normal", backdrop)
	sideways_label.visible = false
	below.add_child(sideways_label)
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
	var banner_style: StyleBoxFlat = StyleBoxFlat.new()
	banner_style.bg_color = Color(0.25, 0.02, 0.02, 0.8)
	banner_style.set_content_margin_all(4.0)
	banner_style.set_corner_radius_all(4)
	safety_warning.add_theme_stylebox_override(&"normal", banner_style)
	safety_warning.add_theme_color_override(&"font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	safety_warning.add_theme_constant_override(&"outline_size", 4)
	safety_warning.visible = false
	# Hoverable with a free mouse, for its tooltip (the documented step).
	safety_warning.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(safety_warning)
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
	observation_label = _add(box, "Observation", UiTheme.INFO_COLOR)
	observation_label.visible = false


func _build_right() -> void:
	var box: VBoxContainer = _panel("Assistance", Control.PRESET_TOP_RIGHT)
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
