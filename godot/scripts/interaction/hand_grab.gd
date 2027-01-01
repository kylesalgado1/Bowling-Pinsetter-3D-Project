class_name HandGrab
extends Node
## The mechanic's hand (Kyle: "grab a pin, grab and clear jams with my hands"). Group "hand_grab".
##
## InteractionSystem routes the interact key here: on a grabbable within its HAND_REACH_M it calls
## grab(); while something is held, interact calls drop() (with a tool in the hand, interact on a
## part or a control selects it instead: InteractionSystem.selects_while_holding). The toss action
## (left mouse button, right trigger) throws the held item gently, the mouse button only while the
## mouse is captured (aiming): a click on a free mouse is the click that captures it
## (PlayerController), never a toss. Mechanic role only.
##
## What can be grabbed, and when (each refusal is shown under the crosshair like the core's):
## - A pin (Pin) can be taken from the elevator, belts, distributor, holders or tongs.
##   An out-of-play pin stays available. Other free pins can be taken between deliveries
##   and when it is not a pin standing on its spot (it counts in
##   PinDeck.standing_mask, so the score would change). A held pin is Pin.State.HELD (not free, not
##   carried), so PinDeck neither counts it nor moves it; put down, it is a free pin with no spot
##   (deadwood): in the pit the machine takes it back as usual (PinDeck._collect_pit_pins), elsewhere
##   it stays where it lies (taking a pin away from the machine is the mechanic's call: the machine
##   then has fewer than 22). gameplay_assumption: these rules.
## - A BowlingBall wedged in the accelerator or stopped on its guide follows the service interlocks in AcceleratorJam.
##   The mouse slides a trapped ball along the rails and through the open door onto the band.
##   Mouse-up, turning away or stepping back frees the hand. Only a cleared ball can be carried or tossed.
## - Otherwise the ball (BowlingBall) only when it is loose: not on the rack (the bowler's), not moved by the
##   ball return, no delivery watched. In the pit (put down or tossed) the machine takes it as
##   usual. Put down anywhere else, it stays where it lies until the player goes back to bowling
##   (BallReturn.put_down_by_hand); tossed, it follows the ball return's out-of-play rule. It is
##   never carried through the machine.
## - A shark jam uses two of the lane's real pins. Each grab must pass the
##   procedure independently. Each toss releases that same pin onto the machine.
## - A fault's stuck object (StuckObject grab handle): the grab IS the removal interaction on its
##   component (J1: clear_obstruction on table.swing_shaft; J2: clear_obstruction on table.assembly
##   for the object wedged between the table and the distributor), sent through
##   InteractionSystem.perform_by_player after selecting the component, so the core decides
##   (SafetyState, RepairValidator). Refused: the object stays wedged and the reason shows. Allowed
##   (the core cleared the obstruction, so PinsetterView removed the object): the same object comes
##   out as a loose body (StuckObject.build_debris, PhysicsLayers.LOOSE) in the hand. It never
##   becomes one of the 22 pins. Choosing clear_obstruction from the action menu is the same act
##   and leaves the same result: the object comes out into the hand (or, when the hand is full,
##   falls from where it was); both are reach-checked against the object itself
##   (InteractionSystem.reach_refusal). Only the player's own interaction makes debris
##   (InteractionSystem.performing); a lane reset or a load clears every loose object
##   (StuckObject.DEBRIS_GROUP).
## - A loose object taken out of the machine earlier (PhysicsLayers.LOOSE body).
## - A tool prop (InteractionSystem.TOOL_PROPS): picking it up is still InteractionSystem.activate
##   (it sets the current tool); the prop then rides in the hand. Changing the tool (T / G, set_tool)
##   puts it back where it was taken from; putting it down sets it on the level surface under the
##   dot within arm's reach (else below the hand) and empties the hand (current tool: bare hands).
##   It is put down only on a floor or a bench (PUT_DOWN_PROPS, PUT_DOWN_COMPONENTS, the service
##   aisle, the rear ladder's platform and the building's own floors), never on the machine, the
##   lane, the deck or the pit (the TABLE layer, any other registered component, the neighbouring
##   lanes' scenery, any other unregistered part): refused with the reason, it stays in the hand. A lane reset or a load puts every tool back on the spot it
##   started the session on (its original bench spot); a role switch or a lane reset leaves the
##   hands bare (current tool: none).
## - A part worked on in place (StuckObject.work_handle, META_WORK; KIND_WORK): the rear elevator
##   guard's handles or the panel during EJ (remove), a flipped elevator shovel (adjust), the AS cable's unplugged connector
##   (connect). The grab selects the part and sends the interaction through
##   InteractionSystem.perform_by_player: the core decides, nothing comes loose. The guard's removal
##   (GS-X OM p.38 step 2) then slides it off its quick-locks and, once free, into both hands
##   (PinsetterView.part_detached -> KIND_CARRY), when the player removed it (its handles or the
##   action menu: InteractionSystem.perform_by_player -> expect_part).
## - A large part carried in both hands (KIND_CARRY): the removed rear elevator guard
##   (ElevatorRearGuard) and the removable ladders (RearLadder). The part positions itself in front of the
##   player while carried (carry_follow) and decides where it may be put down (carry_put_down: a
##   floor where it fits, collision-checked; the guard also goes back on its mount there, which is
##   the reinstall interaction through the core). Interact puts it down; refused, it stays in the
##   hands with the reason shown. A part that cannot be carried now (the guard on its mount:
##   carry_available false) is not a grab: E selects it. gameplay_assumption: carrying, the poses.
## Pins sweep their hull from the previous grip as well as from the eye.
## Their held layer stops incoming pins without intercepting the view ray.
## Other props use a ray and their radius. Values are gameplay_assumption.

signal held_changed(item: Node3D)

const GROUP: StringName = &"hand_grab"
const SockPlacement := preload("res://scripts/interaction/sock_placement.gd")
const BallPull := preload("res://scripts/interaction/cushion_pull.gd")
const PinPull := preload("res://scripts/interaction/pin_pull.gd")
const SpareShelf := preload("res://scripts/mechanics/spare_shelf.gd")
const KIND_SPARE := &"spare"
const KIND_PIN: StringName = &"pin"
const KIND_BALL: StringName = &"ball"
const KIND_LOOSE: StringName = &"loose"
const KIND_TOOL: StringName = &"tool"
const KIND_STUCK: StringName = &"stuck"
const KIND_WORK: StringName = &"work"
const KIND_CARRY: StringName = &"carry"
## On a collider of a carriable part that is not its child (the GLB's rear guard): the part's node.
const META_CARRY: StringName = &"carry_owner"
## Where the hand holds an item, in the eye's frame (metres).
const HOLD_OFFSET: Vector3 = Vector3(0.0, -0.12, -0.5)
## Closest the held item comes to the eye when a wall pulls it in.
const MIN_HOLD_M: float = 0.18
const FOLLOW_RATE: float = 18.0
## A gentle underhand toss: forward and up (m/s).
const TOSS_FORWARD_M_S: float = 2.4
const TOSS_UP_M_S: float = 1.2
## Leave clearance around held pins and balls near thin guards (metres).
const GRIP_CLEARANCE_M: float = 0.006
## Gameplay tolerances for a planted grip through the accelerator door.
const PULL_STEP_M := 0.22
const PULL_TURN_RAD := deg_to_rad(75.0)
const PULL_LEAN_RETREAT := 0.2  # Fraction of the full inspection lean.
const PULL_VIEW_REACH_M := 0.68
const PIN_SPEED_M_S := 4.6
const GRIPPED := &"mechanic_grip"
const GRIP_FORCE_N := 155.0
const THROW_CONTACT_S := 0.18
const WRIST_TORQUE_NM := 9.0
const PIN_TURN_RAD_S := 10.0
const PIN_DRAG_THRESHOLD_PX := 4.0
const PIN_SCROLL_STEP_M := 0.06
const PIN_SCROLL_SPEED_M_S := 1.2
const PIN_MIN_REACH_M := 0.28
const TOSS_SPIN_RAD_S: float = 4.0
const HOLD_MASK: int = PhysicsLayers.WORLD | PhysicsLayers.TABLE
## A surface a tool is set down on faces up at least this much (normal's y).
const PLACE_MIN_NORMAL_Y: float = 0.7
## Where a tool may be put down (see the header; gameplay_assumption): the environment's floors,
## bench and shelves, and the mechanic's walkway behind the machine.
const PUT_DOWN_PROPS: Array[StringName] = [&"mechanic_floor", &"customer_floor", &"workbench", &"parts_shelf", &"tool_cabinet"]
const PUT_DOWN_COMPONENTS: Array[StringName] = [&"lane.mechanic_walkway"]
const NOT_ON_THE_MACHINE: String = "not on the machine or the lane: put it on a floor or a bench"

## The item in the hand (null when empty) and its kind.
var held: Node3D = null
var held_kind: StringName = &""
var spare_id: StringName = &""
## The last refusal of a grab ("" after a grab that worked).
var last_refusal: String = ""

## Tool prop being held: its home transform and its bodies' layers.
var _tool_prop: StringName = &""
var _tool_home: Transform3D = Transform3D.IDENTITY
var _tool_layers: Dictionary = {}
var _tool_center: Vector3 = Vector3.ZERO
## Tool prop -> the transform it had before it was first picked up (its original bench spot).
var _tool_origin: Dictionary = {}
## Each machine can release an obstruction or detach a guard into these hands.
var _connected_lane: BowlingLane = null
## The part whose removal the player's own grab started (it comes into the hands once free).
var _awaiting_part: StringName = &""
## Layers and mask of a held rigid body, restored when it is put down.
var _held_layer: int = 0
var _held_mask: int = 0
var _radius: float = 0.1
var _last_hold: Transform3D = Transform3D.IDENTITY
var _last_eye: Vector3
var _has_hold: bool = false
var _pulling_pin := false
var _pit_pin := false
var _between_shovels := false
var _opening_z := INF
## The stopped elevator gives way to a pull that a shovel blocks, at the
## pace of a hand (estimated). Half the distance between two shovels makes
## the most room. Going on would bring the next one down on the pin.
const TURN_BACK_M_S := 0.12
const TURN_BACK_M := 0.20
var _clamping: ElevatorDrive = null
var _turned_back_m := 0.0
var _yielding := false
var _pin_button := false
var _pin_dragging := false
var _pin_turn_pending := false
var _pin_pixels := Vector2.ZERO
var _pin_reach := HOLD_OFFSET.length()
var _scroll_reach := 0.0
# Azimuth relative to the player and elevation above horizontal. A new
# grip starts across the palm until the player chooses an orientation.
var _pin_angles := Vector2(0.0, PI * 0.08)
## Only a pin just pulled from this accelerator can prop it during a drag.
var return_pin_source: AcceleratorJam
var _slide_target := Vector3.ZERO
var _sock: SockPlacement
var _pull: BallPull
var _pin_pull: PinPull
var _drag_pixels := Vector2.ZERO
var _pull_stance: Transform3D
var _pull_pitch: float
var _pull_depth: float


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	EventBus.lane_reset.connect(_on_lane_reset)
	EventBus.tool_changed.connect(_on_tool_changed)
	EventBus.player_role_changed.connect(_on_role_changed)


