extends GutTest
## The mechanic's hands on the real main scene (HandGrab, the aiming dot, the J1 stuck object):
## grabbing pins and tools, the toss, and a J1 cleared by hand. Driven by input actions (interact,
## toss, crouch) with the view turned toward the target; positions are only set to put the player
## at a step's start. The assertions check the game state: the core's answers, PinDeck's pins and
## mask, the current tool.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_S: float = 40.0
const SHAFT: StringName = &"table.swing_shaft"
const TS1: StringName = &"table.switch_ts1"

var center: BowlingCenter = null
var recorded: int = 0
var ready_count: int = 0
var _seed: int


func before_each() -> void:
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	recorded = 0
	ready_count = 0
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"toss", &"crouch", &"move_forward", &"crawl"]:
		Input.action_release(action)
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.rng_seed = _seed


func _on_delivery(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
	recorded += 1


func _on_ready() -> void:
	ready_count += 1


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _hud() -> MechanicHud:
	return UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud


func test_the_hand_is_installed() -> void:
	assert_not_null(_hand())
	assert_eq(HandGrab.find(get_tree()), _hand())
	assert_false(_hand().is_holding())
	assert_true(PhysicsLayers.INTERACTION_MASK & PhysicsLayers.PICKABLE != 0, "the view ray sees grab handles")


func test_opening_the_hand_during_a_pickup_preserves_the_pins_momentum() -> void:
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _stand_facing(Vector3(0, 0.1, -10), 0.6)
	_player().set_look(0.0, 0.0)
	var pin := _pin_on_spot(center.lane.deck, 1)
	pin.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0.0, 0.15, -10.0)))
	pin.linear_velocity = Vector3.RIGHT * 0.25
	pin.angular_velocity = Vector3.UP
	var pose := pin.global_transform
	var hand := _hand()
	hand.take_pin(pin)
	assert_false(pin.freeze)
	assert_eq(pin.global_transform, pose)
	assert_eq(pin.linear_velocity, Vector3.RIGHT * 0.25)
	assert_eq(pin.angular_velocity, Vector3.UP)
	assert_ne(pin.collision_mask & PhysicsLayers.WORLD, 0)
	await wait_physics_frames(5)
	var speed := pin.linear_velocity
	var spin := pin.angular_velocity
	pose = pin.global_transform
	assert_gt(speed.y, 0.1, "gravity and the lifting force act on the same pin")
	assert_true(hand.drop())
	assert_eq(pin.global_transform, pose)
	assert_eq(pin.linear_velocity, speed)
	assert_eq(pin.angular_velocity, spin)
	assert_false(pin.freeze)


func test_released_deadwood_reports_contacts_for_the_elevator(from_pit: Variant = use_parameters([false, true])) -> void:
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _stand_facing(Vector3(0, 0.1, -10), 0.6)
	_player().set_look(0.0, 0.0)
	var deck := center.lane.deck
	var pin := _pin_on_spot(deck, 1)
	# An ordinary fallen pin begins without a service pin's contact monitor.
	var pose := Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, 0.07, -10))
	pin.release_at(pose, Pin.State.PIT if from_pit else Pin.State.DECK)
	assert_false(pin.shark_return)
	var hand := _hand()
	assert_eq(hand.grab({"collider": pin}), "")
	await wait_physics_frames(8)
	assert_false(pin.shark_return, "picking up deadwood alone does not activate transport")
	var impacts: Array[Node] = []
	pin.body_entered.connect(func(body: Node) -> void: impacts.append(body))
	assert_true(hand.toss() if from_pit else hand.drop(), hand.last_refusal)
	assert_true(pin.shark_return)
	assert_true(pin.contact_monitor)
	assert_true(await wait_until(func() -> bool: return not impacts.is_empty(), 2.0, "released pin impact"))
	assert_true(pin.is_free())
	assert_false(_pin_on_spot(deck, 2).shark_return, "ordinary rack pins stay on their scoring path")
	assert_eq(deck.pins.size(), 22)


