extends GutTest
## HighlightService (SPEC section 15): roles and their precedence, group ids, red refused unless
## the diagnostic engine confirmed the cause, red shown after the inspect that confirms J1
## foreign_object and cleared when the repair is verified, overlays restored exactly on clear.

var lane: BowlingLane = null
var controls: OperatorControls
var holder: Node3D = null
var services: Dictionary = {}
var changes: Array = []


func before_each() -> void:
	controls = OperatorControls.new()
	add_child_autofree(controls)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	changes = []
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	EventBus.highlight_changed.connect(_on_highlight_changed)
	await wait_physics_frames(2)


func after_each() -> void:
	EventBus.highlight_changed.disconnect(_on_highlight_changed)
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_highlight_changed(component_id: StringName, role: StringName) -> void:
	changes.append([String(component_id), String(role)])


func _highlight() -> HighlightService:
	return services["highlight"]


func _interaction() -> InteractionSystem:
	return services["interaction"]


func test_service_is_found_by_group() -> void:
	assert_eq(HighlightService.find(get_tree()), _highlight())
	assert_true(_highlight().is_in_group("highlight_service"))


func test_roles_colours_and_precedence() -> void:
	var service: HighlightService = _highlight()
	var id: StringName = &"table.switch_ts1"
	var meshes: Array[MeshInstance3D] = ComponentRegistry.meshes_of(id)
	assert_gt(meshes.size(), 0, "the switch has meshes")
	assert_eq(service.apply(PackedStringArray([String(id)]), HighlightService.ROLE_SUSPECTED, &"assistant"), "")
	assert_eq(service.role_of(id), HighlightService.ROLE_SUSPECTED)
	assert_eq(meshes[0].material_overlay, service.material_for(HighlightService.ROLE_SUSPECTED))
	assert_true(changes.has([String(id), "suspected"]), "highlight_changed emitted")
	# The selection outranks a suspect; the suspect shows again when the selection goes.
	assert_eq(service.apply(PackedStringArray([String(id)]), HighlightService.ROLE_SELECTED, &"selection"), "")
	assert_eq(service.role_of(id), HighlightService.ROLE_SELECTED)
	service.clear(&"selection")
	assert_eq(service.role_of(id), HighlightService.ROLE_SUSPECTED)
	# Blue and green for the repair step and verified parts.
	assert_eq(service.apply(PackedStringArray(["table.ts1_actuator_arm"]), HighlightService.ROLE_REPAIR_STEP, &"repair"), "")
	assert_eq(service.role_of(&"table.ts1_actuator_arm"), HighlightService.ROLE_REPAIR_STEP)
	assert_eq(service.apply(PackedStringArray(["table.ts1_actuator_arm"]), HighlightService.ROLE_VERIFIED, &"hud"), "")
	assert_eq(service.role_of(&"table.ts1_actuator_arm"), HighlightService.ROLE_REPAIR_STEP, "repair step outranks verified")
	# Unknown roles and ids are refused and change nothing.
	assert_ne(service.apply(PackedStringArray([String(id)]), &"purple", &"assistant"), "")
	assert_ne(service.apply(PackedStringArray(["table.no_such_part"]), HighlightService.ROLE_SUSPECTED, &"assistant"), "")
	assert_ne(service.apply(PackedStringArray([String(id)]), HighlightService.ROLE_SUSPECTED, HighlightService.SOURCE_DIAGNOSIS), "", "the diagnosis source is the engine's")
	assert_eq(service.role_of(id), HighlightService.ROLE_SUSPECTED)
	# The colours are the SPEC section 15 ones.
	var red: Color = HighlightService.COLORS[HighlightService.ROLE_CONFIRMED]
	var yellow: Color = HighlightService.COLORS[HighlightService.ROLE_SUSPECTED]
	var blue: Color = HighlightService.COLORS[HighlightService.ROLE_REPAIR_STEP]
	var green: Color = HighlightService.COLORS[HighlightService.ROLE_VERIFIED]
	assert_true(red.r > 0.8 and red.g < 0.3 and red.b < 0.3, "confirmed is red")
	assert_true(yellow.r > 0.8 and yellow.g > 0.7 and yellow.b < 0.3, "suspected is yellow")
	assert_true(blue.b > 0.8 and blue.r < 0.4, "repair step is blue")
	assert_true(green.g > 0.7 and green.r < 0.4 and green.b < 0.5, "verified is green")