static func find(tree: SceneTree) -> HandGrab:
	return tree.get_first_node_in_group(GROUP) as HandGrab


func is_holding() -> bool:
	return held != null and is_instance_valid(held)


## True when the hit is something a hand can take (whether or not it may be taken now).
func is_grabbable(hit: Dictionary) -> bool:
	return kind_of(hit) != &""


## The grab kind of a pick result (&"" for none).
static func kind_of(hit: Dictionary) -> StringName:
	var collider: Variant = hit.get("collider")
	if collider == null or not is_instance_valid(collider):
		return &""
	var node: Node = collider as Node
	if node == null:
		return &""
	if not SpareShelf.part_of(node).is_empty():
		return KIND_SPARE
	var part: Node3D = carriable_of(node)
	if part is ElevatorRearGuard:
		if part.offers_removal():
			return KIND_WORK
		return KIND_CARRY if part.carry_available() else &""
	if node.has_meta(StuckObject.META_GRAB_COMPONENT):
		return KIND_WORK if bool(node.get_meta(StuckObject.META_WORK, false)) else KIND_STUCK
	if part != null and (not part.has_method(&"carry_available") or bool(part.call(&"carry_available"))):
		return KIND_CARRY
	if node is Pin:
		return KIND_PIN
	if node is BowlingBall:
		return KIND_BALL
	if node is RigidBody3D and node.has_meta(StuckObject.META_KIND):
		return KIND_LOOSE
	if InteractionSystem.tool_of_prop(StringName(hit.get("prop_id", &""))) != InteractionSystem.NO_TOOL:
		return KIND_TOOL
	return &""


## What the hit is, for the prompt ("pin", "ball", "stuck pin", a tool id).
static func item_name(hit: Dictionary) -> String:
	var kind: StringName = kind_of(hit)
	var node: Node = hit.get("collider") as Node if kind != &"" else null
	match kind:
		KIND_SPARE:
			var id := SpareShelf.part_of(node)
			return "%s  ·  Bin %s" % [SpareShelf.part_name(id), SpareShelf.slot_name(id)]
		KIND_STUCK:
			return "stuck %s" % _kind_text(str(node.get_meta(StuckObject.META_KIND, "object")))
		KIND_WORK:
			return ComponentRegistry.display_name(StringName(str(node.get_meta(StuckObject.META_GRAB_COMPONENT))))
		KIND_CARRY:
			return str(carriable_of(node).call(&"carry_name"))
		KIND_PIN:
			return "pin"
		KIND_BALL:
			return "ball"
		KIND_LOOSE:
			return _kind_text(str(node.get_meta(StuckObject.META_KIND, "object")))
		KIND_TOOL:
			return String(InteractionSystem.tool_of_prop(StringName(hit.get("prop_id", &""))))
	return String(hit.get("prop_id", &""))


static func _kind_text(kind: String) -> String:
	return kind.replace("_", " ")


## Why this grabbable cannot be taken now ("" when it can). Stuck objects are the core's to decide
## (their refusal comes from grab()).
func refusal(hit: Dictionary) -> String:
	var kind: StringName = kind_of(hit)
	var node: Node = hit.get("collider") as Node if kind != &"" else null
	if kind == KIND_PIN or (kind == KIND_LOOSE and node.get_meta(StuckObject.META_KIND, "") == "pin"):
		var center := (node as Node3D).global_position
		if node is Pin:
			center = node.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		var controller := LaneController.find(get_tree())
		if controller != null:
			for service: AcceleratorJam in controller.accelerators.values():
				if service.loose_pin_blocked(center):
					return AcceleratorJam.BALL_FIRST
	match kind:
		KIND_PIN:
			return _pin_refusal(node as Pin)
		KIND_BALL:
			return _ball_refusal(node as BowlingBall)
	return ""


## Takes the hit into the hand. Returns "" when it is held, else the reason it is not.
func grab(hit: Dictionary) -> String:
	if is_holding():
		return "the hand is full: put it down first"
	if kind_of(hit) == &"":
		return "nothing to grab there"
	var node: Node = hit.get("collider") as Node
	var reason: String = refusal(hit)
	if reason.is_empty():
		match kind_of(hit):
			KIND_SPARE:
				var shelf := SpareShelf.find(get_tree()) as SpareShelf
				var id := SpareShelf.part_of(node)
				var kit := shelf.take(id) if shelf != null else null
				if kit == null:
					reason = "This bin is empty."
				else:
					_bare_hands()
					kit.global_transform = (node as Node3D).global_transform
					spare_id = id
					_take(kit, KIND_SPARE, 0.115, 0, 0)
			KIND_STUCK:
				reason = _grab_stuck(node)
			KIND_WORK:
				reason = _grab_work(node)
			KIND_CARRY:
				var part: Node3D = carriable_of(node)
				reason = str(part.call(&"carry_pick_up", PlayerController.find(get_tree())))
				if reason.is_empty():
					_take(part, KIND_CARRY, 0.3, 0, 0)
			KIND_PIN:
				var channel := AcceleratorJam.for_stray(node)
				var elevator := _elevator_on(node as Pin)
				if elevator != null:
					take_elevator_pin(node as Pin, elevator)
				else:
					take_pin(node as Pin)
				_pull_out_of(channel)
			KIND_BALL:
				var ball: BowlingBall = node as BowlingBall
				var delivery := pit_delivery(ball)
				var access := AcceleratorJam.for_ball(_lane(), ball) if delivery == null else null
				var pull: BallPull
				if access != null and access.needs_drag(ball):
					pull = access.prepare_drag(ball)
					if pull == null:
						reason = BallPull.BLOCKED
				if reason.is_empty():
					if delivery != null:
						delivery.pull_back()
					_take_ball(ball, access, pull)
			KIND_LOOSE:
				var body: RigidBody3D = node as RigidBody3D
				var layer_loose: int = body.collision_layer
				var mask_loose: int = body.collision_mask
				var inside := AcceleratorJam.for_stray(body)
				_take(body, KIND_LOOSE, 0.15, layer_loose, mask_loose)
				_pull_out_of(inside)
			KIND_TOOL:
				var interaction: InteractionSystem = InteractionSystem.find(get_tree())
				if interaction != null:
					interaction.activate(hit)
			_:
				reason = "nothing to grab there"
	_set_refusal(reason, hit)
	return reason


## A pin lying in a return leaves lengthwise, recorded as a jam or not.
func _pull_out_of(service: AcceleratorJam) -> void:
	if service != null:
		_pulling_pin = true
		return_pin_source = service


## A tool prop into the hand (InteractionSystem.activate calls this after setting the tool).
func hold_tool_prop(prop: StringName) -> void:
	if _tool_prop == prop and is_holding():
		return
	if is_holding():
		_release_without_drop()
	var node: Node3D = ComponentRegistry.prop_node(prop)
	if node == null:
		return
	_tool_prop = prop
	_tool_home = node.global_transform
	if not _tool_origin.has(prop):
		_tool_origin[prop] = node.global_transform
	_tool_layers.clear()
	var box: AABB = ServiceAisle.prop_aabb(prop)
	_tool_center = (box.get_center() - node.global_position) if box.size != Vector3.ZERO else Vector3.ZERO
	var bodies: Array[Node] = node.find_children("*", "CollisionObject3D", true, false)
	if node is CollisionObject3D:
		bodies.append(node)
	for body: Node in bodies:
		_tool_layers[body] = (body as CollisionObject3D).collision_layer
		(body as CollisionObject3D).collision_layer = 0
	_take(node, KIND_TOOL, maxf(box.size.length() * 0.5, 0.05), 0, 0)


## Puts the held item down where the hand is (a pin or a loose body falls from there; a tool prop is
## set on the surface below). Returns false when the hand was empty.
func drop() -> bool:
	return _let_go(Vector3.ZERO)


func drag_lane() -> int:
	if _pin_pull != null:
		return _pin_pull.number
	return _pull.number if _pull != null else 0


## A pin is on the mouse instead of in the hand.
func dragging_pin() -> bool:
	return _pin_pull != null


func drag_for(ball: BowlingBall) -> BallPull:
	return _pull if held == ball else null


func drag_progress() -> float:
	if _pin_pull != null:
		return _pin_pull.progress(_item_transform().origin)
	return _pull.progress() if _pull != null else 0.0


func drag_instruction() -> String:
	if _pin_pull != null:
		return _pin_pull.instruction(_item_transform().origin)
	return _pull.instruction(_eye()) if _pull != null else ""


## Losing the grip removes the hand force, just like letting go.
func cancel_pull() -> void:
	if _pin_pull != null:
		_finish_pin_pull()
	elif _pull != null:
		_finish_pull()


## Grip a pin inside the return where it lies and draw it out with the mouse.
## The caller has checked the same rules as for taking it with the interact key.
func drag_pin(service: AcceleratorJam, pin: RigidBody3D) -> String:
	if is_holding():
		return "Put down the item in your hand first."
	if pin == null:
		return "There is no pin to drag here."
	var layer := pin.collision_layer
	var mask := pin.collision_mask
	_pin_pull = PinPull.new(service, pin, AcceleratorJam.pin_center(pin))
	service.draw_pin(pin)
	_plant_stance()
	if pin is Pin:
		(pin as Pin).grasp()
	_take(pin, KIND_PIN if pin is Pin else KIND_LOOSE, 0.2, layer, mask)
	_set_refusal("", {})
	return ""


func _plant_stance() -> void:
	var player := PlayerController.find(get_tree())
	_pull_stance = player.global_transform
	_pull_pitch = player.pitch
	_pull_depth = player.inspection.depth if player.inspection != null else 0.0