## A standing pin on its spot counts for the frame: the hand refuses it. A pin that rolled off the
## deck onto the lane is grabbed (crouched: standing, the floor is beyond arm's reach), carried,
## put down and tossed; PinDeck keeps its 22 pins and never counts the held one.
func test_grab_a_loose_pin_and_toss_it() -> void:
	var deck: PinDeck = center.lane.deck
	var hud: MechanicHud = _hud()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var full_mask: int = deck.standing_mask()
	assert_eq(full_mask, 1023, "ten pins stand")
	var head: Pin = _pin_on_spot(deck, 1)
	assert_not_null(head)
	var standing: Dictionary = {"collider": head}
	assert_string_contains(_hand().refusal(standing), "counts for the frame")
	assert_ne(_hand().grab(standing), "")
	assert_false(_hand().is_holding(), "a standing pin is not taken")
	# Test start: the head pin has rolled off the deck and lies on the lane in front of the machine.
	# By trial, 4 m keeps the place where it comes to rest after the put-down below well clear of the
	# masking unit. A toss from under that has no room.
	var front: float = ComponentRegistry.world_aabb(&"pinsetter.assembly").end.z
	head.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0.1, 0.07, front + 4.0)))
	assert_true(await wait_until(func() -> bool: return head.is_still(), 6.0, "rest"), "the pin lies still")
	assert_eq(deck.standing_mask(), full_mask & ~1)
	var lying: Vector3 = head.global_transform * head.center_of_mass
	# Standing over it: the floor is out of arm's reach, the dot says crouch.
	await _stand_facing(lying, 0.45)
	assert_eq(_hovered_collider(), head, "the pin is under the dot")
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_OUT_OF_REACH)
	assert_string_contains(hud.prompt_label.text, "crouch")
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	await _look_at(lying)
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_GRAB)
	assert_string_contains(hud.prompt_label.text, "Grab pin")
	await _press(&"interact")
	assert_true(_hand().is_holding(), _interaction().last_blocked_reason)
	assert_eq(_hand().held, head)
	assert_eq(head.state, Pin.State.HELD)
	assert_false(head.is_free(), "a held pin is neither free nor carried")
	assert_eq(head.spot, 0, "no longer a spot's pin")
	assert_eq(deck.pins.size(), 22, "still the machine's 22 pins")
	assert_eq(deck.standing_mask(), full_mask & ~1, "the held pin does not count")
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_HOLDING)
	assert_string_contains(hud.prompt_label.text, "Put down pin")
	Input.action_release(&"crouch")
	await wait_physics_frames(40)
	# It follows the view, about half a metre in front of the eye, and the hands show.
	var eye: Vector3 = _player().eye.global_position
	var pin_mid: Vector3 = head.global_position + head.global_basis.y * Pin.HEIGHT_M * 0.5
	assert_between(eye.distance_to(pin_mid), HandGrab.MIN_HOLD_M - 0.01, 0.6, "held in front of the eye")
	assert_true(_player().hands.visible, "gloved hands in view")
	_player().set_look(_player().yaw + 0.6, 0.0)
	await wait_physics_frames(30)
	var turned: Vector3 = _player().eye.global_transform.affine_inverse() * (head.global_position + head.global_basis.y * Pin.HEIGHT_M * 0.5)
	assert_lt(turned.z, -0.1, "the pin stayed in front of the turned view")
	# E puts it down: a free pin again, no spot (deadwood), resting on the lane.
	await _press(&"interact")
	assert_false(_hand().is_holding())
	assert_eq(head.state, Pin.State.DECK)
	assert_true(await wait_until(func() -> bool: return head.is_still(), 6.0, "rest"), "the pin came to rest")
	assert_gt(head.global_position.y, -0.1, "on the lane, not through it")
	assert_eq(deck.standing_mask(), full_mask & ~1)
	# Grab it again and toss it: it flies forward, away from the player.
	await _stand_facing(head.global_transform * head.center_of_mass, 0.45)
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	await _look_at(head.global_transform * head.center_of_mass)
	await _press(&"interact")
	assert_true(_hand().is_holding())
	Input.action_release(&"crouch")
	await wait_physics_frames(40)
	_player().set_look(_player().yaw, 0.0)
	await wait_physics_frames(20)
	var before: Vector3 = head.global_transform * head.center_of_mass
	var forward: Vector3 = -_player().eye.global_basis.z
	await _press(&"toss")
	assert_false(_hand().is_holding(), "the toss let go")
	await wait_physics_frames(24)
	var moved: Vector3 = head.global_transform * head.center_of_mass - before
	assert_gt(moved.dot(Vector3(forward.x, 0.0, forward.z).normalized()), 0.2, "thrown forward (%s)" % moved)
	assert_eq(deck.pins.size(), 22)