func test_group_id_resolves_to_members() -> void:
	var service: HighlightService = _highlight()
	var members: PackedStringArray = ComponentRegistry.members_of(&"table.spotting_tongs")
	assert_eq(members.size(), 10)
	assert_eq(service.apply(PackedStringArray(["table.spotting_tongs"]), HighlightService.ROLE_SUSPECTED, &"assistant"), "")
	for member: String in members:
		assert_eq(service.role_of(StringName(member)), HighlightService.ROLE_SUSPECTED, member)
	assert_eq(service.role_of(&"table.spotting_tongs"), HighlightService.ROLE_SUSPECTED)
	service.clear()
	for member: String in members:
		assert_eq(service.role_of(StringName(member)), HighlightService.ROLE_NONE, member)


func test_overlays_restored_exactly_on_clear() -> void:
	var service: HighlightService = _highlight()
	var id: StringName = &"table.swing_shaft"
	var meshes: Array[MeshInstance3D] = ComponentRegistry.meshes_of(id)
	assert_gt(meshes.size(), 0)
	var own_overlay: StandardMaterial3D = StandardMaterial3D.new()
	meshes[0].material_overlay = own_overlay
	var before: Array = []
	for mesh: MeshInstance3D in meshes:
		before.append(mesh.material_overlay)
	assert_eq(service.apply(PackedStringArray([String(id)]), HighlightService.ROLE_SUSPECTED, &"assistant"), "")
	assert_eq(service.apply(PackedStringArray([String(id)]), HighlightService.ROLE_REPAIR_STEP, &"repair"), "")
	for mesh: MeshInstance3D in meshes:
		assert_eq(mesh.material_overlay, service.material_for(HighlightService.ROLE_REPAIR_STEP))
	service.clear(&"repair")
	assert_eq(meshes[0].material_overlay, service.material_for(HighlightService.ROLE_SUSPECTED))
	service.clear()
	for i: int in meshes.size():
		assert_true(is_same(meshes[i].material_overlay, before[i]), "overlay %d restored" % i)
	assert_true(is_same(meshes[0].material_overlay, own_overlay), "the part's own overlay is back")
	assert_eq(service.role_of(id), HighlightService.ROLE_NONE)
	assert_true(changes.has([String(id), ""]), "highlight_changed reported the clear")


func test_red_only_for_the_engine_confirmed_cause() -> void:
	var service: HighlightService = _highlight()
	var controller: LaneController = lane.controller
	var shaft: PackedStringArray = PackedStringArray(["table.swing_shaft"])
	assert_ne(service.apply(shaft, HighlightService.ROLE_CONFIRMED, &"assistant"), "", "nothing is confirmed on a running lane")
	assert_true(controller.inject_incident("J1", "foreign_object", 0))
	assert_eq(controller.machine_state(), &"stopped_fault")
	# J1 is displayed, but the cause is not confirmed until the player inspects.
	var refusal: String = service.apply(shaft, HighlightService.ROLE_CONFIRMED, &"assistant")
	assert_ne(refusal, "", "red refused for an unconfirmed suspect")
	assert_string_contains(refusal, "confirmed")
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_NONE)
	assert_eq(service.apply(shaft, HighlightService.ROLE_SUSPECTED, &"assistant"), "", "yellow is allowed")
	# Isolate at the rear and inspect: the engine confirms the cause; the service shows it red.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(_interaction().select(&"table.swing_shaft"))
	var seen: InteractionResult = _interaction().perform(&"inspect")
	assert_true(seen.allowed, seen.reason)
	assert_eq(controller.confirmed_component_ids(), PackedStringArray(["table.assembly", "table.swing_shaft"]))
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_CONFIRMED, "red outranks the selection")
	assert_eq(service.role_of(&"table.assembly"), HighlightService.ROLE_CONFIRMED)
	assert_eq(ComponentRegistry.meshes_of(&"table.swing_shaft")[0].material_overlay, service.material_for(HighlightService.ROLE_CONFIRMED))
	assert_eq(service.apply(shaft, HighlightService.ROLE_CONFIRMED, &"assistant"), "", "the assistant may now mark it red")
	assert_ne(service.apply(PackedStringArray(["table.switch_ts1"]), HighlightService.ROLE_CONFIRMED, &"assistant"), "", "other parts stay refused")
	# Clearing every source leaves the engine's red.
	service.clear()
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_CONFIRMED)
	# Repair, restart (the test cycle verifies): red goes, the verified cause turns green.
	var cleared: InteractionResult = _interaction().perform(&"clear_obstruction")
	assert_true(cleared.allowed, cleared.reason)
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 reported open"), "TS1 reported open")
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_ne(controller.machine_state(), &"running")
	assert_true(lane.view.driver.paused)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.verification_status(), &"passed")
	assert_eq(controller.machine_state(), &"running")
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_SELECTED, "the selection outranks green")
	_interaction().select(&"")
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_VERIFIED)
	assert_eq(service.role_of(&"table.assembly"), HighlightService.ROLE_VERIFIED)
	assert_ne(service.apply(shaft, HighlightService.ROLE_CONFIRMED, &"assistant"), "", "no red once the case is closed")


