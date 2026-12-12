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
## - A pin (Pin) only when it is free (on the deck or in the pit, never carried by the machine:
##   path, distributor, holders, tongs), when no delivery is being watched (PinDeck.is_watching:
##   the bowler is not mid-delivery), and when it is not a pin standing on its spot (it counts in
##   PinDeck.standing_mask, so the score would change). A held pin is Pin.State.HELD (not free, not
##   carried), so PinDeck neither counts it nor moves it; put down, it is a free pin with no spot
##   (deadwood): in the pit the machine takes it back as usual (PinDeck._collect_pit_pins), elsewhere
##   it stays where it lies (taking a pin away from the machine is the mechanic's call: the machine
##   then has fewer than 22). gameplay_assumption: these rules.
## - A BowlingBall wedged in the accelerator follows the service interlocks in AcceleratorJam.
##   Place it on clear rear floor to release that body from the jam.
## - Otherwise the ball (BowlingBall) only when it is loose: not on the rack (the bowler's), not moved by the
##   ball return, no delivery watched. In the pit (put down or tossed) the machine takes it as
##   usual. Put down anywhere else, it stays where it lies until the player goes back to bowling
##   (BallReturn.put_down_by_hand); tossed, it follows the ball return's out-of-play rule. It is
##   never carried through the machine.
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
##   guard's handles (remove), a flipped elevator shovel (adjust), the AS cable's unplugged connector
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
## The held item sits HOLD_OFFSET from the eye and follows it; a ray from the eye pulls it in front
## of any wall or machine part in between, so it is never pushed into geometry. While held it has
## no collision layer (the view ray and the player do not hit it). Values are gameplay_assumption.

signal held_changed(item: Node3D)

const GROUP: StringName = &"hand_grab"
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
## The last refusal of a grab ("" after a grab that worked).
var last_refusal: String = ""

## Tool prop being held: its home transform and its bodies' layers.
var _tool_prop: StringName = &""
var _tool_home: Transform3D = Transform3D.IDENTITY
var _tool_layers: Dictionary = {}
var _tool_center: Vector3 = Vector3.ZERO
## Tool prop -> the transform it had before it was first picked up (its original bench spot).
var _tool_origin: Dictionary = {}
## The PinsetterView whose stuck_object_cleared this hand listens to.
var _view_connected: PinsetterView = null
## The part whose removal the player's own grab started (it comes into the hands once free).
var _awaiting_part: StringName = &""
## Layers and mask of a held rigid body, restored when it is put down.
var _held_layer: int = 0
var _held_mask: int = 0
var _radius: float = 0.1
var _last_hold: Transform3D = Transform3D.IDENTITY
var _has_hold: bool = false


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
	if node.has_meta(StuckObject.META_GRAB_COMPONENT):
		return KIND_WORK if bool(node.get_meta(StuckObject.META_WORK, false)) else KIND_STUCK
	var part: Node3D = carriable_of(node)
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
				var pin: Pin = node as Pin
				pin.hold()
				_take(pin, KIND_PIN, 0.2, 0, 0)
			KIND_BALL:
				var ball: BowlingBall = node as BowlingBall
				var layer: int = ball.collision_layer
				var mask: int = ball.collision_mask
				_freeze(ball)
				_take(ball, KIND_BALL, BowlingBall.RADIUS_M, layer, mask)
			KIND_LOOSE:
				var body: RigidBody3D = node as RigidBody3D
				var layer_loose: int = body.collision_layer
				var mask_loose: int = body.collision_mask
				_freeze(body)
				_take(body, KIND_LOOSE, 0.15, layer_loose, mask_loose)
			KIND_TOOL:
				var interaction: InteractionSystem = InteractionSystem.find(get_tree())
				if interaction != null:
					interaction.activate(hit)
			_:
				reason = "nothing to grab there"
	_set_refusal(reason, hit)
	return reason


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
	# A click on a free mouse captures it (PlayerController); only an aiming click tosses.
	if event is InputEventMouseButton and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	toss()
	get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	_connect_view()
	if not is_holding():
		if held != null:
			_forget()
		return
	if not _still_ours():
		_forget()
		return
	if held_kind == KIND_CARRY:
		var carrier: PlayerController = PlayerController.find(get_tree())
		if carrier != null:
			held.call(&"carry_follow", carrier)
			if carrier.hands != null and carrier.eye != null:
				carrier.hands.set_holding(true, carrier.eye.global_transform.affine_inverse() * (held.call(&"carry_grip_point") as Vector3), true, float(held.call(&"carry_span")))
		return
	var goal: Transform3D = hold_transform()
	var weight: float = 1.0 - exp(-FOLLOW_RATE * delta)
	var current: Transform3D = _item_transform()
	var next: Transform3D = current.interpolate_with(goal, weight) if current.origin.distance_to(goal.origin) < 1.5 else goal
	_place_item(next)
	_last_hold = next
	_has_hold = true
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null and player.hands != null and player.eye != null:
		player.hands.set_holding(true, player.eye.global_transform.affine_inverse() * next.origin)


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
	if world != null:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, wanted + direction * _radius, HOLD_MASK)
		var player: PlayerController = PlayerController.find(get_tree())
		if player != null:
			query.exclude = [player.get_rid()]
		var hit: Dictionary = world.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			reach = clampf(from.distance_to(hit["position"] as Vector3) - _radius, MIN_HOLD_M, reach)
	var basis: Basis = Basis(Vector3.UP, eye_xform.basis.get_euler().y)
	if held_kind == KIND_PIN:
		# The pin lies across the palm, its head to the left, tilted up a little.
		basis = basis * Basis(Vector3.FORWARD, PI * 0.42)
	elif held_kind == KIND_TOOL:
		basis = _tool_home.basis
	return Transform3D(basis, from + direction * reach)