## A thin wall off the reticle catches just the end of the pin. Shorten the
## reach, recheck before release and leave collision to Jolt after the throw.
func test_pin_toss_checks_the_whole_pin_even_between_aim_updates() -> void:
	var player := _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await _stand_facing(Vector3(0, 0.1, -10), 0.6)
	player.set_look(0.0, 0.0)
	await wait_physics_frames(20)
	var hand := _hand()
	var pin := center.lane.deck.reserve_shark_pins(1)[0]
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	center.lane.deck.release_shark_pins()
	await wait_physics_frames(30)
	var eye := player.eye.global_position
	var wall := StaticBody3D.new()
	wall.collision_layer = PhysicsLayers.PIN_CONTACT
	wall.collision_mask = PhysicsLayers.PINS
	var collider := CollisionShape3D.new()
	var guard := BoxShape3D.new()
	guard.size = Vector3(0.15, 1.0, 0.01)
	collider.shape = guard
	wall.add_child(collider)
	center.add_child(wall)
	wall.global_position = eye + Vector3(-0.14, 0.0, -0.035)
	await wait_physics_frames(2)
	assert_false(hand.toss(), "insufficient room even at the eye")
	assert_eq(hand.held, pin)
	assert_string_contains(hand.last_refusal, "clear")
	wall.global_position.z = eye.z - 0.31
	await wait_physics_frames(30)
	var middle := Vector3.UP * Pin.HEIGHT_M * 0.5
	assert_gt((pin.global_transform * middle).z, wall.global_position.z)
	assert_true(hand.toss(), hand.last_refusal)
	var touched := false
	for tick: int in 10:
		await get_tree().physics_frame
		# The guard can already be touching the dynamic pin at release.
		touched = touched or pin.get_colliding_bodies().has(wall)
	assert_true(touched, "the released hull struck the offset guard")
	assert_true(pin.is_free())
	assert_false(pin.freeze)


## A pin held through a lane restart: PinDeck re-racks all 22 (none stays HELD), the hand is empty,
## and the next delivery is scored on a full rack.
func test_a_held_pin_through_a_lane_restart() -> void:
	var deck: PinDeck = center.lane.deck
	var lane: LaneController = center.lane.controller
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var head: Pin = _pin_on_spot(deck, 1)
	var front: float = ComponentRegistry.world_aabb(&"pinsetter.assembly").end.z
	head.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0.1, 0.07, front + 1.5)))
	assert_true(await wait_until(func() -> bool: return head.is_still(), 6.0, "rest"))
	await _stand_facing(head.global_transform * head.center_of_mass, 0.45)
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	await _look_at(head.global_transform * head.center_of_mass)
	await _press(&"interact")
	assert_true(_hand().is_holding())
	Input.action_release(&"crouch")
	lane.start_lane(11, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(10)
	assert_false(_hand().is_holding(), "the restart emptied the hand")
	for pin: Pin in deck.pins:
		assert_ne(pin.state, Pin.State.HELD, "no pin stays held")
	assert_eq(deck.pins.size(), 22)
	assert_true(await wait_until(func() -> bool: return deck.standing_mask() == 1023, 6.0, "rack"), "a full rack")
	await wait_physics_frames(60)
	assert_eq(deck.standing_mask(), 1023, "the held pin did not come back to knock the rack")
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(10)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(await wait_until(func() -> bool: return center.lane.ball_return.on_rack, MAX_S, "ball"))
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "scored"), "the next delivery is scored")