## Letting go adds no motion. Inside the return the pin stays the obstruction.
func _finish_pin_pull() -> void:
	var grip := _pin_pull
	var kept := grip.service.holds_drawn(grip.body)
	_forget()
	var pin := grip.body as Pin
	if pin != null:
		pin.detach(Pin.State.OUT_OF_PLAY if kept else Pin.State.DECK)
		pin.collision_mask = Pin.SERVICE_MASK
		pin.shark_return = true


func _advance_pin_pull(delta: float) -> void:
	var service := _pin_pull.service
	var reason := service.draw_refusal()
	if not reason.is_empty():
		cancel_pull()
		_set_refusal(reason, {})
		return
	if _left_pull_stance():
		_finish_pin_pull()
		return
	var motion := _drag_pixels
	_drag_pixels = Vector2.ZERO
	if not _ui_blocks():
		_pin_pull.move(motion, _eye())
	var current := _item_transform()
	if not _pin_pull.pulling():
		_show_grip(current)
		return
	_pulling_pin = true
	_update_grip(_move_pin(current, _pin_pull.target(current, delta), delta))


func _take_ball(ball: BowlingBall, access: AcceleratorJam, pull: BallPull) -> void:
	if access != null:
		access.pull_ball(ball, pull)
	var layer := ball.collision_layer
	var mask := ball.collision_mask
	if pull != null:
		ball.collision_mask |= Pin.SERVICE_MASK | PhysicsLayers.BALL
		ball.sleeping = false
		_pull = pull
		_plant_stance()
	_take(ball, KIND_BALL, BowlingBall.RADIUS_M, layer, mask)


## Outside a close-up, a short right click still feeds the sock. Wait for
## release to distinguish it from a turn, including near the chute.
func begin_pin_turn() -> void:
	_pin_button = true
	_pin_dragging = false
	_pin_pixels = Vector2.ZERO


func _end_pin_turn() -> void:
	_pin_button = false
	_pin_dragging = false


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_PAUSED] and held is InteractionSystem.ReturnPlunger:
		held.disengage()
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		# Mouse-up can go to another window. Resume carrying without
		# treating a cancelled gesture as a click on the chute.
		_end_pin_turn()
		_scroll_reach = 0.0


func _start_pin_drag() -> void:
	_pin_dragging = true
	var yaw := _eye().global_basis.get_euler().y
	var axis := Basis(Vector3.UP, -yaw) * _item_transform().basis.y.normalized()
	_pin_angles = Vector2(atan2(-axis.z, axis.x), asin(clampf(axis.y, -1.0, 1.0)))


func scroll_pin(steps: float) -> void:
	if _ui_blocks() or _eye() == null:
		return
	_sock = null
	_slide_target = Vector3.ZERO
	# A wheel gesture with the button held must not feed the chute on release.
	if _pin_button and not _pin_dragging:
		_start_pin_drag()
	# A new gesture starts at the measured reach, including when
	# the previous push stopped short against a guard.
	var distance := _item_transform().origin.distance_to(_eye().global_position)
	if is_zero_approx(_scroll_reach) or (_scroll_reach - distance) * steps < 0.0:
		_scroll_reach = distance
	_scroll_reach = maxf(PIN_MIN_REACH_M, _scroll_reach + steps * PIN_SCROLL_STEP_M)


func _turn_pin(motion: Vector2) -> void:
	_pin_pixels += motion
	if not _pin_dragging:
		if _pin_pixels.length() < PIN_DRAG_THRESHOLD_PX:
			return
		_start_pin_drag()
		_sock = null
		_slide_target = Vector3.ZERO
	_pin_angles -= _pin_pixels * (Config.mouse_sensitivity * 2.5)
	_pin_angles.x = wrapf(_pin_angles.x, -PI, PI)
	_pin_angles.y = clampf(_pin_angles.y, -PI * 0.5, PI * 0.5)
	_pin_pixels = Vector2.ZERO
	_pin_turn_pending = true


## Consume a mouse stroke before mouse-look, orbit or toss can use it.
## Mouse-up ends the turn even if the last motion is still queued for physics.
func _plunger_input_enabled() -> bool:
	var interaction := InteractionSystem.find(get_tree())
	var rig := CameraRig.find(get_tree())
	return interaction != null and interaction.input_enabled and _mechanic() and not _ui_blocks() \
			and (rig == null or not rig.is_focusing()) \
			and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or DisplayServer.get_name() == "headless")