# --- Internals ----------------------------------------------------------------------------------

func _grab_stuck(handle: Node) -> String:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	var component: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_COMPONENT)))
	var kind_name: StringName = StringName(str(handle.get_meta(StuckObject.META_GRAB_INTERACTION)))
	if interaction == null:
		return "no interaction system"
	_connect_view()
	if not interaction.select(component):
		return "unknown component %s" % component
	# The core decides; when it clears the object, PinsetterView signals it and the object comes out
	# into this hand (_on_stuck_object_cleared).
	var result: InteractionResult = interaction.perform_by_player(kind_name)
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
	_connect_view()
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
	_connect_view()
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
func _on_stuck_object_cleared(_component_id: StringName, kind: String, layout: StringName, where: Transform3D) -> void:
	var interaction: InteractionSystem = InteractionSystem.find(get_tree())
	if interaction == null or interaction.performing.is_empty():
		return
	var debris: RigidBody3D = StuckObject.build_debris(kind, layout)
	_items_parent().add_child(debris)
	debris.global_transform = where
	if is_holding() or not _mechanic():
		debris.sleeping = false
		return
	var layer: int = debris.collision_layer
	var mask: int = debris.collision_mask
	_freeze(debris)
	_take(debris, KIND_LOOSE, maxf(StuckObject.local_bounds(debris).size.length() * 0.5, 0.06), layer, mask)


func _connect_view() -> void:
	var view: PinsetterView = _view()
	if view == _view_connected or view == null:
		return
	if _view_connected != null and is_instance_valid(_view_connected) and _view_connected.stuck_object_cleared.is_connected(_on_stuck_object_cleared):
		_view_connected.stuck_object_cleared.disconnect(_on_stuck_object_cleared)
	if _view_connected != null and is_instance_valid(_view_connected) and _view_connected.part_detached.is_connected(_on_part_detached):
		_view_connected.part_detached.disconnect(_on_part_detached)
	_view_connected = view
	view.stuck_object_cleared.connect(_on_stuck_object_cleared)
	view.part_detached.connect(_on_part_detached)


func _pin_refusal(pin: Pin) -> String:
	if pin == null:
		return "not a pin"
	if not pin.is_free():
		return "the machine is carrying that pin"
	var lane: BowlingLane = _lane()
	if lane != null and lane.deck != null:
		if lane.deck.is_watching():
			return "a delivery is in progress: wait until the pins settle"
		if pin.state == Pin.State.DECK and pin.spot > 0 and (lane.deck.standing_mask() & (1 << (pin.spot - 1))) != 0:
			return "that pin stands on its spot and counts for the frame"
	return ""


func _ball_refusal(ball: BowlingBall) -> String:
	if ball == null:
		return "not a ball"
	var lane: BowlingLane = _lane()
	if lane != null and lane.controller.accelerator != null and lane.controller.accelerator.manages(ball):
		return lane.controller.accelerator.pickup_refusal(ball)
	if lane != null and lane.ball_return != null:
		if lane.ball_return.on_rack:
			return "the ball is on the rack for the bowler"
		if lane.ball_return.is_travelling():
			return "the ball return is moving the ball"
	if lane != null and lane.deck != null and lane.deck.is_watching():
		return "a delivery is in progress"
	if ball.freeze:
		return "the ball is held by the machine"
	return ""