## A ball the bowler left on the approach: the mechanic takes it (crouched), holds it past the ball
## return's out-of-play time (it is not taken from the hand), tosses it with the toss trigger (the
## headless run has no captured mouse, and a click on a free mouse never tosses: it captures the
## mouse); it lands with its collision layers back, the ball return puts it on the rack (the
## out-of-play rule: a tossed ball is thrown away, not put down), and it bowls and scores.
func test_grab_and_toss_a_loose_ball() -> void:
	var ball_return: BallReturn = center.lane.ball_return
	var ball: BowlingBall = center.lane.ball
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, MAX_S, "ball"))
	var layer: int = ball.collision_layer
	var mask: int = ball.collision_mask
	# Test start: the ball was set down on the approach, off the rack.
	ball_return.take()
	ball.global_position = Vector3(-0.9, 0.3, 3.0)
	ball.freeze = false
	assert_true(await wait_until(func() -> bool: return ball.linear_velocity.length() < 0.02, 6.0, "rest"), "the ball lies still")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var at: Vector3 = ball.global_position
	await _stand_facing(at, 0.6)
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	await _look_at(at)
	assert_eq(_hovered_collider(), ball)
	await _press(&"interact")
	assert_true(_hand().is_holding(), _interaction().last_blocked_reason)
	assert_eq(_hand().held_kind, HandGrab.KIND_BALL)
	assert_false(ball.freeze)
	assert_ne(ball.collision_mask & PhysicsLayers.WORLD, 0)
	assert_ne(ball.collision_mask & PhysicsLayers.BALL, 0)
	Input.action_release(&"crouch")
	await wait_seconds(BallReturn.OUT_OF_PLAY_S + 1.0)
	assert_true(_hand().is_holding(), "the ball return does not take a held ball")
	assert_false(ball_return.on_rack)
	# Toward the aisle guard beside the approach (down the oiled lane a slow ball rolls a long way).
	_player().set_look(PI / 2.0, 0.0)
	await wait_physics_frames(20)
	var trigger: InputEventJoypadMotion = InputEventJoypadMotion.new()
	trigger.axis = JOY_AXIS_TRIGGER_RIGHT
	trigger.axis_value = 1.0
	Input.parse_input_event(trigger)
	await wait_process_frames(2)
	var release: InputEventJoypadMotion = InputEventJoypadMotion.new()
	release.axis = JOY_AXIS_TRIGGER_RIGHT
	release.axis_value = 0.0
	Input.parse_input_event(release)
	await wait_process_frames(2)
	assert_false(_hand().is_holding(), "the trigger tossed the ball")
	assert_eq(ball.collision_layer, layer, "its collision layer is back")
	assert_eq(ball.collision_mask, mask)
	assert_false(ball.freeze)
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, MAX_S, "rack"), "the ball return put it on the rack (ball at %s, v %s)" % [ball.global_position, ball.linear_velocity])
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(10)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "scored"), "the ball bowls and scores")


## The click that captures the mouse still works when the hand is empty: toss does nothing then.
func test_toss_with_an_empty_hand_does_nothing() -> void:
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_false(_hand().toss())
	await _press(&"toss")
	assert_false(_hand().is_holding())


## A tool from the workbench: E picks it up (it becomes the current tool and rides in the hand), E
## puts it down (bare hands), changing the tool puts it back on the bench.
func test_pick_up_and_put_down_a_tool() -> void:
	var interaction: InteractionSystem = _interaction()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var meter: Node3D = ComponentRegistry.prop_node(&"tool_multimeter")
	assert_not_null(meter)
	var home: Vector3 = meter.global_position
	var box: AABB = ServiceAisle.prop_aabb(&"tool_multimeter")
	await _stand_facing(box.get_center(), 0.8)
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_TOOL, "the multimeter is under the dot")
	assert_string_contains(_hud().prompt_label.text, "Pick up")
	await _press(&"interact")
	assert_eq(interaction.current_tool, InteractionSystem.tool_of_prop(&"tool_multimeter"), "picking it up is still choosing the tool")
	assert_true(_hand().is_holding())
	assert_eq(_hand().held_kind, HandGrab.KIND_TOOL)
	await wait_physics_frames(20)
	assert_lt(_player().eye.global_position.distance_to(meter.global_position), 0.8, "the meter is in the hand")
	# Put down: on the bench below the hand (the view on the bench), bare hands.
	await _look_at(home)
	await wait_physics_frames(20)
	await _press(&"interact")
	assert_false(_hand().is_holding())
	assert_eq(interaction.current_tool, InteractionSystem.NO_TOOL, "put down: bare hands")
	assert_lt(meter.global_position.distance_to(home), 0.4, "set down on the bench")
	assert_almost_eq(meter.global_position.y, home.y, 0.05, "resting on the bench top")
	# Picked up again, then the tool is changed with its key: it goes back where it was taken.
	await _stand_facing(ServiceAisle.prop_aabb(&"tool_multimeter").get_center(), 0.8)
	var taken_from: Vector3 = meter.global_position
	await _press(&"interact")
	assert_true(_hand().is_holding())
	await wait_physics_frames(10)
	await _press(&"tool_next")
	assert_ne(interaction.current_tool, InteractionSystem.tool_of_prop(&"tool_multimeter"))
	assert_false(_hand().is_holding(), "another tool: the meter left the hand")
	assert_almost_eq(meter.global_position.distance_to(taken_from), 0.0, 0.01, "back where it was taken from")