func _input(event: InputEvent) -> void:
	if held is InteractionSystem.ReturnPlunger and event is InputEventMouse and _plunger_input_enabled():
		if held.mouse(event, InteractionSystem.find(get_tree())):
			get_viewport().set_input_as_handled()
			return
	if _pin_button and event is InputEventMouse:
		var rig := CameraRig.find(get_tree())
		if not is_holding() or not _mechanic() or _ui_blocks() or (rig != null and rig.is_focusing()):
			_end_pin_turn()
		elif event is InputEventMouseMotion:
			if not (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
				_end_pin_turn()
				return
			_turn_pin(event.screen_relative if not event.screen_relative.is_zero_approx() else event.relative)
			get_viewport().set_input_as_handled()
			return
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
			var clicked := not _pin_dragging
			_end_pin_turn()
			if clicked and not sock_offer().is_empty():
				toggle_sock()
			get_viewport().set_input_as_handled()
			return
	if (_pull == null and _pin_pull == null) or not event is InputEventMouse:
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index != MOUSE_BUTTON_LEFT:
		return
	if button != null and not button.pressed:
		# Discard mouse motion that hasn't reached a physics tick yet.
		cancel_pull()
		if not _ui_blocks():
			get_viewport().set_input_as_handled()
		return
	if not _mechanic() or _ui_blocks() or (Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless"):
		return
	if event is InputEventMouseMotion:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			return
		_drag_pixels += event.screen_relative if not event.screen_relative.is_zero_approx() else event.relative
	get_viewport().set_input_as_handled()


func _finish_pull() -> void:
	var grip := _pull
	var service := _lane().controller.service_for(grip.number)
	_forget()
	service.release_grip(grip)


## A deep pull can start well beyond normal hand reach. Measure the mechanic's
## retreat from the grip stance independently of the ball moving along the rails.
func _left_pull_stance() -> bool:
	var player := PlayerController.find(get_tree())
	if player == null or _pull_stance.basis.z.dot(player.global_basis.z) < cos(PULL_TURN_RAD) \
			or absf(player.pitch - _pull_pitch) > PULL_TURN_RAD:
		return true
	var step := _pull_stance.inverse() * player.global_position
	# A step closer sets a new starting point for backing away.
	if step.z < 0.0:
		_pull_stance.origin += _pull_stance.basis.z * step.z
	if Vector2(step.x, maxf(step.z, 0.0)).length() > PULL_STEP_M:
		return true
	# Leaning in keeps the feet planted. Let go when withdrawing from that view.
	var depth := player.inspection.depth if player.inspection != null else 0.0
	_pull_depth = maxf(_pull_depth, depth)
	return _pull_depth - depth > PULL_LEAN_RETREAT


func _advance_pull() -> void:
	var reason := _lane().controller.service_for(_pull.number).ball_stop_reason()
	if not reason.is_empty():
		cancel_pull()
		_set_refusal(reason, {})
		return
	if _left_pull_stance():
		_finish_pull()
		return
	var ball := held as BowlingBall
	var motion := _drag_pixels
	_drag_pixels = Vector2.ZERO
	if _ui_blocks():
		return
	if not _pull.channel.held_open(_pull.number - _pull.channel.first):
		cancel_pull()
		_set_refusal(BallPull.BLOCKED, {})
		return
	_pull.advance(motion, _eye())
	_show_grip(ball.global_transform)


func sock_offer() -> Dictionary:
	if not is_holding() or not holding_pin() or _pit_pin:
		return {}
	if _sock != null:
		return {"number": _sock.number, "side": _sock.side, "target": _sock.target, "active": true}
	var eye := _eye()
	return SockPlacement.nearest(held, _lane(), eye.global_position) if eye != null else {}


func toggle_sock() -> void:
	if _sock != null:
		_sock = null
		return
	var offer := sock_offer()
	if offer.is_empty():
		_set_refusal(SockPlacement.FAR, {})
		return
	var assist := SockPlacement.new()
	if not assist.begin(offer, held as RigidBody3D):
		_set_refusal(SockPlacement.BLOCKED, {})
		return
	_set_refusal("", {})
	var interaction := InteractionSystem.find(get_tree())
	if interaction != null:
		interaction.last_blocked_reason = ""
	_sock = assist


## Throws the held item gently forward (a tool prop is put down instead).
func toss() -> bool:
	var eye: Camera3D = _eye()
	var forward: Vector3 = -eye.global_basis.z if eye != null else Vector3.FORWARD
	return _let_go(forward * TOSS_FORWARD_M_S + Vector3.UP * TOSS_UP_M_S)


func _unhandled_input(event: InputEvent) -> void:
	if not is_holding() or event.is_echo() or not event.is_action_pressed(&"toss"):
		return
	if not _mechanic() or _ui_blocks():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and is_instance_valid(return_pin_source):
		var interaction := InteractionSystem.find(get_tree())
		if interaction != null and interaction.try_grip_behind_pin(self):
			get_viewport().set_input_as_handled()
			return
	# A click on a free mouse captures it (PlayerController); only an aiming click tosses.
	if event is InputEventMouseButton and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	toss()
	get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	_connect_views()
	if not is_holding():
		if held != null:
			_forget()
		return
	if not _still_ours():
		_forget()
		return
	if _pin_pull != null:
		_advance_pin_pull(delta)
		return
	if _pull != null:
		_advance_pull()
		return
	# Finish sliding a trapped pin out from under its neighbour, then reach
	# from the actual grip without first hauling the pin up to the camera.
	if _sock != null and _slide_target == Vector3.ZERO:
		_advance_sock(delta)
		return
	if held_kind == KIND_CARRY:
		var carrier: PlayerController = PlayerController.find(get_tree())
		if carrier != null:
			if held is InteractionSystem.ReturnPlunger and held.busy() and not _plunger_input_enabled():
				held.disengage()
			held.call(&"carry_follow", carrier)
			if carrier.hands != null and carrier.eye != null:
				carrier.hands.set_holding(true, carrier.eye.global_transform.affine_inverse() * (held.call(&"carry_grip_point") as Vector3), true, float(held.call(&"carry_span")))
		return
	var goal: Transform3D = hold_transform()
	var weight: float = 1.0 - exp(-FOLLOW_RATE * delta)
	var current: Transform3D = _item_transform()
	# A loose ball can be farther from the grip than a typical pickup.
	var follow_limit := AcceleratorJam.SERVICE_REACH_M + BowlingBall.RADIUS_M if held_kind == KIND_BALL else 1.5
	if held_kind == KIND_BALL and not _has_hold:
		# Ease the first movement even for a long reach.
		follow_limit = INF
	var next: Transform3D = current.interpolate_with(goal, weight) if current.origin.distance_to(goal.origin) < follow_limit else goal
	var way := 0.0
	if held_kind == KIND_BALL:
		# A ball's edge can reach a rail even when its centre ray is clear.
		var camera := _eye()
		var reach := _grip_reach(next)
		if camera == null or reach < 0.0:
			return
		next.origin = camera.global_position.lerp(next.origin, reach)
	elif holding_pin():
		var camera := _eye()
		if camera == null:
			return
		# A pin caught on a rail can lag far behind the desired grip.
		# Only a jump of the player themselves is a teleport.
		var relocated := _last_eye.is_finite() and camera.global_position.distance_to(_last_eye) > follow_limit
		_last_eye = camera.global_position
		if relocated:
			# Only an explicit player relocation changes the reference
			# frame. Do not drag the pin across the machine behind us.
			_pulling_pin = false
			_pit_pin = false
			_slide_target = Vector3.ZERO
			_scroll_reach = 0.0
			next = goal
		var turning := _pin_dragging or _pin_turn_pending
		if (turning or not is_zero_approx(_scroll_reach)) and not relocated:
			# Start from the real grip. A rail may have stopped the pin well
			# short of the usual carrying pose. Share one hand speed limit.
			next = _pivot_pin(current, goal.basis.y, delta) if turning else current
			if turning and next == current and current.basis.y.angle_to(goal.basis.y) > 0.01:
				_turn_elevator_back()
			_pin_turn_pending = next.basis != current.basis and next.basis.y.angle_to(goal.basis.y) > 0.0001
			if not is_zero_approx(_scroll_reach):
				var remaining := PIN_SPEED_M_S * delta - next.origin.distance_to(current.origin)
				if remaining > 0.0:
					next = _scroll_grip(next, camera.global_position, remaining, delta)
			_update_grip(next)
			return
		elif _pit_pin:
			# A sweep from the eye would start the full pin inside the
			# overflow pipe. Let the real pin turn and slide on the lip.
			var player := camera.get_parent() as PlayerController
			if player.inspection is PlayerController.PitInspection:
				next.origin = camera.global_position.lerp(next.origin, _grip_reach(next))
			elif current.origin.distance_to(goal.origin) < 0.08:
				_pit_pin = false
			_update_grip(next)
			return
		elif _pulling_pin:
			# Swing the long axis into the palm without corkscrewing the
			# pin around its own axis as it comes out of the machine.
			var align := Quaternion(current.basis.y.normalized(), goal.basis.y.normalized())
			next.basis = Basis(align) * current.basis
			# Pull a lower pin sideways out from under its neighbour first.
			if is_instance_valid(return_pin_source) and current.origin.z > return_pin_source.inspection_rim().z - Pin.HEIGHT_M * 0.5:
				# A return pin must leave lengthwise. Across the palm
				# it is wider than the two rear uprights of the return.
				next = return_pin_source.pin_pull_grip(held as RigidBody3D, current, next.origin)
			elif _slide_target != Vector3.ZERO:
				next = Transform3D(current.basis, _slide_target)
				if current.origin.distance_to(_slide_target) < 0.005:
					_slide_target = Vector3.ZERO
			elif current.origin.distance_to(goal.origin) < 0.08:
				_pulling_pin = false
		else:
			var safe := _grip_reach(next)
			if safe < 0.0:
				next = goal
				safe = _grip_reach(next)
			if safe < 0.0:
				if not _has_hold or relocated:
					return
				# A rail beside the eye can block the reach sweep even
				# while the pin itself has space to turn in the hand.
				next.origin = current.origin
			else:
				next.origin = camera.global_position.lerp(next.origin, safe)
		if relocated:
			_carry_along(next)
		elif _pulling_pin or _has_hold:
			next = _move_pin(current, next, delta)
			# Between two shovels the pull keeps its own slower pace.
			if not (_pulling_pin and _between_shovels):
				way = _free_way(current, next.origin, goal.origin)
			if _slide_target != Vector3.ZERO and next.origin.distance_to(current.origin) < 0.002:
				_slide_target = Vector3.ZERO
	_update_grip(next, way)


func _advance_sock(delta: float) -> void:
	var eye := _eye()
	if eye == null or not is_instance_valid(_sock.deck) or eye.global_position.distance_to(_sock.target.origin) > InteractionSystem.MACHINE_PIN_REACH_M + 0.1:
		_sock = null
		_set_refusal(SockPlacement.FAR, {})
		return
	_last_eye = eye.global_position
	var current := _item_transform()
	var goal := _sock.next_goal(current)
	var next := _move_pin(current, goal, delta)
	var body := held as RigidBody3D
	# Open the grip at the measured mouth position. No last-frame snap
	# or residual hand force on the first step of free fall.
	if Pin.at_sock(current, _sock.target) and body.linear_velocity.length() < 0.02 and body.angular_velocity.length() < 0.05:
		if _sock.release(body, _held_layer, _held_mask):
			_forget()
			return
	else:
		_update_grip(next)
		if not _sock.obstructed(current, next, delta):
			return
	_sock = null
	_set_refusal(SockPlacement.BLOCKED, {})


func _update_grip(next: Transform3D, way: float = 0.0) -> void:
	if held.is_in_group(GRIPPED):
		var current := _item_transform()
		drive_grip(held as RigidBody3D, current, next, get_physics_process_delta_time(), way)
		_show_grip(current)
	else:
		held.global_transform = Transform3D(_tool_home.basis, next.origin - _tool_center) if held_kind == KIND_TOOL else next
		_show_grip(next)


## The player was moved, so no hand motion leads to the new spot. Set the
## pin down at rest in the grip there. Every other move uses drive_grip.
func _carry_along(grip: Transform3D) -> void:
	var body := held as RigidBody3D
	if body is Pin:
		(body as Pin).place(grip.translated_local(Vector3.DOWN * Pin.HEIGHT_M * 0.5))
	else:
		body.global_transform = grip
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.reset_physics_interpolation()


## The glove follows the body even when the load cannot reach the target.
func _show_grip(next: Transform3D) -> void:
	_last_hold = next
	_has_hold = true
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null and player.hands != null and player.eye != null:
		var point := player.eye.global_transform.affine_inverse() * next.origin
		# Keep the glove within arm's reach along the actual grip ray.
		if held.is_in_group(GRIPPED):
			point = point.limit_length(PULL_VIEW_REACH_M)
		player.hands.set_holding(true, point)


## Where the held item's centre goes now (world): HOLD_OFFSET from the eye, pulled in front of
## anything between the eye and it.
func hold_transform() -> Transform3D:
	var eye: Camera3D = _eye()
	if eye == null:
		return _item_transform()
	var eye_xform: Transform3D = eye.global_transform
	var wanted: Vector3 = eye_xform * HOLD_OFFSET
	var from: Vector3 = eye_xform.origin
	var direction: Vector3 = (wanted - from).normalized()
	var reach: float = from.distance_to(wanted)
	var world: World3D = eye.get_world_3d()
	if world != null and not holding_pin() and held_kind != KIND_BALL:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, wanted + direction * _radius, HOLD_MASK)
		var player: PlayerController = PlayerController.find(get_tree())
		if player != null:
			query.exclude = [player.get_rid()]
		var hit: Dictionary = world.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			reach = clampf(from.distance_to(hit["position"] as Vector3) - _radius, MIN_HOLD_M, reach)
	var basis: Basis = Basis(Vector3.UP, eye_xform.basis.get_euler().y)
	if holding_pin():
		reach = _pin_reach
		basis = basis * Basis(Vector3.UP, _pin_angles.x) * Basis(Vector3.FORWARD, PI * 0.5 - _pin_angles.y)
	elif held_kind == KIND_TOOL:
		basis = _tool_home.basis
	return Transform3D(basis, from + direction * reach)


func holding_pin() -> bool:
	return _pin_pull == null and _holds_pin_body()


func _holds_pin_body() -> bool:
	return held_kind == KIND_PIN or (held_kind == KIND_LOOSE and held.get_meta(StuckObject.META_KIND, "") == "pin")


## Sweep the whole pin or ball. CCD alone cannot help if the hand
## spawns the body behind a wall.
## A negative fraction means that even the initial pose is obstructed.
func _grip_reach(target: Transform3D) -> float:
	var eye := _eye()
	if eye == null:
		return -1.0
	var player := eye.get_parent() as PlayerController
	if player != null and player.inspection is PlayerController.PitInspection:
		# Only the forearm reaches down from the opening. The load starts
		# on the belt and collides with the machine along its own path.
		return player.inspection.clearance(eye, target.origin)
	var start := Transform3D(target.basis, eye.global_position)
	return _grip_sweep(start, target.origin - start.origin, GRIP_CLEARANCE_M)


## Move along the line through the hand, even when the pin is off-centre.
## Keep only the distance actually reached so a blocked push cannot build up.
func _scroll_grip(current: Transform3D, eye: Vector3, remaining: float, delta: float) -> Transform3D:
	var ray := current.origin - eye
	var distance := ray.length()
	var limit := minf(remaining, PIN_SCROLL_SPEED_M_S * delta)
	# Preserve the requested distance while a heavy pin accelerates.
	# Discard any part of the request that the sweep actually blocks.
	var step := clampf(_scroll_reach - distance, -limit, limit)
	# A long machine pickup can start beyond normal carrying reach.
	step = clampf(step, minf(0.0, PIN_MIN_REACH_M - distance), maxf(0.0, InteractionSystem.HAND_REACH_M - distance))
	if is_zero_approx(step):
		_scroll_reach = 0.0
		return current
	var next := _pull_through(current, ray.normalized() * step, limit)
	var reached := next.origin.distance_to(eye)
	_pin_reach = clampf(reached, PIN_MIN_REACH_M, InteractionSystem.HAND_REACH_M)
	# Sliding along a flight spends part of the stroke lifting over the sill.
	var sliding := _between_shovels and (reached - distance) * step > 0.0000001
	# While the elevator still gives way, the pull goes on.
	if is_equal_approx(reached, _scroll_reach) or (not sliding and not _yielding and absf(reached - distance - step) > 0.00001):
		_scroll_reach = 0.0
	return next


## Turn about the centre, preserving axial roll. Sample the tip arc in
## steps of at most 4 mm. When a rail catches one end, ease the grip away
## from the contact only as far as the swept hull and hand speed allow.
func _pivot_pin(current: Transform3D, direction: Vector3, delta: float) -> Transform3D:
	var axis := current.basis.y.normalized()
	var next := _pivot_toward(current, direction, delta)
	if next != current or axis.is_equal_approx(direction):
		return next
	# A low crossbar can prevent lifting the head but leave room to
	# turn on the belt. A narrow side opening can allow just the tilt.
	var flat := axis.slide(Vector3.UP)
	var goal := direction.slide(Vector3.UP)
	if flat.length_squared() > 0.000001 and goal.length_squared() > 0.000001:
		next = _pivot_toward(current, goal.normalized() * flat.length() + Vector3.UP * axis.y, delta)
		if next == current:
			next = _pivot_toward(current, flat.normalized() * goal.length() + Vector3.UP * direction.y, delta)
	return next


func _pivot_toward(current: Transform3D, direction: Vector3, delta: float) -> Transform3D:
	var turn := Quaternion(current.basis.y.normalized(), direction.normalized())
	var angle := turn.get_angle()
	if angle < 0.0001:
		return current
	var step := minf(angle, PIN_TURN_RAD_S * delta)
	var count := ceili(step / 0.02)
	var next := current
	var remaining := PIN_SPEED_M_S * delta
	for i: int in range(1, count + 1):
		var trial := next
		trial.basis = Basis(Quaternion.IDENTITY.slerp(turn, step * i / (angle * count))) * current.basis
		var shift := _pivot_clearance(trial)
		if not shift.is_zero_approx():
			if shift.length() > minf(0.008, remaining) or _grip_sweep(next, shift, 0.0, true) < 1.0:
				return next
			trial.origin += shift
			if _grip_sweep(trial, Vector3.ZERO, 0.0) < 0.0:
				return next
			remaining -= shift.length()
		next = trial
	return next


func _pivot_clearance(grip: Transform3D) -> Vector3:
	var space := held.get_world_3d().direct_space_state
	if held_kind == KIND_PIN:
		grip.origin -= grip.basis.y * Pin.HEIGHT_M * 0.5
	var query := _grip_query(0.0)
	var separation := Vector3.ZERO
	for child: Node in held.get_children():
		var shape := child as CollisionShape3D
		if shape == null or shape.disabled:
			continue
		query.shape = shape.shape
		query.transform = grip * shape.transform
		# A single pin section can touch multiple faces of both shovels.
		# Keep the opposing face when finding the deepest overlap.
		var points := space.collide_shape(query, 48)
		for i: int in range(0, points.size(), 2):
			var offset := points[i + 1] - points[i]
			if offset.length_squared() > separation.length_squared():
				separation = offset
	return separation + separation.normalized() * 0.0005


## A jammed pin can already touch both shovels when the hand takes over.
## Shape casts ignore initial overlap. Test the pull along each open axis
## and keep a swept step only when it reduces the deepest penetration.
func _ease_pin(current: Transform3D, motion: Vector3, shift: Vector3, limit: float) -> Transform3D:
	var best := current
	var depth := shift.length_squared()
	# The two faces can oppose one another. Probe a short arc either
	# side of vertical in the plane of the pull to find a way out.
	var vertical := Vector3.UP if motion.y >= 0.0 else Vector3.DOWN
	var sideways := vertical.cross(motion).normalized()
	var steps: Array[Vector3] = [shift, motion]
	if not sideways.is_zero_approx():
		for angle: float in [0.0, 5.0, -5.0, 10.0, -10.0, 15.0, -15.0, 30.0, -30.0]:
			steps.append(vertical.rotated(sideways, deg_to_rad(angle)) * 0.008)
	for offset: Vector3 in steps:
		var step := offset.limit_length(minf(limit, 0.008))
		var fraction := _grip_sweep(current, step, 0.0, true)
		if fraction <= 0.0:
			continue
		var trial := current.translated(step * fraction)
		var overlap := _pivot_clearance(trial).length_squared()
		if overlap < depth:
			best = trial
			depth = overlap
			if depth == 0.0:
				break
	return best


## While the pin is still between flights, pulling straight at the eye
## can lever its head into the upper pan. Try a flatter pull over the sill
## when the complete pin fits. This only steers the hand force.
func _pull_through(current: Transform3D, motion: Vector3, limit: float) -> Transform3D:
	_yielding = false
	if _between_shovels and current.origin.z > _opening_z and motion.z < 0.0:
		var flat := motion
		flat.y = minf(flat.y, 0.10 * limit)
		var level := _guide_pin(current, flat.normalized() * motion.length(), limit)
		if level.origin.z < current.origin.z - 0.001:
			return level
	var next := _guide_pin(current, motion, limit)
	if _between_shovels and (next.origin - current.origin).dot(motion.normalized()) < minf(0.0005, motion.length() * 0.5):
		_yielding = _turn_elevator_back()
	return next


## A shovel still bears on the pin. Turn the elevator back with the pull
## until the pin has room to come out.
func _turn_elevator_back() -> bool:
	if not is_instance_valid(_clamping) or _clamping.is_turning() or _turned_back_m >= TURN_BACK_M:
		return false
	var step := TURN_BACK_M_S * get_physics_process_delta_time()
	_turned_back_m += step
	_clamping.turn_back(step)
	return true


## The stopped elevator whose shovel still holds a pin that was let go
## halfway out, or null.
func _elevator_on(pin: Pin) -> ElevatorDrive:
	if not pin.is_free() or not pin.shark_return:
		return null
	for view: PinsetterView in _lane().views:
		if view.elevator != null and not view.elevator.is_turning() and view.elevator.touches(pin):
			return view.elevator
	return null


## The elevator mouth can require lifting the pin first, then sliding
## straight out under the next shovel. Measure each candidate with the
## three actual sections, including the end pose at a grazing contact.
func _guide_pin(current: Transform3D, motion: Vector3, limit: float) -> Transform3D:
	var shift := _pivot_clearance(current)
	if not shift.is_zero_approx():
		return _ease_pin(current, motion, shift, limit)
	var best := current
	var error := motion.length_squared()
	var steps: Array[Vector3] = [motion]
	if _pulling_pin:
		# A horizontal sweep can graze the bead of the next tray.
		# Try separating by up to 1 mm as the pin slides out, still
		# sweeping the full hull and requiring progress toward the hand.
		if _between_shovels:
			var across := motion.slide(Vector3.UP)
			steps.append(across.limit_length(0.003) - (motion - across).limit_length(0.001))
		for axis: Vector3 in [Vector3.UP, Vector3.BACK, Vector3.RIGHT]:
			var tangent := motion.slide(axis)
			if not tangent.is_zero_approx() and not tangent.is_equal_approx(motion):
				steps.append(tangent)
	for step: Vector3 in steps:
		var travel := _grip_sweep(current, step, 0.0, true)
		if travel <= 0.0:
			continue
		var offset := step * travel
		var trial := current.translated(offset)
		var correction := _pivot_clearance(trial)
		if not correction.is_zero_approx():
			offset = (offset + correction).limit_length(limit)
			trial = current.translated(offset)
			if _grip_sweep(current, offset, 0.0, true) < 1.0 or not _pivot_clearance(trial).is_zero_approx():
				continue
		var remaining := offset.distance_squared_to(motion)
		if remaining < error:
			best = trial
			error = remaining
			if error < 0.00000001:
				break
	return best


## Even when both eye rays are clear, turning can move the ends of the
## pin across a rail. Sweep the translation, then check the new angle.
func _move_pin(current: Transform3D, target: Transform3D, delta: float) -> Transform3D:
	# The shovel pull only pivots the long axis. A sock reach needs the
	# entire release orientation and uses the regular swept turn below.
	if _pulling_pin and _between_shovels and _sock == null:
		var pivot := _pivot_pin(current, target.basis.y, delta)
		var remaining := PIN_SPEED_M_S * delta - current.origin.distance_to(pivot.origin)
		var limit := clampf(remaining, 0.0, PIN_SCROLL_SPEED_M_S * delta)
		return _pull_through(pivot, (target.origin - pivot.origin).limit_length(limit), limit)
	var next := _follow_pin(current, target, delta)
	var angle := current.basis.get_rotation_quaternion().angle_to(target.basis.get_rotation_quaternion())
	if angle > 0.00001:
		next.basis = current.basis.slerp(target.basis, minf(1.0, PIN_TURN_RAD_S * delta / angle))
		if _grip_sweep(next, Vector3.ZERO, 0.001) < 0.0:
			next.basis = current.basis
	return next


func _follow_pin(current: Transform3D, target: Transform3D, delta: float) -> Transform3D:
	var motion := (target.origin - current.origin).limit_length(PIN_SPEED_M_S * delta)
	var travel := _grip_sweep(current, motion, 0.001, true)
	var next := current
	next.origin += motion * maxf(travel, 0.0)
	if _pulling_pin and travel < 1.0 and _slide_target == Vector3.ZERO:
		# Let the pin ride along the side of a shaft or rail as it comes
		# off the belt. Only spend this tick's remaining travel.
		var pin := held as Pin
		# A stray accelerator pin is loose debris. It has the same swept
		# sections but no deck contacts, so use the tangent sweeps below.
		var rest := pin.contact_normal(next) if pin != null else Vector3.ZERO
		if not rest.is_zero_approx() and motion.dot(rest) < 0.0:
			var along := motion.slide(rest) * (1.0 - travel)
			next.origin += along * maxf(0.0, _grip_sweep(next, along, 0.0005, true))
		# Opposing rails can give the envelope a misleading contact
		# normal. Sweep the actual sections along each tangent and
		# take only motion that reduces the remaining grip error.
		if next.origin.distance_squared_to(current.origin) < 0.000004:
			for axis: Vector3 in [Vector3.UP, Vector3.BACK, Vector3.RIGHT]:
				var slide := motion.slide(axis)
				var fraction := _grip_sweep(current, slide, 0.0005, true)
				var point := current.origin + slide * maxf(0.0, fraction)
				if point.distance_squared_to(target.origin) < next.origin.distance_squared_to(target.origin):
					next.origin = point
	# If a narrow guard moved between the hand and the eye, draw the
	# pin around its free edge. Both legs must fit the whole pin.
	if travel < 0.05 and not _pulling_pin and _sock == null and motion.dot(_eye().global_basis.z) > 0.005:
		var retract := (target.origin - current.origin).project(_eye().global_basis.z)
		for side: float in [1.0, -1.0]:
			var offset := side * _eye().global_basis.x * Pin.HEIGHT_M * 0.5
			if _grip_sweep(current, offset, 0.0005, true) < 1.0:
				continue
			if _grip_sweep(current.translated(offset), retract, 0.001) >= 1.0:
				next.origin = current.origin + offset.limit_length(PIN_SPEED_M_S * delta)
				break
	return next


## How far the pin can go on straight to the end of the pull, so the hand
## brakes for that and not for one tick's step. Zero while the pin rides
## along a rail or is led around something: only the next step is known then.
func _free_way(current: Transform3D, next: Vector3, end: Vector3) -> float:
	var rest := end - current.origin
	if (next - current.origin).angle_to(rest) > 0.01:
		return 0.0
	return rest.length() * _grip_sweep(current, rest, 0.001, true)


func _grip_query(margin: float) -> PhysicsShapeQueryParameters3D:
	var query := PhysicsShapeQueryParameters3D.new()
	query.collision_mask = Pin.SERVICE_MASK | _held_mask
	query.margin = margin
	query.exclude = [(held as RigidBody3D).get_rid()]
	return query


func _grip_sweep(start: Transform3D, motion: Vector3, margin: float, separating: bool = false) -> float:
	var space := held.get_world_3d().direct_space_state
	if held_kind == KIND_PIN:
		start.origin -= start.basis.y * (0.5 * Pin.HEIGHT_M)
	var query := _grip_query(margin)
	var safe := 1.0
	for child: Node in held.get_children():
		var shape := child as CollisionShape3D
		if shape == null or shape.disabled:
			continue
		query.shape = shape.shape
		query.transform = start * shape.transform
		query.motion = Vector3.ZERO
		if not separating and not space.intersect_shape(query, 1).is_empty():
			return -1.0
		if motion.is_zero_approx():
			continue
		query.motion = motion
		var sweep := space.cast_motion(query)
		if sweep.is_empty():
			return -1.0
		safe = minf(safe, sweep[0])
	return safe


# --- Internals ----------------------------------------------------------------------------------

func _grab_stuck(handle: Node) -> String:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	var component: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_COMPONENT)))
	var kind_name: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_INTERACTION)))
	if interaction == null:
		return "no interaction system"
	_connect_views()
	if not interaction.select(component):
		return "unknown component %s" % component
	# The core decides; when it clears the object, PinsetterView signals it and the object comes out
	# into this hand (_on_stuck_object_cleared).
	var result: InteractionResult = interaction.perform_by_player(kind_name, handle as Pin)
	if not result.allowed:
		return result.reason
	return ""