func _take(item: Node3D, kind: StringName, radius: float, layer: int, mask: int) -> void:
	held = item
	held_kind = kind
	_radius = radius
	_held_layer = layer
	_held_mask = mask
	_has_hold = false
	held_changed.emit(item)


## SaveService has re-created the carried state after lane_reset emptied the hands.
func restore_ladder(ladder: RearLadder) -> void:
	if not is_holding() and ladder.carried:
		_take(ladder, KIND_CARRY, 0.3, 0, 0)


static func _freeze(body: RigidBody3D) -> void:
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	body.collision_layer = 0
	body.collision_mask = 0
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO


func _let_go(velocity: Vector3, put_down: bool = true) -> bool:
	if not is_holding():
		return false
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
	match kind:
		KIND_PIN:
			var pin: Pin = item as Pin
			_forget()
			# Free, no spot: deadwood wherever it lands (see the header).
			pin.release_at(Transform3D(at.basis, at.origin - at.basis.y * Pin.HEIGHT_M * 0.5))
			pin.linear_velocity = velocity
		KIND_BALL, KIND_LOOSE:
			var body: RigidBody3D = item as RigidBody3D
			var lane: BowlingLane = _lane()
			if kind == KIND_BALL and lane != null:
				var service: AcceleratorJam = lane.controller.accelerator
				if service != null and service.lodged(body as BowlingBall):
					return _release_jammed_ball(service, body as BowlingBall, at.origin, velocity, put_down)
			var layer: int = _held_layer
			var mask: int = _held_mask
			_forget()
			body.global_transform = at
			body.collision_layer = layer
			body.collision_mask = mask
			body.freeze = false
			body.sleeping = false
			body.linear_velocity = velocity
			if lane != null and body == lane.ball and put_down and velocity == Vector3.ZERO:
				lane.ball_return.put_down_by_hand()
	return true


## A jammed ball is still the same rigid body in hand. Only release it onto a clear floor.
func _release_jammed_ball(service: AcceleratorJam, ball: BowlingBall, point: Vector3, velocity: Vector3, put_down: bool) -> bool:
	var rest: Vector3 = Vector3.ZERO
	if put_down:
		var why: String = service.pickup_refusal(ball)
		if not why.is_empty():
			_set_refusal(why, {})
			return false
		rest = service.floor_position(point)
		if velocity != Vector3.ZERO or not rest.is_finite():
			_set_refusal("Set the ball on clear rear aisle flooring, away from the ladder mount.", {})
			return false
	ball.collision_layer = _held_layer
	ball.collision_mask = _held_mask
	_forget()
	_set_refusal("", {})
	if put_down:
		ball.launch(rest, Vector3.ZERO, Vector3.ZERO)
		service.placed(ball)
	else:
		# Switching roles cancels the lift. Keep the obstruction and the body together.
		service.cancel_lift(ball)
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
		return "" if PUT_DOWN_COMPONENTS.has(component) else NOT_ON_THE_MACHINE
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
	if (held_kind == KIND_BALL or held_kind == KIND_LOOSE) and held != null and is_instance_valid(held):
		var body: CollisionObject3D = held as CollisionObject3D
		body.collision_layer = _held_layer
		body.collision_mask = _held_mask
	held = null
	held_kind = &""
	_tool_prop = &""
	_has_hold = false
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null and player.hands != null:
		player.hands.set_holding(false)
	held_changed.emit(null)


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
			if lane != null and lane.controller.accelerator != null and lane.controller.accelerator.manages(held as BowlingBall):
				return true
			return lane == null or lane.ball_return == null or (not lane.ball_return.on_rack and not lane.ball_return.is_travelling())
	return true


func _item_transform() -> Transform3D:
	if held_kind == KIND_PIN:
		var xform: Transform3D = held.global_transform
		return Transform3D(xform.basis, xform.origin + xform.basis.y * Pin.HEIGHT_M * 0.5)
	if held_kind == KIND_TOOL:
		return Transform3D(held.global_basis, held.global_position + _tool_center)
	return held.global_transform


func _place_item(xform: Transform3D) -> void:
	if held_kind == KIND_PIN:
		held.global_transform = Transform3D(xform.basis, xform.origin - xform.basis.y * Pin.HEIGHT_M * 0.5)
	elif held_kind == KIND_TOOL:
		held.global_transform = Transform3D(_tool_home.basis, xform.origin - _tool_center)
	else:
		held.global_transform = xform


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


func _view() -> PinsetterView:
	var lane: BowlingLane = _lane()
	return lane.view if lane != null else null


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
		elif held_kind == KIND_BALL:
			(held as BowlingBall).collision_layer = _held_layer
			(held as BowlingBall).collision_mask = _held_mask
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