## J1 cleared by hand: the stuck object is the core's to release. Refused while the machine is not
## isolated (it stays wedged, the reason shows); after the rear stop switch it comes out into the
## hand as a loose object (never one of the 22 pins), the obstruction is none, TS1 opens; the
## machine restarts and verifies.
func test_j1_stuck_pin_cleared_by_hand() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var deck: PinDeck = center.lane.deck
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	await _stop_with_j1()
	assert_true(await wait_until(view.ts1.is_made, 1.0))
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var stuck: Node3D = view.stuck_object(SHAFT)
	assert_not_null(stuck, "the J1 stuck object is shown at the swing shaft")
	var target: Vector3 = _stuck_center(stuck)

	# Beside the table, crouched: the stuck pin is under the dot and within arm's reach.
	await _crouch_at_table_side(target)
	var hit: Dictionary = interaction.hovered_hit
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK, "the stuck pin is under the dot (%s)" % hit.get("collider"))
	assert_lte(interaction.hit_distance(hit), InteractionSystem.HAND_REACH_M, "within arm's reach")
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_GRAB)
	assert_string_contains(hud.prompt_label.text, "stuck pin")
	assert_true(hud.safety_warning.visible, "in the machine's envelope, not isolated: the stop-first warning")
	assert_string_contains(hud.safety_warning.text, "6-3", "the warning cites the manual's page")
	assert_string_contains(hud.safety_warning.tooltip_text, str(MechanicUiText.stop_first_step().get("description", "")))
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "the core refused while the machine is not isolated")
	assert_eq(interaction.last_result.reason_id, &"not_isolated")
	assert_eq(interaction.last_result.interaction, &"clear_obstruction", "the grab is the clear_obstruction interaction")
	assert_false(_hand().is_holding(), "nothing came out")
	assert_eq(view.stuck_object(SHAFT), stuck, "the pin stays wedged")
	assert_eq(lane.physical_field(SHAFT, &"obstruction"), "pin")
	await wait_process_frames(2)
	assert_true(hud.reason_label.visible, "the core's reason shows under the dot")
	assert_eq(hud.reason_label.text, interaction.last_blocked_reason)

	# The rear mechanic's stop switch, from the walkway (picked with the dot, operated by the menu).
	await _stand_up()
	var switch_box: AABB = ComponentRegistry.world_aabb(OperatorControls.MECHANIC_STOP)
	await _stand_facing(switch_box.get_center(), 0.5, true)
	assert_eq(interaction.hovered_hit.get("component_id", &""), OperatorControls.MECHANIC_STOP)
	await _press(&"interact")
	assert_eq(interaction.selected_id, OperatorControls.MECHANIC_STOP)
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(lane.is_isolated(), "isolated by the rear stop switch")

	# Back beside the table: the grab now pulls the pin out.
	await _crouch_at_table_side(target)
	assert_false(hud.safety_warning.visible, "isolated: no warning")
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_STUCK)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_true(_hand().is_holding(), "the stuck pin is in the hand")
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE)
	assert_null(view.stuck_object(SHAFT), "nothing is wedged at the swing shaft any more")
	assert_eq(lane.physical_field(SHAFT, &"obstruction"), "none")
	var debris: RigidBody3D = _hand().held as RigidBody3D
	assert_not_null(debris)
	assert_false(debris is Pin, "a loose object, not one of the 22")
	for pin: Pin in deck.pins:
		assert_ne(pin as Node, debris as Node, "not in PinDeck's pins")
	assert_eq(deck.pins.size(), 22)
	assert_true(await wait_until(func() -> bool: return lane.reported_switch(TS1) == "open", 3.0, "TS1 open"), "TS1 reported open")
	# Put it down: it falls and rests on a WORLD surface (out of the machine's way).
	await _press(&"interact")
	assert_false(_hand().is_holding())
	assert_eq(debris.collision_layer, PhysicsLayers.LOOSE)
	assert_almost_eq(debris.mass, Pin.MASS_KG, 0.0001)
	assert_true(debris.continuous_cd)
	assert_true(debris.collision_mask & PhysicsLayers.PIN_CONTACT != 0)
	var shapes := debris.find_children("*", "CollisionShape3D", true, false)
	assert_false(shapes.is_empty())
	for shape: CollisionShape3D in shapes:
		assert_true(shape.shape is ConvexPolygonShape3D, "loose repair pin uses the pin hull")
	assert_true(await wait_until(func() -> bool: return debris.sleeping or debris.linear_velocity.length() < 0.02, 6.0, "rest"), "the loose pin came to rest")
	assert_gt(debris.global_position.y, -1.0, "it did not fall through the floor")
	# Restart: rear switch on, STOP/RUN to RUN (from the aisle, the operator controls' pointing range).
	await _stand_facing(switch_box.get_center(), 0.5, true)
	await _press(&"interact")
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(center.controls.mechanic_stop_switch_on())
	await _operate_stop_run_then_set()
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")