## A part worked on in place: select it and send its interaction (the core decides). A removal the
## core allows brings the part into the hands once it is free (_on_part_detached).
func _grab_work(handle: Node) -> String:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	var component: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_COMPONENT)))
	var kind_name: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_INTERACTION)))
	if interaction == null:
		return "no interaction system"
	_connect_views()
	if not interaction.select(component):
		return "unknown component %s" % component
	# A removal the core allows arms expect_part (InteractionSystem.perform_by_player).
	var result: InteractionResult = interaction.perform_by_player(kind_name)
	if not result.allowed:
		return result.reason
	return ""


## The player's own removal of a part was allowed (InteractionSystem.perform_by_player, from its
## handles or the action menu): once it is free it comes into both hands (_on_part_detached).
func expect_part(component_id: StringName) -> void:
	_connect_views()
	_awaiting_part = component_id


## The carriable part a collider belongs to (META_CARRY on it, or a node with carry_pick_up up its
## parents), or null.
static func carriable_of(node: Node) -> Node3D:
	if node != null and node.has_meta(META_CARRY):
		var owner_node: Variant = node.get_meta(META_CARRY)
		return owner_node as Node3D if owner_node is Node3D and is_instance_valid(owner_node) else null
	var current: Node = node
	while current != null:
		if current.has_method(&"carry_pick_up"):
			return current as Node3D
		current = current.get_parent()
	return null


