extends GutTest
## EL (GS-TS-47-902739-000 p.6-12: "Pin count switch closed continuously"; Table 6-1 p.6-5:
## "Pin Count Switch Shorted for 5 Seconds") on the real main scene, with the core's clock driven by the game clock
## from the physics steps (LaneController). The core decides every state; the scene shows it (SharkDrive) and the hands
## act on it:
## - in normal running each pin passing the shark is one momentary pin_count_pulsed (never a held
##   switch), the fin flips for the right-hand pins and the solenoid linkage follows the fin by the
##   pivot record's rule (travel = stroke * fin angle / flip angle);
## - item 1, pin jam at the shark pin guides (both variants): jammed pins shown at the guides, the
##   linkage held (no travel) exactly while the core's shark_jam keeps the switch closed; EL after
##   5 s; the jammed pins refused while running, grabbed out after STOP/RUN to STOP; the switch
##   opens; verify on the restart and recover;
## - items 2-4 (stuck switch, wiring, CPU): nothing at the guides and the linkage free.
## The scene never sends switch_changed for the pin count switch.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const SWITCH: StringName = &"shark.pin_count_switch"
const GUIDE: StringName = &"shark.pin_guide"
const LINKAGE: StringName = &"shark.solenoid_linkage"
## On the distributor inside the stopped machine (x, z), as test_procedure_reach's INSIDE_SPOTS.
const INSIDE_SPOT: Vector2 = Vector2(0.15, -19.15)

var center: BowlingCenter = null
var pulses: int = 0


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	pulses = 0
	EventBus.pin_count_pulsed.connect(_on_pulse)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"crouch"]:
		Input.action_release(action)
	EventBus.pin_count_pulsed.disconnect(_on_pulse)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_pulse() -> void:
	pulses += 1


## A ball's pins go round: each passing pin pulses the switch once; the fin flips for the pins sent
## right and the linkage follows it frame by frame; EL never fires.
func test_each_pin_pulses_and_the_linkage_follows_the_fin() -> void:
	var lane: LaneController = center.lane.controller
	var shark: SharkDrive = center.lane.view.shark
	var stroke: float = float((ComponentRegistry.pivot_of(LINKAGE).get("keyed_from", {}) as Dictionary).get("stroke_m", 0.012))
	assert_true(center.lane.bowler.throw_ball(0.7))
	var most_travel: float = 0.0
	var worst_mismatch: float = 0.0
	var start: int = Time.get_ticks_msec()
	# Sampled every frame until the pinsetter cycle is over (the swept pins all went round).
	while Time.get_ticks_msec() - start < 40000 and not (Time.get_ticks_msec() - start > 3000 and shark.pins_passed > 0 and center.lane.cycle.is_ready() and center.lane.ball_return.on_rack and center.lane.deck.pins_on_path() == 0):
		await wait_physics_frames(1)
		var expected: float = stroke * clampf(shark.fin_angle_deg() / 24.0, 0.0, 1.0)
		worst_mismatch = maxf(worst_mismatch, absf(shark.linkage_travel_m() - expected))
		most_travel = maxf(most_travel, shark.linkage_travel_m())
	assert_gte(shark.pins_passed, 5, "the swept pins passed the shark (%d)" % shark.pins_passed)
	assert_eq(pulses, shark.pins_passed, "one pin count pulse per pin")
	assert_gte(shark.flips, 2, "the fin flipped for the right-hand pins (%d)" % shark.flips)
	assert_almost_eq(most_travel, stroke, 0.0015, "the linkage made its stroke with the fin")
	assert_lt(worst_mismatch, 0.0005, "the linkage follows the fin's angle every frame")
	assert_false(shark.linkage_held())
	await wait_seconds(6.0)
	assert_eq(lane.displayed_code(), "", "pulses never hold the switch: no EL")
	assert_eq(lane.reported_switch(SWITCH), "", "the scene never reports the pin count switch")


## Item 1, jammed pins at the pin guides: shown, linkage held, EL after 5 s; cleared by hand.
func test_el_pin_jam_at_shark_guides_cleared_by_hand() -> void:
	await _jam_cleared_by_hand("pin_jam_at_shark_guides", GUIDE)


## Item 1, the pins holding the solenoid linkage (Kyle, field_experience): same, owned by the link.
func test_el_pins_holding_the_solenoid_linkage_cleared_by_hand() -> void:
	await _jam_cleared_by_hand("pins_hold_solenoid_linkage", LINKAGE)