## A live J1 on the other pair, viewed from the boards. Measure the actual
## mesh. A grab handle protruding through the tray on its own is insufficient.
func test_j1_pin_hangs_below_the_tray_and_can_be_pulled_from_the_deck() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 471), "")
	var lane := center.lane.controller
	var rig := lane.machine_view(4)
	lane.machine_input(4, MachineProbabilities.EVENT, {
		"opportunity": "configure", "number": 4, "seed": 471, "rates": {"J1": 1.0}})
	assert_eq(center.lane.request_set(4), "")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(4) == "J1", 10.0))
	assert_true(await wait_until(rig.ts1.is_made, 1.0))
	var stuck := rig.stuck_object(SHAFT)
	assert_not_null(stuck)
	if stuck == null:
		return
	var shaft := rig._rig_node(SHAFT)
	var tray_y := rig.bounds_of(&"table.rack").position.y
	var low := Vector3(0.0, INF, 0.0)
	var nearest := INF
	for mesh: MeshInstance3D in stuck.find_children("*", "MeshInstance3D", true, false):
		assert_true(mesh.is_visible_in_tree())
		for vertex: Vector3 in mesh.mesh.get_faces():
			var point := mesh.to_global(vertex)
			var local := shaft.to_local(point)
			nearest = minf(nearest, Vector2(local.y, local.z).length())
			if point.y < low.y:
				low = point
	assert_almost_eq(nearest, 0.012, 0.001, "the base rests against the rear shaft")
	assert_lt(low.y, tray_y - 0.06, "the pin head is visible below the tray")
	var player := _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	Input.action_press(&"crouch")
	await wait_physics_frames(40)
	assert_eq(player.toggle_crawl(), "")
	Input.action_release(&"crouch")
	player.global_position = rig.deck.spots[7].origin + Vector3(0.03, 0.01, 0.55)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(50)
	assert_true(player.is_prone())
	await _look_at(low + Vector3.UP * 0.03)
	var hit := _interaction().pick_from_camera()
	assert_eq(hit.get("component_id"), rig.part_id(SHAFT), str(hit))
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK)
	assert_lte(_interaction().hit_distance(hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_null(rig.stuck_object(SHAFT), _interaction().last_blocked_reason)
	assert_true(_hand().holding_pin())
	assert_eq(lane.completed_steps(4).size(), 1)


## Every J1 cause is in reach of the hands from the ramp beside the table: each stuck object the
## manual names (pin, broken part, tool; the J1 variants) is under the dot within arm's reach, and
## the TS1 switch and jam mechanism are selectable by sight within it. A geometry check:
## the same placement as a live J1 is used for each object.
func test_every_j1_cause_is_within_hand_reach_beside_the_table() -> void:
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	for kind: String in ["pin", "broken_part", "tool"]:
		view._show_stuck_object(kind)
		var stuck := view.stuck_object(SHAFT)
		await wait_physics_frames(2)
		await _crouch_at_table_side(_stuck_center(stuck))
		var hit: Dictionary = interaction.hovered_hit
		assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK, "%s: under the dot (%s)" % [kind, hit.get("collider")])
		assert_lte(interaction.hit_distance(hit), InteractionSystem.HAND_REACH_M, "%s: within arm's reach" % kind)
		gut.p("stuck %s: %.2f m from the eye" % [kind, interaction.hit_distance(hit)])
		await _stand_up()
	view.remove_stuck_object(SHAFT)
	await wait_physics_frames(2)
	# wiring.switch_ts1 is not here: its mesh in pinsetter.glb has no collider, so it cannot be picked
	# by sight from anywhere (Track 2 asset; reported).
	for id: StringName in [&"table.switch_ts1", &"table.ts1_mechanism"]:
		var found: float = INF
		for crouched: bool in [true, false]:
			var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
			_player().global_position = aisle.table_side_spot() + Vector3.UP * 0.02
			if crouched:
				Input.action_press(&"crouch")
			await wait_physics_frames(60)
			var eye: Vector3 = _player().eye.global_position
			var box: AABB = ComponentRegistry.world_aabb(id)
			for i: int in 5:
				for j: int in 3:
					for k: int in 3:
						var point: Vector3 = box.position + box.size * Vector3((float(i) + 0.5) / 5.0, (float(j) + 0.5) / 3.0, (float(k) + 0.5) / 3.0)
						var pick: Dictionary = interaction.pick(eye, point - eye)
						if pick.get("component_id", &"") == id:
							found = minf(found, interaction.hit_distance(pick))
			await _stand_up()
			if found <= InteractionSystem.HAND_REACH_M:
				break
		assert_lte(found, InteractionSystem.HAND_REACH_M, "%s is selectable by sight within arm's reach beside the table" % id)
		gut.p("%s: %.2f m from the eye" % [id, found])


# --- Helpers ------------------------------------------------------------------------------------

func _stop_with_j1() -> void:
	var lane: LaneController = center.lane.controller
	# Start with an outside delivery so a real pin at the ball door
	# cannot trip a different fault before we insert the J1 obstruction.
	center.lane.bowler.set_stance(-0.45, 4.4)
	center.lane.bowler.set_aim(-4.0)
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "the first delivery was scored")
	assert_true(await wait_until(func() -> bool: return ready_count >= 1 and center.lane.ball_return.on_rack, MAX_S, "cycle"), "the pinsetter cycle finished")
	center.lane.bowler.set_stance(0.0, Bowler.START_DEFAULT_M)
	center.lane.bowler.set_aim(0.0)
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "J1 stopped the machine")