## A removed part came free (PinsetterView.part_detached): into both hands when the player's own
## grab removed it and the hands are empty.
func _on_part_detached(component_id: StringName, part: Node3D) -> void:
	if component_id != _awaiting_part:
		return
	_awaiting_part = &""
	if is_holding() or not _mechanic() or part == null:
		return
	if str(part.call(&"carry_pick_up", PlayerController.find(get_tree()))).is_empty():
		_take(part, KIND_CARRY, 0.3, 0, 0)


## The core cleared a stuck object (PinsetterView.stuck_object_cleared). When the player's own
## clear_obstruction did it (a grab or the action menu), the object comes out as a loose body: into
## the hand when it is empty, else it falls from where it was. Otherwise (a sandbox repair) the core
## removed it and nothing comes out.
func _on_stuck_object_cleared(component_id: StringName, kind: String, layout: StringName, where: Transform3D) -> void:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	if interaction == null or interaction.performing.is_empty() or interaction.selected_id != component_id:
		return
	var debris: RigidBody3D
	if ComponentRegistry.base_id(component_id) == AcceleratorJam.ASSEMBLY:
		var detector := _lane().controller.service_for(ComponentRegistry.instance_lane(component_id))
		if detector != null:
			var drawn := detector.wedged_pin() != null and detector.holds_drawn(detector.wedged_pin())
			debris = detector.release_object()
			if drawn:
				# It came out on the mouse, or fell out after letting go.
				if _pin_pull != null and held == debris:
					debris.collision_layer = PhysicsLayers.HELD_PIN
				return
		if debris is Pin:
			if is_holding() or not _mechanic():
				debris.detach(Pin.State.OUT_OF_PLAY)
			else:
				take_pin(debris)
				return_pin_source = detector
			return
	if debris == null and kind == "ball":
		debris = _house_ball(ComponentRegistry.instance_lane(component_id), where)
	if debris == null:
		debris = StuckObject.build_debris(kind, layout)
		_items_parent().add_child(debris)
		if kind == "pin":
			where.basis *= Basis(Vector3.BACK, PI / 2.0)
		debris.global_transform = where
	if is_holding() or not _mechanic():
		debris.sleeping = false
		return
	if debris is BowlingBall:
		_take_ball(debris as BowlingBall, null, null)
		return
	var layer: int = debris.collision_layer
	var mask: int = debris.collision_mask
	_take(debris, KIND_LOOSE, maxf(StuckObject.local_bounds(debris).size.length() * 0.5, 0.06), layer, mask)
	if kind == "pin" and ComponentRegistry.base_id(component_id) == NexgenCycle.SWEEP:
		# Grip at board level first so a prone mechanic can pull the
		# pin along the lane without twisting it up into the blade.
		_pulling_pin = true
		_slide_target = debris.global_position + Vector3.BACK * Pin.HEIGHT_M * 0.5
	elif kind == "pin" and ComponentRegistry.base_id(component_id) == AcceleratorJam.ASSEMBLY:
		_pulling_pin = true
		return_pin_source = _lane().controller.service_for(ComponentRegistry.instance_lane(component_id))


## The ball that was under the sweep, as a house ball of that lane. On the pit belt it goes back to
## the rack, and a saved game keeps it.
func _house_ball(number: int, where: Transform3D) -> BowlingBall:
	var lane := _lane()
	var ball := BowlingBall.create(StuckObject.BALL_WEIGHT_LB)
	ball.name = "HouseBall"
	lane.add_child(ball)
	ball.global_transform = where
	lane.controller.service_for(maxi(1, number)).track_house_ball(ball)
	return ball


func _connect_views() -> void:
	var lane := _lane()
	if lane == null or lane == _connected_lane or lane.views.is_empty():
		return
	if is_instance_valid(_connected_lane):
		for view: PinsetterView in _connected_lane.views:
			if is_instance_valid(view):
				view.stuck_object_cleared.disconnect(_on_stuck_object_cleared)
				view.part_detached.disconnect(_on_part_detached)
	_connected_lane = lane
	for view: PinsetterView in lane.views:
		view.stuck_object_cleared.connect(_on_stuck_object_cleared)
		view.part_detached.connect(_on_part_detached)


func _pin_refusal(pin: Pin) -> String:
	if pin == null:
		return "not a pin"
	if pin.is_machine_carried() or pin.state == Pin.State.OUT_OF_PLAY:
		return ""
	if not pin.is_free():
		return "That pin is no longer available."
	var lane: BowlingLane = _lane()
	if lane == null:
		return ""
	for view: PinsetterView in lane.views:
		if view.deck == null or not view.deck.pins.has(pin):
			continue
		if view.deck.is_watching():
			return "a delivery is in progress: wait until the pins settle"
		if pin.state == Pin.State.DECK and pin.spot > 0 and (view.deck.standing_mask() & (1 << (pin.spot - 1))) != 0:
			return "that pin stands on its spot and counts for the frame"
		break
	return ""


## Direct access from above the cushion must never claim a ball on
## another lane or reach through the door into the accelerator.
static func pit_delivery(ball: BowlingBall) -> BallReturn:
	var player := PlayerController.find(ball.get_tree())
	if player == null or not player.inspection is PlayerController.PitInspection:
		return null
	var number := player.inspection.lane_number
	var delivery := player.lane.ball_return.pit_delivery(ball, number)
	if delivery == null or player.lane.controller.service_for(number).needs_drag(ball):
		return null
	return delivery


func _ball_refusal(ball: BowlingBall) -> String:
	if ball == null:
		return "not a ball"
	var lane: BowlingLane = _lane()
	var delivery := pit_delivery(ball)
	if delivery != null:
		return lane.controller.service_for(delivery._channel.first).ball_stop_reason()
	if lane != null and lane.controller != null:
		for detector: AcceleratorJam in lane.controller.accelerators.values():
			if detector.needs_drag(ball) and not detector.is_ball_target(ball):
				return "Wait for the ball to stop inside the mini door."
	var service := AcceleratorJam.for_ball(lane, ball)
	if service != null:
		return service.pickup_refusal(ball)
	if lane != null and lane.ball_return != null and lane.ball_return.guides(ball):
		return "Stop both lanes and wait for the ball return to stop."
	if lane != null and ball == lane.ball and lane.ball_return != null:
		if lane.ball_return.on_rack:
			return "the ball is on the rack for the bowler"
	if lane != null and ball == lane.ball and lane.deck != null and lane.deck.is_watching() and not lane.ball_return.dead_on_lane():
		return "a delivery is in progress"
	if ball.freeze:
		return "the ball is held by the machine"
	return ""