## Items 2-4: the switch reads closed with nothing at the guides; the linkage is not held.
func test_other_el_causes_show_nothing_at_the_guides() -> void:
	for variant: String in ["pin_count_switch_stuck_closed", "pin_count_wiring_shorted", "cpu_pcb_defective"]:
		await _fresh_lane()
		var lane: LaneController = center.lane.controller
		var view: PinsetterView = center.lane.view
		await _force_on_ball("EL", variant)
		assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EL", 12.0, "EL"), "%s: EL" % variant)
		assert_null(view.stuck_object(GUIDE), "%s: no pins at the guides" % variant)
		assert_null(view.stuck_object(LINKAGE), "%s: no pins at the link" % variant)
		assert_false(view.shark.linkage_held(), "%s: the linkage is free" % variant)


func _jam_cleared_by_hand(variant: String, owner_id: StringName) -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	await _force_on_ball("EL", variant)
	assert_eq(lane.sensor_reading(SWITCH), "closed", "the jam holds the pin count switch closed")
	assert_true(view.shark.linkage_held(), "the linkage is held while the switch reads closed")
	assert_almost_eq(view.shark.linkage_travel_m(), 0.0, 0.0001, "held: no travel")
	var stuck: Node3D = view.stuck_object(owner_id)
	assert_not_null(stuck, "the jammed pins are shown")
	var guide: AABB = ComponentRegistry.world_aabb(GUIDE)
	var at: Vector3 = _center_of(stuck)
	assert_lt(at.distance_to(at.clamp(guide.position, guide.end)), 0.15, "at the pin guides")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EL", 7.0, "EL"), "EL after the switch is held 5 s")
	assert_eq(lane.reported_switch(SWITCH), "")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _crouch_inside(INSIDE_SPOT, at)
	await _aim_at_stuck(stuck)
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_STUCK, "the jammed pins are under the dot (%s %s)" % [interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("component_id")])
	if HandGrab.kind_of(interaction.hovered_hit) != HandGrab.KIND_STUCK:
		return
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while the machine is not isolated")
	assert_eq(interaction.last_result.component_id, owner_id)
	assert_not_null(view.stuck_object(owner_id), "the pins stay")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE, "the jammed pins in the hand")
	assert_null(view.stuck_object(owner_id))
	assert_eq(lane.sensor_reading(SWITCH), "open", "the switch opens with the pins out")
	assert_false(view.shark.linkage_held(), "the linkage is free")
	_player().set_look(PI / 2.0, -0.7)
	await wait_physics_frames(3)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down (%s)" % _hand().last_refusal)
	Input.action_release(&"crouch")
	await wait_physics_frames(20)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	await wait_seconds(6.0)
	assert_eq(lane.displayed_code(), "", "no EL again")


# --- Helpers ---------------------------------------------------------------------------------------

func _fresh_lane() -> void:
	ComponentRegistry.clear()
	if center != null:
		center.queue_free()
	await wait_physics_frames(2)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


## The fault forced for the next ball (the core applies it when the ball is detected), then a ball.
func _force_on_ball(code: String, variant: String) -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_variant(code, variant), "%s %s forced: %s" % [code, variant, lane.sim.faults.last_error])
	assert_true(center.lane.bowler.throw_ball(0.7), "a ball thrown")
	assert_true(await wait_until(func() -> bool: return lane.sim.faults.active_codes().has(code), 20.0, "applied"), "%s %s applied on the ball" % [code, variant])


func _crouch_inside(spot: Vector2, target: Vector3) -> void:
	var player: PlayerController = _player()
	var from: Vector3 = Vector3(spot.x, 2.6, spot.y)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(floor_hit.is_empty(), "a floor inside the machine at %s" % spot)
	assert_lt((floor_hit["position"] as Vector3).y, ComponentRegistry.world_aabb(&"pinsetter.assembly").end.y, "inside the frame")
	player.global_position = (floor_hit["position"] as Vector3) + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _look_at(target)


func _aim_at_stuck(stuck: Node3D) -> void:
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	var interaction: InteractionSystem = _interaction()
	# The guide can obscure the middle of a jam. Look for an exposed part at arm's reach.
	for height: float in [0.0, 0.3, -0.3, 0.45, -0.45]:
		for step: int in 9:
			var along: float = (float(step) / 8.0 - 0.5) * 0.9
			var point: Vector3 = box.get_center() + box.size * Vector3(along, height, 0.0)
			var eye: Vector3 = _player().eye.global_position
			if HandGrab.kind_of(interaction.pick(eye, point - eye, InteractionSystem.HAND_REACH_M)) == HandGrab.KIND_STUCK:
				await _look_at(point)
				if HandGrab.kind_of(interaction.hovered_hit) == HandGrab.KIND_STUCK:
					return


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _center_of(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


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