func _pin_on_spot(deck: PinDeck, spot: int) -> Pin:
	for pin: Pin in deck.pins:
		if pin.spot == spot and pin.state == Pin.State.DECK:
			return pin
	return null


func _hovered_collider() -> Node:
	return _interaction().hovered_hit.get("collider") as Node


func _stuck_center(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


## Puts the mechanic (test start) `distance` from `target` horizontally, on the side toward the
## approach (or the walkway's side when `from_behind`), on the floor, and turns the view onto it.
func _stand_facing(target: Vector3, distance: float, from_behind: bool = false) -> void:
	var player: PlayerController = _player()
	var side: float = -1.0 if from_behind else 1.0
	var feet: Vector3 = Vector3(target.x, target.y + 0.5, target.z + side * distance)
	var floor_hit: Dictionary = _floor_below(feet)
	if not floor_hit.is_empty():
		feet.y = (floor_hit["position"] as Vector3).y
	player.global_position = feet + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	await _look_at(target)


func _floor_below(from: Vector3) -> Dictionary:
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	return center.get_world_3d().direct_space_state.intersect_ray(query)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


## The ramp's spot beside the table (ServiceAisle.table_side_spot), crouched with the crouch action,
## the view on `target`.
func _crouch_at_table_side(target: Vector3) -> void:
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	player.global_position = aisle.table_side_spot() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	assert_true(player.is_crouched(), "crouched beside the table")
	await _look_at(target)


func _stand_up() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(30)


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## The player switches to RUN from the aisle, then presses SET. The front
## switch is put under the dot (the view turns), E selects it, and it is operated with
## perform_by_player (operator controls: pointing range). Positions are only set at the step's
## start, one aisle spot after another until the switch is under the dot.
func _operate_stop_run_then_set() -> void:
	var interaction: InteractionSystem = _interaction()
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var picked: bool = false
	var z: float = aisle.ramp_start_z + 1.0
	while z > aisle.ramp_end_z and not picked:
		player.global_position = Vector3(x, aisle.floor_height_at(z) + 0.02, z)
		player.velocity = Vector3.ZERO
		await wait_physics_frames(10)
		var aim: Vector3 = MechanicAim.aim_point(interaction, player.eye.global_position, OperatorControls.STOP_RUN)
		if aim != Vector3.INF:
			await _look_at(aim)
			await _press(&"interact")
			picked = interaction.selected_id == OperatorControls.STOP_RUN
		z -= 0.5
	assert_true(picked, "STOP/RUN put under the dot from the aisle and selected with E")
	if center.controls.stop_run_at_run():
		assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_ne(center.lane.controller.machine_state(), &"running")
	assert_true(center.lane.view.driver.paused)
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")


## The Nexgen box's front cover (NexgenCover, gameplay_assumption): with it on, the CPU PCB behind
## it is not under the dot; E takes it off into both hands (no core state changes); while carried
## the mechanic does not lie down to crawl. A cover on the catwalk prevents a return to bowling.
## A lane reset puts a loose cover back on the box.
func test_the_nexgen_front_cover_comes_off_by_hand() -> void:
	var player: PlayerController = _player()
	var interaction: InteractionSystem = _interaction()
	var hand: HandGrab = _hand()
	var cover: NexgenCover = NexgenCover.find(get_tree())
	assert_not_null(cover, "the cover is installed")
	assert_true(cover.is_mounted())
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var box: AABB = cover.mount_aabb()
	# The procedure reach test climbs here via the aisle ladder.
	var deck: ServiceAisle.Catwalk = CenterBuilding.find(get_tree()).aisle.catwalk
	player.global_position = Vector3(deck.ladder_x + deck.LANDING_INSET, deck.DECK_Y + 0.02, deck.ladder_z)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(25)
	Input.action_press(Config.TOGGLE_SIDEWAYS)
	await wait_physics_frames(2)
	Input.action_release(Config.TOGGLE_SIDEWAYS)
	player.set_look(-PI / 2, 0.0)
	Input.action_press(&"move_forward")
	for i: int in 250:
		await get_tree().physics_frame
		if player.global_position.x >= box.get_center().x + 0.05 - 0.065:
			break
	Input.action_release(&"move_forward")
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	assert_almost_eq(player.global_position.y, ServiceAisle.Catwalk.DECK_Y, 0.015, "standing surface at the control boxes")
	assert_eq(MechanicAim.pick_distance(interaction, player.eye.global_position, &"nexgen.cpu_pcb"), INF, "the CPU PCB is behind the cover")
	await _look_at(box.get_center())
	assert_eq(HandGrab.kind_of(interaction.pick_from_camera()), HandGrab.KIND_CARRY, "the dot is on the cover")
	await _press(&"interact")
	assert_eq(hand.held_kind, HandGrab.KIND_CARRY, "the cover in both hands (%s / %s)" % [hand.last_refusal, interaction.last_blocked_reason])
	assert_lt(MechanicAim.pick_distance(interaction, player.eye.global_position, &"nexgen.cpu_pcb"), InteractionSystem.HAND_REACH_M, "the CPU PCB is in reach with the cover off")
	assert_ne(player.toggle_crawl(), "", "no lying down while carrying the cover")
	assert_false(player.is_prone())
	player.set_look(PI / 2.0, -0.6)
	await wait_physics_frames(5)
	await _press(&"interact")
	assert_eq(cover.place, NexgenCover.Place.LOOSE, "laid on the catwalk (%s)" % hand.last_refusal)
	assert_false(hand.is_holding())
	# Back on the approach (test start) with the cover on the deck: no bowling.
	Input.action_release(&"crouch")
	player.global_position = player.bowler_spot() + Vector3.UP * 0.02
	await wait_physics_frames(10)
	assert_string_contains(player.set_role(PlayerController.ROLE_BOWLER), "Nexgen front cover")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC)
	# A new lane (LaneController.start_lane, EventBus.lane_reset) puts it back on the box.
	center.lane.controller.start_lane(Config.rng_seed, Config.game_mode)
	await wait_physics_frames(2)
	assert_true(cover.is_mounted(), "a lane reset remounts the cover")
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