## T3-MECH-02: the assistant's highlights belong to the case they were drawn for. When the repair
## is verified and the case closes, they go: the repaired cause turns green, the ruled-out
## suspects lose their yellow. The selection and the engine's own result stay.
func test_assistant_highlights_go_when_the_case_closes() -> void:
	var service: HighlightService = _highlight()
	var controller: LaneController = lane.controller
	assert_true(controller.inject_incident("J1", "foreign_object", 0))
	assert_eq(controller.machine_state(), &"stopped_fault")
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(_interaction().select(&"table.swing_shaft"))
	var seen: InteractionResult = _interaction().perform(&"inspect")
	assert_true(seen.allowed, seen.reason)
	# What the offline assistant's "what next?" draws: the step target blue, the suspects yellow.
	assert_eq(service.apply(PackedStringArray(["table.swing_shaft"]), HighlightService.ROLE_REPAIR_STEP, &"assistant"), "")
	assert_eq(service.apply(PackedStringArray(["table.switch_ts1", "wiring.switch_ts1", "table.ts1_mechanism"]), HighlightService.ROLE_SUSPECTED, &"assistant"), "")
	assert_eq(service.role_of(&"table.switch_ts1"), HighlightService.ROLE_SUSPECTED)
	# Interactions while the case stays open keep them.
	var cleared: InteractionResult = _interaction().perform(&"clear_obstruction")
	assert_true(cleared.allowed, cleared.reason)
	assert_eq(service.role_of(&"table.switch_ts1"), HighlightService.ROLE_SUSPECTED, "still the same open case")
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 reported open"), "TS1 reported open")
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_ne(controller.machine_state(), &"running")
	assert_true(lane.view.driver.paused)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.verification_status(), &"passed")
	assert_eq(controller.machine_state(), &"running")
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_SELECTED, "the selection stays")
	_interaction().select(&"")
	assert_eq(service.role_of(&"table.swing_shaft"), HighlightService.ROLE_VERIFIED, "the repaired cause turns green, not blue")
	for id: StringName in [&"table.switch_ts1", &"wiring.switch_ts1", &"table.ts1_mechanism"]:
		assert_eq(service.role_of(id), HighlightService.ROLE_NONE, "%s: no yellow after the case closed" % id)
	assert_eq(service.ids_of(&"assistant", HighlightService.ROLE_SUSPECTED), PackedStringArray())
	# A highlight drawn after the case closed stays until something changes the case.
	assert_eq(service.apply(PackedStringArray(["table.switch_ts1"]), HighlightService.ROLE_SELECTED, &"assistant"), "")
	service.refresh_diagnosis()
	assert_eq(service.role_of(&"table.switch_ts1"), HighlightService.ROLE_SELECTED)