## Release this same dynamic body to the door prop grip.
func leave_pin() -> RigidBody3D:
	var pin := held as RigidBody3D
	_forget()
	return pin


func take_elevator_pin(pin: Pin, lift: ElevatorDrive = null) -> void:
	take_pin(pin)
	_clamping = lift
	_turned_back_m = 0.0
	var deck := pin.get_parent() as PinDeck
	_between_shovels = _pulling_pin and deck != null
	if _between_shovels:
		var guard := _lane().controller.machine_view(deck._number).rear_guard
		_opening_z = guard.mount_aabb().position.z
	# Align across the opening without flipping the pin end for end.
	# The usual head-up carry angle can catch the next shovel.
	_pin_angles = Vector2.ZERO
	if hold_transform().basis.y.dot(pin.global_basis.y) < 0.0:
		_pin_angles.x = PI


func take_pin(pin: Pin, under_pin: bool = false) -> void:
	var deck := pin.get_parent() as PinDeck
	if deck != null and pin.is_machine_carried():
		deck.take_carried_pin(pin, true)
	else:
		pin.grasp()
	_take(pin, KIND_PIN, 0.2, 0, 0)
	if pin.shark_return and _eye() != null:
		var center := _item_transform().origin
		var toward := _eye().global_position - center
		_pulling_pin = toward.length() <= InteractionSystem.MACHINE_PIN_REACH_M + Pin.HEIGHT_M
		if under_pin and _pulling_pin:
			# Draw the base out along the guide first. A straight lift
			# levers the following load up against the count rod.
			_slide_target = center - pin.global_basis.y * (Pin.HEIGHT_M * 0.75)


func _take(item: Node3D, kind: StringName, radius: float, layer: int, mask: int) -> void:
	held = item
	held_kind = kind
	_radius = radius
	_held_layer = layer
	_held_mask = mask
	_has_hold = false
	if item is RigidBody3D and kind in [KIND_PIN, KIND_LOOSE, KIND_BALL]:
		var body := item as RigidBody3D
		body.add_to_group(GRIPPED)
		body.freeze = false
		body.sleeping = false
		body.collision_mask |= Pin.SERVICE_MASK
	if _pin_pull != null:
		(held as RigidBody3D).collision_layer = PhysicsLayers.HELD_PIN
	elif holding_pin():
		# A relocation can happen between the grab and the first physics
		# tick. Track the original eye before moving the held pin.
		var eye := _eye()
		_last_eye = eye.global_position if eye != null else Vector3.INF
		if eye != null and (eye.get_parent() as PlayerController).inspection is PlayerController.PitInspection:
			_pit_pin = true
			# Grip lengthwise in the narrow opening. The wrist can still
			# turn the pin and the wheel can still adjust the reach.
			_pin_angles = Vector2(PI * 0.5, 0.0)
		(held as RigidBody3D).collision_layer = PhysicsLayers.HELD_PIN
	held_changed.emit(item)


## SaveService has re-created the carried state after lane_reset emptied the hands.
func restore_ladder(ladder: RearLadder) -> void:
	if not is_holding() and ladder.carried:
		_take(ladder, KIND_CARRY, 0.3, 0, 0)


func _let_go(velocity: Vector3, put_down: bool = true) -> bool:
	if not is_holding():
		return false
	if _pull != null or _pin_pull != null:
		if put_down:
			return false
		cancel_pull()
		return true
	if held_kind == KIND_SPARE:
		if put_down:
			_set_refusal("Use [E] on the matching part or return it to the shelf.", {})
			return false
		_forget()
		return true
	var item: Node3D = held
	var kind: StringName = held_kind
	if kind == KIND_CARRY:
		var interaction_system: InteractionSystem = InteractionSystem.find(get_tree())
		var aimed: Dictionary = interaction_system.pick_from_camera() if interaction_system != null else {}
		var refused: String = str(item.call(&"carry_put_down", PlayerController.find(get_tree()), aimed))
		if not refused.is_empty():
			_set_refusal(refused, {})
			return false
		_set_refusal("", {})
		_forget()
		return true
	var at: Transform3D = _last_hold if _has_hold else hold_transform()
	if kind == KIND_TOOL:
		var reason: String = _set_tool_down(at.origin)
		if not reason.is_empty():
			_set_refusal(reason, {})
			return false
		_set_refusal("", {})
		var prop: StringName = _tool_prop
		_forget()
		var interaction: InteractionSystem = InteractionSystem.find(get_tree())
		if interaction != null and interaction.current_tool == InteractionSystem.tool_of_prop(prop):
			interaction.set_tool(InteractionSystem.NO_TOOL)
		return true
	var pin_body := holding_pin()
	if pin_body and put_down:
		# Opening the hand adds no motion. Jolt resolves existing contacts
		# at the real pose even when a moving part has closed on the pin.
		# Only a throw needs clearance for an additional impulse.
		at = _item_transform()
		# A settled point of contact may include the solver's permitted
		# penetration. Block a throw through a solid, and allow a throw
		# against it so the rigid body takes the impact on release.
		if not velocity.is_zero_approx() and (_throw_obstructed(at) \
				or (not _pulling_pin and _grip_reach(at) <= 0.0)):
			_set_refusal("Move the pin clear before tossing it, or press E to let go here.", {})
			return false
		_set_refusal("", {})
	match kind:
		KIND_PIN:
			var pin: Pin = item as Pin
			_forget()
			pin.detach(Pin.State.DECK)
			pin.collision_mask = Pin.SERVICE_MASK
			pin.shark_return = true
		KIND_BALL:
			return _release_ball(item as BowlingBall, velocity, put_down)
		KIND_LOOSE:
			_forget()
	if not velocity.is_zero_approx() and item is RigidBody3D:
		var body := item as RigidBody3D
		body.apply_central_impulse(body.mass * velocity)
		if pin_body:
			var spin := at.basis.y.cross(velocity.normalized()) * TOSS_SPIN_RAD_S
			body.apply_torque_impulse(_turn_impulse(body, spin))
	return true


func _throw_obstructed(at: Transform3D) -> bool:
	if _grip_sweep(at, Vector3.ZERO, 0.0) >= 0.0:
		return false
	var body := held as RigidBody3D
	return body == null or body.get_contact_count() == 0 or _pivot_clearance(at).length() > 0.002


func _release_ball(ball: BowlingBall, velocity: Vector3, put_down: bool) -> bool:
	var lane := _lane()
	var service := AcceleratorJam.for_ball(lane, ball)
	if not _still_ours():
		# The role change may already have returned a re-grabbed delivery.
		_forget()
		return true
	# The sphere is already colliding at its real position. Contact
	# with a belt or guard must not lock the grip shut. A toss against
	# a wall is resolved by the same contacts as any other impulse.
	_forget()
	_set_refusal("", {})
	# A pulled ball may already have cleared the detector while carried.
	if service != null or (lane != null and ball == lane.ball and lane.ball_return.placed_by_hand):
		ball.collision_mask |= Pin.SERVICE_MASK
	if not velocity.is_zero_approx():
		# The hand first arrests any motion away from the throw. Limit
		# the entire impulse to the grip over the length of a stroke.
		# Sideways momentum and forward motion carry through release.
		var along := velocity.normalized()
		var stroke := velocity - along * minf(0.0, ball.linear_velocity.dot(along))
		ball.apply_central_impulse((ball.mass * stroke).limit_length(GRIP_FORCE_N * THROW_CONTACT_S))
	if service != null and service.lodged(ball):
		service.placed(ball)
	elif lane != null and ball == lane.ball and put_down and velocity == Vector3.ZERO:
		lane.ball_return.put_down_by_hand()
	return true


## Puts the held tool prop down (its bodies' layers back): on the level surface under the dot when
## it is within arm's reach, else on the surface below the hand at `point`. Returns "" when it is
## down, else why not (the surface is not a floor or a bench; nothing under the hand).
func _set_tool_down(point: Vector3) -> String:
	var node: Node3D = held
	var world: World3D = node.get_world_3d()
	if world == null:
		return "nothing to set it on"
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var exclude: Array[RID] = []
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null:
		exclude.append(player.get_rid())
	var hit: Dictionary = {}
	var eye: Camera3D = _eye()
	if eye != null:
		var from: Vector3 = eye.global_position
		var aimed: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from - eye.global_basis.z * InteractionSystem.HAND_REACH_M, HOLD_MASK)
		aimed.exclude = exclude
		hit = space.intersect_ray(aimed)
		if not hit.is_empty():
			var aimed_refusal: String = put_down_refusal(hit)
			if not aimed_refusal.is_empty():
				return aimed_refusal
			if (hit["normal"] as Vector3).y < PLACE_MIN_NORMAL_Y:
				hit = {}
	if hit.is_empty():
		var below: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(point, point + Vector3.DOWN * 4.0, HOLD_MASK)
		below.exclude = exclude
		hit = space.intersect_ray(below)
		if hit.is_empty():
			return "nothing to set it on"
		var below_refusal: String = put_down_refusal(hit)
		if not below_refusal.is_empty():
			return below_refusal
	var box: AABB = ServiceAisle.prop_aabb(_tool_prop)
	var half_height: float = box.size.y * 0.5 if box.size != Vector3.ZERO else 0.02
	var rest: Vector3 = (hit["position"] as Vector3) + Vector3.UP * half_height
	node.global_transform = Transform3D(_tool_home.basis, rest - _tool_center)
	_restore_tool_layers()
	return ""


