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
	"wiring.switch_a": "A switch wiring",
	"wiring.switch_b": "B switch wiring",
	"wiring.switch_c": "C switch wiring",
	"wiring.switch_d": "D switch wiring",
	"wiring.switch_sm": "SM switch wiring",
	"wiring.switch_g": "G switch wiring",
	"wiring.switch_st": "ST switch wiring",
	"wiring.switch_oor": "OOR switch wiring",
	"wiring.sweep_motor": "Sweep motor wiring",
	"wiring.sweep_release": "Release solenoid wiring",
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
		var points := _inspection_points(lane, rig, code)
		for id: String in points:
			if id == String(NexgenCycle.SWEEP):
				# The interrupted sweep assembly has no mesh of its own.
				# Follow the moving board but keep the assembly as the service ID.
				_body(found, number, NexgenCycle.SWEEP, ComponentRegistry.node_of(ComponentRegistry.mounted_id(MachineCodeVisuals.BOARD, number)), "Sweep position")
				continue
			var mounted := ComponentRegistry.mounted_id(StringName(id), number)
			var nodes := ComponentRegistry.resolve(mounted)
			if not nodes.is_empty():
				found.append({"node": nodes[0], "id": mounted, "body": false, "needs": points[id],
					"label": SHORT_LABELS.get(id, ComponentRegistry.display_name(StringName(id)))})
	for item: Dictionary in found:
		item.confirmed = confirmed.has(String(ComponentRegistry.base_id(item.id)))
	return found


static func _needs_inspection(lane: LaneController, rig: PinsetterView, code: String) -> bool:
	if lane.verification_status(rig.number) == DiagnosticEngine.STATUS_PENDING:
		return false
	match code:
		"BA":
			return false # These service objects can be removed before restarting.
		"P0", "75":
			return circuits_suspected(lane, rig.number)
		"EJ":
			return not rig.deck.elevator_contact.released_after_stop and not lane.elevator_pin_cleared(rig.number)
		"EL":
			return lane.sensor_reading(SharkDrive.SWITCH, rig.number) == "closed"
		"J1":
			return lane.j1_detected(rig.number)
		"J2":
			return lane.sensor_reading(&"tower.switch_ts2", rig.number) == "closed"
	return true


## P0 or 75 with nothing in the way: the switch, the coil and their wires are left to test. Once the
## sweep is down and "G" reports it, for example after a ball was taken out, only the restart is left.
static func circuits_suspected(lane: LaneController, number: int) -> bool:
	if not _offers_all_causes(lane, number) or not lane.completed_steps(number).is_empty():
		return false
	return lane.case_code(number) != "75" or lane.sensor_reading(NexgenCycle.G, number) != "closed"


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
				# A pin can also wedge by itself, in a slot that has already let go of it.
				var pin := rig.deck.transfers.incoming(int(code))
				if found.is_empty() and pin != null and pin.is_still() and rig.deck.transfers.falling().has(int(code)):
					_body(found, number, station, pin, "Pin at station %d" % int(code))


static func _body(found: Array[Dictionary], number: int, id: StringName, node: Node3D, label: String) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree() or node.is_queued_for_deletion():
		return
	if label.contains("%s"):
		var kind := str(node.get_meta(StuckObject.META_KIND, "object")).capitalize()
		if node is Pin or node is BowlingBall:
			kind = "Pin" if node is Pin else "Ball"
		label = label % kind
	found.append({"node": node, "id": ComponentRegistry.mounted_id(id, number), "label": label, "body": true})


## A pin in the holder or waiting above it rules out a shortage, so the
## holder's switch and its solenoid are left to test.
static func _has_pin_ready(rig: PinsetterView, spot: int) -> bool:
	return rig.deck.holder_pin(spot) != null or rig.deck.pins.any(
		func(pin: Pin) -> bool: return pin.state == Pin.State.DISTRIBUTOR and pin.spot == spot)


## Mechanic Training stages causes that never occur by chance elsewhere.
static func _offers_all_causes(lane: LaneController, number: int) -> bool:
	return lane.machine(number).diagnostics.practice_causes


## Use the registry's playable inspection points, not an entire family of
## ten detectors or every assembly listed in a procedure. Keep ambiguous
## electrical failures ambiguous until measured or explicitly revealed.
## Each point maps to the observations that are still missing there.
static func _inspection_points(lane: LaneController, rig: PinsetterView, code: String) -> Dictionary[String, PackedStringArray]:
	var points: Dictionary[String, PackedStringArray] = {}
	var practice := _offers_all_causes(lane, rig.number)
	var fallback := ""
	if NexgenCycle.is_interruption(code):
		fallback = NexgenCycle.SWEEP
	elif NexgenCycle.is_load(code):
		# A shortage opens the same contact as a jam. Without a physical
		# blockage, identify only the position still waiting for a pin.
		var holder := NexgenCycle.holder(int(code))
		if lane.sensor_reading(holder, rig.number) == "open":
			fallback = holder
		if not practice or not _has_pin_ready(rig, int(code)) or not lane.completed_steps(rig.number).is_empty():
			if not fallback.is_empty():
				points[fallback] = PackedStringArray()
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
		for variant: Array in FaultEffects.variants(code, cause, practice):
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
						return {id: PackedStringArray()}
					continue
				var needs: PackedStringArray = points.get_or_add(id, PackedStringArray())
				if not needs.has(effect.field):
					needs.append(effect.field)
					points[id] = needs
	if points.is_empty() and not fallback.is_empty():
		points[fallback] = PackedStringArray()
	if points.size() <= 1 or not Config.reveal_root_cause:
		return points
	var reveal: Variant = lane.context_snapshot({}, rig.number).revealed_fault
	if reveal is Dictionary and reveal.code == code and reveal.variant_id != null:
		var index := FaultEffects.find_variant(code, reveal.variant_id)
		if not index.is_empty():
			var effects: Array = FaultEffects.variants(code, index.cause_id, true)[index.variant_index]
			for effect: Dictionary in effects:
				if points.has(effect.component_id):
					return {effect.component_id: points[effect.component_id]}
	return points
