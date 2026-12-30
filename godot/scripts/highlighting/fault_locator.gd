extends RefCounted
## Locate a stopped machine's visible obstruction or the remaining inspection
## points. A body target follows just that object, never its parent assembly.
## No locator action inspects a component or changes the diagnostic result.

## Keep the complete part name legible on a narrow in-world marker.
const SHORT_LABELS := {
	"distributor.motor_belt": "Distributor belt",
	"wiring.switch_ts1": "TS1 wiring",
	"wiring.switch_ts2": "TS2 wiring",
	"wiring.pin_count_switch": "Pin count wiring",
}


static func targets(lane: LaneController, number: int) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if not is_instance_valid(lane) or not lane.is_inside_tree() or lane.pair == null or number < 1 or number > 4:
		return found
	if not lane.is_case_open(number):
		return found
	var rig := lane.machine_view(number)
	if rig == null or rig.deck == null:
		return found
	var code := lane.case_code(number)
	var confirmed := lane.confirmed_component_ids(number)
	_visible(found, lane, rig, code)
	# The display can retain the stop after the obstruction has gone.
	# A new contact can still be present during a pending retry.
	if found.is_empty() and _needs_inspection(lane, rig, code):
		for id: String in _inspection_points(lane, rig, code):
			var mounted := ComponentRegistry.mounted_id(StringName(id), number)
			var nodes := ComponentRegistry.resolve(mounted)
			if not nodes.is_empty():
				found.append({"node": nodes[0], "id": mounted, "body": false,
					"label": SHORT_LABELS.get(id, ComponentRegistry.display_name(StringName(id)))})
	for item: Dictionary in found:
		item.confirmed = confirmed.has(String(ComponentRegistry.base_id(item.id)))
	return found


static func _needs_inspection(lane: LaneController, rig: PinsetterView, code: String) -> bool:
	if lane.verification_status(rig.number) == DiagnosticEngine.STATUS_PENDING:
		return false
	match code:
		"BA", "P0", "75":
			return false # These service objects can be removed before restarting.
		"EJ":
			return not rig.deck.elevator_contact.released_after_stop and not lane.elevator_pin_cleared(rig.number)
		"EL":
			return lane.sensor_reading(SharkDrive.SWITCH, rig.number) == "closed"
		"J1":
			return lane.j1_detected(rig.number)
		"J2":
			return lane.sensor_reading(&"tower.switch_ts2", rig.number) == "closed"
	return true


static func _visible(found: Array[Dictionary], lane: LaneController, rig: PinsetterView, code: String) -> void:
	var number := rig.number
	match code:
		"EJ":
			var body := rig.deck.elevator_contact.blocking_body()
			if is_instance_valid(body):
				var top := rig.stuck_object(&"elevator.top_bracket") == body
				_body(found, number, &"elevator.top_bracket" if top else &"elevator.assembly", body,
					"%s at top bracket" if top else "%s in elevator")
			if rig.elevator != null:
				_body(found, number, ElevatorDrive.SHOVEL, rig.elevator.flipped_shovel, "Flipped shovel")
		"EL":
			for pin: Pin in rig.deck.shark_pins():
				var id := ComponentRegistry.base_id(ComponentRegistry.component_of(pin))
				if rig.shark.owns_pin(id, pin):
					_body(found, number, id, pin, "Pin at shark guide")
			var rod := rig.deck.count_rod
			if found.is_empty() and rod != null and rod.pressed and not rod.held_up:
				for body: Node3D in rod.get_colliding_bodies():
					# Jolt's contact list can still contain a pin returned to
					# inventory earlier in this tick. Check its current pose.
					if body is Pin and body.contacts_at(body.global_transform, PhysicsLayers.SHARK_ROD, 0.003).any(
							func(hit: Dictionary) -> bool: return hit.collider == rod):
						_body(found, number, SharkDrive.SWITCH, body, "Pin holding the white arm up")
		"J1":
			_body(found, number, PinsetterView.SWING_SHAFT, rig.stuck_object(PinsetterView.SWING_SHAFT), "%s in setting table")
		"J2":
			_body(found, number, NexgenCycle.TABLE, rig.stuck_object(NexgenCycle.TABLE), "%s above table")
		"75":
			var pin := rig.stuck_object(NexgenCycle.SWEEP)
			_body(found, number, NexgenCycle.SWEEP, pin, "%s under sweep")
			if lane.machine(number).cycle.guard_resisted and is_instance_valid(rig.guard_probe.contact_body):
				_body(found, number, NexgenCycle.SWEEP, rig.guard_probe.contact_body, "%s under sweep")
		"P0":
			var pin := rig.deck.out_of_range
			var off_spot := pin if is_instance_valid(pin) else rig.stuck_object(NexgenCycle.SURFACE)
			_body(found, number, NexgenCycle.SURFACE, off_spot, "Off-spot pin")
		"BA":
			var service := lane.service_for(number)
			if service == null:
				return
			_body(found, number, AcceleratorJam.ASSEMBLY, service.stuck_pin(), "%s in accelerator")
			if service.blocked():
				for ball: BowlingBall in lane.get_tree().get_nodes_in_group(BowlingBall.GROUP):
					if service.lodged(ball):
						_body(found, number, AcceleratorJam.ASSEMBLY, ball, "Ball in accelerator")
			# The plug and break are drawn on the odd lane for each pair.
			var visuals := lane.machine_view(service.first).code_visuals
			_body(found, number, MachineCodeVisuals.AS_CABLE, visuals.unplugged_plug(), "Loose AS plug")
			_body(found, number, MachineCodeVisuals.AS_CABLE, visuals.cable_break(), "Broken AS cable")
		_:
			if NexgenCycle.is_load(code):
				var station := NexgenCycle.station(int(code))
				_body(found, number, station, rig.stuck_object(station), "Pin at station %d" % int(code))
			elif NexgenCycle.is_interruption(code) and _needs_inspection(lane, rig, code):
				# The interrupted sweep assembly has no mesh of its own.
				# Follow the moving board but keep the assembly as the service ID.
				var board := ComponentRegistry.node_of(ComponentRegistry.mounted_id(MachineCodeVisuals.BOARD, number))
				_body(found, number, NexgenCycle.SWEEP, board, "Sweep position")