## Why a tool may not be set down on what a ray hit ("" for a floor or a bench; see the header).
static func put_down_refusal(hit: Dictionary) -> String:
	var collider: Variant = hit.get("collider")
	if collider == null or not is_instance_valid(collider):
		return "nothing to set it on"
	var body: CollisionObject3D = collider as CollisionObject3D
	if body == null or (body.collision_layer & PhysicsLayers.TABLE) != 0:
		return NOT_ON_THE_MACHINE
	var component: StringName = ComponentRegistry.component_of(body)
	if not component.is_empty():
		return "" if PUT_DOWN_COMPONENTS.has(ComponentRegistry.base_id(component)) else NOT_ON_THE_MACHINE
	if PUT_DOWN_PROPS.has(ComponentRegistry.prop_of(body)):
		return ""
	# The building's own floors, the service aisle and the rear ladder's platform are floors; the
	# neighbouring lanes' scenery (their lanes and machines) is not.
	var node: Node = body
	while node != null:
		if node.is_in_group(CenterBuilding.SCENERY_GROUP):
			return NOT_ON_THE_MACHINE
		if node is ServiceAisle or node is RearLadder or node is CenterBuilding:
			return ""
		node = node.get_parent()
	return NOT_ON_THE_MACHINE


func _restore_tool_layers() -> void:
	for body: Variant in _tool_layers:
		if is_instance_valid(body):
			(body as CollisionObject3D).collision_layer = int(_tool_layers[body])
	_tool_layers.clear()


## Returns a held tool prop to where it was taken from (the tool changed), or lets go of anything
## else without moving it.
func _release_without_drop() -> void:
	if held_kind == KIND_TOOL and is_holding():
		held.global_transform = _tool_home
		_restore_tool_layers()
		_forget()
	elif is_holding():
		_let_go(Vector3.ZERO)


## Empties the hand. A ball or loose body gets its collision layers back (another system may have
## taken it: BallReturn, a lane reset); its freeze is left to whoever has it now.
func _forget() -> void:
	if is_instance_valid(held) and held.is_in_group(GRIPPED):
		held.remove_from_group(GRIPPED)
	_sock = null
	return_pin_source = null
	_drag_pixels = Vector2.ZERO
	if held_kind == KIND_SPARE:
		var shelf := SpareShelf.find(get_tree()) as SpareShelf
		if shelf != null and is_instance_valid(held):
			shelf.restock(held)
		spare_id = &""
	if _pull == null and (held_kind == KIND_BALL or held_kind == KIND_LOOSE) and is_instance_valid(held):
		var body: CollisionObject3D = held as CollisionObject3D
		body.collision_layer = _held_layer
		# BallReturn restores the delivery mask when the ball reaches the rack.
		if not (held_kind == KIND_BALL and _lane() != null and held == _lane().ball and _lane().ball_return.on_rack):
			body.collision_mask = _held_mask
	_pull = null
	_pin_pull = null
	held = null
	held_kind = &""
	_pulling_pin = false
	_pit_pin = false
	_between_shovels = false
	_clamping = null
	_end_pin_turn()
	_pin_turn_pending = false
	_pin_reach = HOLD_OFFSET.length()
	_scroll_reach = 0.0
	_pin_angles = Vector2(0.0, PI * 0.08)
	_slide_target = Vector3.ZERO
	_tool_prop = &""
	_has_hold = false
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null and player.hands != null:
		player.hands.set_holding(false)
	held_changed.emit(null)


## A validated installation and a manual return both replenish the
## practice shelf. Failed attempts leave the same spare in the hand.
func return_spare() -> void:
	if held_kind == KIND_SPARE:
		last_refusal = ""
		_forget()


## False when something else took the item (PinDeck reset the pin, the ball return took the ball,
## the node is gone).
func _still_ours() -> bool:
	match held_kind:
		KIND_CARRY:
			return bool(held.call(&"carry_is_held"))
		KIND_PIN:
			return (held as Pin).state == Pin.State.HELD
		KIND_BALL:
			var lane: BowlingLane = _lane()
			if AcceleratorJam.for_ball(lane, held as BowlingBall) != null:
				return true
			return lane == null or lane.ball_return == null or held != lane.ball or (not lane.ball_return.on_rack and not lane.ball_return.is_travelling())
	return true


func _item_transform() -> Transform3D:
	if held_kind == KIND_PIN:
		var xform: Transform3D = held.global_transform
		return Transform3D(xform.basis, xform.origin + xform.basis.y * Pin.HEIGHT_M * 0.5)
	if held_kind == KIND_TOOL:
		return Transform3D(held.global_basis, held.global_position + _tool_center)
	return held.global_transform


## A hand commands a grip, never a body transform. Work about the
## centre of mass so turning a pin around its midpoint doesn't make
## the grip creep. Clamp both reactions and let Jolt solve contacts.
## `target` can be one tick's step of a longer straight pull. `way` is then
## the whole free distance ahead; without it the hand stops at `target`.
static func drive_grip(body: RigidBody3D, current: Transform3D, target: Transform3D, delta: float, way: float = 0.0) -> void:
	var center := body.center_of_mass - (Vector3.UP * Pin.HEIGHT_M * 0.5 if body is Pin else Vector3.ZERO)
	var offset := target * center - current * center
	var max_accel := GRIP_FORCE_N / body.mass
	var speed := minf(PIN_SPEED_M_S, sqrt(2.2 * max_accel * offset.length()))
	if way > 0.0:
		# Brake with the force left beside the weight. In steps of one tick
		# a stop from speed v takes v * v / (2 * brake) + v * delta / 2.
		# A turn near the end still has to carry the centre of mass around.
		var brake := max_accel - body.get_gravity().length()
		var half := 0.5 * brake * delta
		speed = minf(PIN_SPEED_M_S, sqrt(half * half + 2.0 * brake * maxf(way, offset.length())) - half)
	var velocity := (offset / delta).limit_length(speed)
	# Slide along fixed steel and the moving face of the hinged cushion.
	# Leave pins and other balls free to be pushed by the grip.
	if body is BowlingBall:
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		if state != null:
			for i: int in state.get_contact_count():
				var other := state.get_contact_collider_object(i) as PhysicsBody3D
				if other == null:
					continue
				var surface := Vector3.ZERO
				if not other is StaticBody3D:
					if ComponentRegistry.base_id(ComponentRegistry.component_of(other)) != PairReturn.PIT_BOARD:
						continue
					surface = state.get_contact_collider_velocity_at_position(i)
				var normal := state.get_contact_local_normal(i)
				var into := (velocity - surface).dot(normal)
				if into < 0.0:
					velocity -= normal * into
	var acceleration := (velocity - body.linear_velocity) / delta
	var gravity := body.get_gravity() * body.gravity_scale
	body.apply_central_force(((acceleration - gravity) * body.mass).limit_length(GRIP_FORCE_N))

	var rotation := (target.basis * current.basis.transposed()).get_rotation_quaternion()
	if rotation.w < 0.0:
		rotation = -rotation
	var axis := Vector3(rotation.x, rotation.y, rotation.z)
	var turn := 2.0 * atan2(axis.length(), rotation.w)
	var spin := axis.normalized() * minf(PIN_TURN_RAD_S, turn / delta)
	var torque := _turn_impulse(body, (spin - body.angular_velocity) / delta)
	body.apply_torque(torque.limit_length(WRIST_TORQUE_NM))


static func _turn_impulse(body: RigidBody3D, change: Vector3) -> Vector3:
	if not body.inertia.is_zero_approx():
		var frame := body.global_basis
		return frame * (body.inertia * (frame.transposed() * change))
	var inverse := body.get_inverse_inertia_tensor()
	return Vector3.ZERO if is_zero_approx(inverse.determinant()) else inverse.inverse() * change


func _set_refusal(reason: String, hit: Dictionary) -> void:
	last_refusal = reason
	if reason.is_empty():
		return
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	# A stuck object's refusal is the core's and was already signalled by perform_by_player.
	if interaction != null and kind_of(hit) != KIND_STUCK and kind_of(hit) != KIND_WORK:
		interaction.last_blocked_reason = reason
		var verb: StringName = &"put_down" if hit.is_empty() else &"grab"
		interaction.interaction_blocked.emit(StringName(hit.get("component_id", &"")), verb, reason)


func _eye() -> Camera3D:
	var player: PlayerController = PlayerController.find(get_tree())
	return player.eye if player != null and player.eye != null and player.eye.is_inside_tree() else null


func _mechanic() -> bool:
	var player: PlayerController = PlayerController.find(get_tree())
	return player == null or player.role == PlayerController.ROLE_MECHANIC


func _ui_blocks() -> bool:
	var ui: UiRoot = UiRoot.find(get_tree())
	return ui != null and ui.has_modal()


func _lane() -> BowlingLane:
	var controller: LaneController = LaneController.find(get_tree())
	return controller.get_parent() as BowlingLane if controller != null else null


## Where loose debris lives in the tree: beside the pins (the lane), else this node's parent.
func _items_parent() -> Node:
	var lane: BowlingLane = _lane()
	return lane if lane != null else get_parent()


## A lane reset or a load: the hand lets go, every tool goes back to its original spot, the hands
## are bare, and loose objects taken out of the machine are gone (PinDeck / BallReturn put the
## pins and the ball back themselves).
func _on_lane_reset() -> void:
	_awaiting_part = &""
	if is_holding():
		if held_kind == KIND_TOOL:
			_restore_tool_layers()
		elif held_kind == KIND_CARRY:
			held.call(&"carry_cancel")
		_forget()
	for prop: Variant in _tool_origin:
		var node: Node3D = ComponentRegistry.prop_node(StringName(str(prop)))
		if node != null:
			node.global_transform = _tool_origin[prop] as Transform3D
	_bare_hands()
	for debris: Node in get_tree().get_nodes_in_group(StuckObject.DEBRIS_GROUP):
		if debris == held:
			_forget()
		debris.remove_from_group(StuckObject.DEBRIS_GROUP)
		debris.queue_free()


func _on_tool_changed(tool: StringName) -> void:
	if held_kind == KIND_TOOL and is_holding() and InteractionSystem.tool_of_prop(_tool_prop) != tool:
		_release_without_drop()


## Back to the bowler: the hand lets go where it last was (the player has already moved to the
## approach when this arrives); a tool goes back where it was taken from and the hands are bare.
func _on_role_changed(role: StringName) -> void:
	if role != PlayerController.ROLE_BOWLER:
		return
	if is_holding():
		if held_kind == KIND_TOOL:
			_release_without_drop()
		elif held_kind == KIND_CARRY:
			held.call(&"carry_cancel")
			_forget()
		else:
			# Not a put-down: a ball let go this way follows the out-of-play rule (BallReturn).
			_let_go(Vector3.ZERO, false)
	_bare_hands()


func _bare_hands() -> void:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	if interaction != null:
		interaction.set_tool(InteractionSystem.NO_TOOL)