static func _body(found: Array[Dictionary], number: int, id: StringName, node: Node3D, label: String) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree() or node.is_queued_for_deletion():
		return
	if label.contains("%s"):
		var kind := str(node.get_meta(StuckObject.META_KIND, "object")).capitalize()
		if node is Pin or node is BowlingBall:
			kind = "Pin" if node is Pin else "Ball"
		label = label % kind
	found.append({"node": node, "id": ComponentRegistry.mounted_id(id, number), "label": label, "body": true})


## Use the registry's playable inspection points, not an entire family of
## ten detectors or every assembly listed in a procedure. Keep ambiguous
## electrical failures ambiguous until measured or explicitly revealed.
static func _inspection_points(lane: LaneController, rig: PinsetterView, code: String) -> PackedStringArray:
	var points := PackedStringArray()
	if NexgenCycle.is_load(code):
		# A shortage opens the same contact as a jam. Without a physical
		# blockage, identify only the position still waiting for a pin.
		var holder := NexgenCycle.holder(int(code))
		if lane.sensor_reading(holder, rig.number) == "open":
			points.append(String(holder))
		return points
	var diagnosis := lane.diagnosis(rig.number)
	var confirmed: Dictionary = lane.confirmed_root_cause(rig.number)
	var observations := {}
	for inspection: Dictionary in diagnosis.completed_inspections:
		var values: Dictionary = observations.get_or_add(inspection.component_id, {})
		values.merge(inspection.observed, true)
	for suspect: Dictionary in diagnosis.suspected_causes:
		var cause: String = suspect.cause_id
		if not confirmed.is_empty() and cause != confirmed.cause_id:
			continue
		for variant: Array in FaultEffects.variants(code, cause):
			for effect: Dictionary in variant:
				var id: String = effect.component_id
				# The absence of a flipped shovel, a raised TS1 arm or a
				# physical obstruction rules out those visual hints.
				if effect.field == "obstruction":
					continue
				if id == "elevator.shovel":
					continue
				var mechanical: bool = effect.field == ComponentStore.FIELD_MECHANICAL
				if code == "J1" and rig.ts1_misadjusted != mechanical:
					continue
				if code == "J2" and rig.ts2_swung != mechanical:
					continue
				# A healthy TS1 switch leaves the wiring as a test point even
				# though both belong to the same documented cause.
				var measured: Dictionary = observations.get(id, {})
				if measured.has(effect.field):
					if ComponentStore.values_equal(measured[effect.field], effect.value):
						return PackedStringArray([id])
					continue
				if not points.has(id):
					points.append(id)
	if points.size() <= 1 or not Config.reveal_root_cause:
		return points
	var reveal: Variant = lane.context_snapshot({}, rig.number).revealed_fault
	if reveal is Dictionary and reveal.code == code and reveal.variant_id != null:
		var index := FaultEffects.find_variant(code, reveal.variant_id)
		if not index.is_empty():
			var effects: Array = FaultEffects.variants(code, index.cause_id)[index.variant_index]
			for effect: Dictionary in effects:
				if points.has(effect.component_id):
					return PackedStringArray([effect.component_id])
	return points
