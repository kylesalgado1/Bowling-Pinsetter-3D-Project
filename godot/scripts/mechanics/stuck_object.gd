class_name StuckObject
extends RefCounted
## Builds the visible object a fault leaves stuck in the machine. J1 cause 1 (GS-TS p.6-12, item 1:
## "a pin, broken part or tool") is the first user: the obstruction value of table.swing_shaft says
## which kind. J2 cause 1 (p.6-12, item 1: "a pin, broken part or tool is wedged between the table
## and distributor") is the second: the obstruction value of table.assembly. Shape, size and place
## are gameplay_assumption: the manual names only the kind.
##
## Two layouts of the same kinds (the frame the meshes are built in):
## - LAYOUT_TRAY (J1): lying low on the table's tray in front of the rear swing shaft, in the swing
##   shaft's frame (PinsetterView.J1_STUCK_OFFSET).
## - LAYOUT_WEDGED (J2): standing on the table's top, its origin at the bottom of the part that is
##   wedged under the distributor, the rest of it reaching toward -X (the service aisle's side).
##   Its height is what keeps the table short of home (PinsetterView).
##
## Generic for later codes: build(kind, component_id, interaction) makes the object belong to the
## component (ComponentRegistry.META_COMPONENT) and gives it a grab handle, a collider on
## PhysicsLayers.PICKABLE (only the interaction ray sees it) that names the component and the
## interaction that removes it (META_GRAB_COMPONENT, META_GRAB_INTERACTION). Grabbing it is that
## interaction through InteractionSystem.perform_by_player: the core decides (HandGrab). A fault
## plugs in with a placement and a component id (PinsetterView.show_stuck_object).
## build_debris(kind) is the same object as a loose body once it is out of the machine. Every
## debris body is in DEBRIS_GROUP: a lane reset or a load clears them (HandGrab).
##
## EL, EJ and BA (2026-12-11) add two layouts and one kind:
## - LAYOUT_CENTERED: the object centred on its origin (a pin lying along X). EJ's pin caught at the
##   top bracket or at the bottom of the elevator, BA's pin in the accelerator.
## - LAYOUT_SHARK: two pins jammed crosswise at the shark's pin guides (EL item 1, "Pin jam at the
##   Shark assembly pin guides"; Kyle, field_experience: "pins jam"). Their debris is the two pins
##   as one loose body.
## - kind "ball": a house ball stuck in the ball accelerator (BA item 1, "Ball or pin stuck in
##   accelerator"); 8.5 in (0.216 m) across, USBC maximum diameter, gameplay_assumption on which
##   ball. It never becomes the bowler's ball.
## - work_handle(): a grab handle on a part that is worked on in place (the rear elevator guard's
##   handles, a flipped shovel, the AS cable's unplugged connector). Grabbing it is the named
##   interaction on that part (META_WORK), and nothing comes loose (HandGrab.KIND_WORK).

const PIN_GLB: String = "res://assets/models/pin.glb"
## The node name prefix of a stuck object (DemonstrationService and GhostCopy skip such nodes).
const NAME_PREFIX: String = "StuckObject_"
## Group of every loose debris body (build_debris).
const DEBRIS_GROUP: StringName = &"loose_debris"
const META_GRAB_COMPONENT: StringName = &"grab_component_id"
const META_GRAB_INTERACTION: StringName = &"grab_interaction"
const META_KIND: StringName = &"stuck_kind"
const META_LAYOUT: StringName = &"stuck_layout"
const LAYOUT_TRAY: StringName = &"tray"
const LAYOUT_WEDGED: StringName = &"wedged"
const LAYOUT_CENTERED: StringName = &"centered"
const LAYOUT_SHARK: StringName = &"shark"
## A grab handle on a part worked on in place (work_handle).
const META_WORK: StringName = &"grab_in_place"
## A house ball (USBC maximum 8.595 in; 0.216 m used, gameplay_assumption) and its mass (14 lb).
const BALL_DIAMETER_M: float = 0.216
const BALL_MASS_KG: float = 6.35
## Where the pin's widest part is along it, from its base (metres; read off the pin model's
## outline, gameplay_assumption): the wedged pin bears on the distributor there.
const PIN_WIDEST_FROM_BASE_M: float = 0.114
## Masses of the loose objects (kg, gameplay_assumption; the pin's is the USBC pin weight, Pin).
const DEBRIS_MASS_KG: Dictionary = {"pin": Pin.MASS_KG, "tool": 0.25, "ball": BALL_MASS_KG}
const DEBRIS_MASS_DEFAULT_KG: float = 0.12
## The grab handle is the object's bounds grown by this much (metres): easier to point at.
const HANDLE_MARGIN_M: float = 0.015


## The object stuck at a component. Without a component id it is visual only (no handle).
static func build(kind: String, component_id: StringName = &"", interaction: StringName = &"", layout: StringName = LAYOUT_TRAY) -> Node3D:
	var root: Node3D = _visual(kind, layout)
	root.name = NAME_PREFIX + kind
	root.set_meta(META_KIND, kind)
	root.set_meta(META_LAYOUT, layout)
	if component_id.is_empty():
		return root
	root.set_meta(ComponentRegistry.META_COMPONENT, String(component_id))
	var handle: StaticBody3D = StaticBody3D.new()
	handle.name = "GrabHandle"
	handle.collision_layer = PhysicsLayers.PICKABLE
	handle.collision_mask = 0
	handle.set_meta(META_GRAB_COMPONENT, String(component_id))
	handle.set_meta(META_GRAB_INTERACTION, String(interaction))
	handle.set_meta(META_KIND, kind)
	handle.set_meta(META_LAYOUT, layout)
	var bounds: AABB = local_bounds(root).grow(HANDLE_MARGIN_M)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = bounds.size
	shape.shape = box
	shape.position = bounds.get_center()
	handle.add_child(shape)
	root.add_child(handle)
	return root


## The same object as a loose rigid body (PhysicsLayers.LOOSE, falls onto WORLD floors), its
## origin at the object's centre. It is never a game pin: PinDeck does not know it.
static func build_debris(kind: String, layout: StringName = LAYOUT_TRAY) -> RigidBody3D:
	var body: RigidBody3D = RigidBody3D.new()
	body.name = "Loose_%s" % kind
	body.add_to_group(DEBRIS_GROUP)
	body.collision_layer = PhysicsLayers.LOOSE
	body.collision_mask = PhysicsLayers.WORLD
	body.mass = float(DEBRIS_MASS_KG.get(kind, DEBRIS_MASS_DEFAULT_KG)) * (2.0 if layout == LAYOUT_SHARK else 1.0)
	body.continuous_cd = true
	body.set_meta(ComponentRegistry.META_PROP, "loose_%s" % kind)
	body.set_meta(META_KIND, kind)
	var visual: Node3D = _visual(kind, layout)
	var bounds: AABB = local_bounds(visual)
	visual.position = -bounds.get_center()
	body.add_child(visual)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = bounds.size.max(Vector3.ONE * 0.01)
	shape.shape = box
	body.add_child(shape)
	return body


## A grab handle for work on a part in place: a box collider on PhysicsLayers.PICKABLE covering
## `box` (in the parent's frame it is added to), naming the component and the interaction.
static func work_handle(component_id: StringName, interaction: StringName, box: AABB) -> StaticBody3D:
	var handle: StaticBody3D = StaticBody3D.new()
	handle.name = "WorkHandle_" + String(interaction)
	handle.collision_layer = PhysicsLayers.PICKABLE
	handle.collision_mask = 0
	handle.set_meta(ComponentRegistry.META_COMPONENT, String(component_id))
	handle.set_meta(META_GRAB_COMPONENT, String(component_id))
	handle.set_meta(META_GRAB_INTERACTION, String(interaction))
	handle.set_meta(META_WORK, true)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = box.size.max(Vector3.ONE * 0.02)
	shape.shape = box_shape
	shape.position = box.get_center()
	handle.add_child(shape)
	return handle


## The centre of a stuck object's meshes, in its own frame (where its debris body's origin goes).
static func center_of(root: Node3D) -> Vector3:
	return local_bounds(root).get_center()


## Bounds of every mesh under `root`, in root's frame.
static func local_bounds(root: Node3D) -> AABB:
	var have: bool = false
	var box: AABB = AABB()
	for child: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = child as MeshInstance3D
		if mesh.mesh == null:
			continue
		var xform: Transform3D = Transform3D.IDENTITY
		var current: Node = mesh
		while current != null and current != root:
			if current is Node3D:
				xform = (current as Node3D).transform * xform
			current = current.get_parent()
		var part: AABB = xform * mesh.get_aabb()
		box = part if not have else box.merge(part)
		have = true
	return box


## The object's meshes, in the frame of the component it is stuck at.
static func _visual(kind: String, layout: StringName = LAYOUT_TRAY) -> Node3D:
	if layout == LAYOUT_WEDGED:
		return _wedged_visual(kind)
	if layout == LAYOUT_CENTERED or layout == LAYOUT_SHARK or kind == "ball":
		return _centered_visual(kind, layout)
	var root: Node3D = Node3D.new()
	match kind:
		"pin":
			var pin: Node3D = (load(PIN_GLB) as PackedScene).instantiate() as Node3D
			for body: Node in pin.find_children("*", "CollisionObject3D", true, false):
				body.free()
			# Lying across the tray in front of the shaft, wedged against it.
			pin.rotation = Vector3(0.0, 0.0, PI / 2.0)
			pin.position = Vector3(0.12, -0.06, 0.09)
			root.add_child(pin)
		# The tool and the bracket lie low on the tray toward the TS1 (aisle) end, like the pin: from
		# the ramp beside the table that part is not hidden by the table's rack or the pin holders,
		# so every J1 object is in sight and in arm's reach there (test_hand_grab).
		# gameplay_assumption: their exact place and shape.
		"tool":
			root.add_child(_part(Vector3(0.22, 0.012, 0.03), Vector3(-0.08, -0.04, 0.09), Color(0.55, 0.56, 0.6), 0.25))
			root.add_child(_part(Vector3(0.05, 0.014, 0.05), Vector3(0.04, -0.04, 0.09), Color(0.55, 0.56, 0.6), 0.25))
		_:
			# broken_part, foreign_object: a bent bracket.
			root.add_child(_part(Vector3(0.10, 0.006, 0.04), Vector3(-0.16, -0.062, 0.09), Color(0.35, 0.36, 0.34), 0.6))
			root.add_child(_part(Vector3(0.006, 0.04, 0.04), Vector3(-0.11, -0.045, 0.09), Color(0.35, 0.36, 0.34), 0.6))
	return root


## J2: the object wedged between the table and the distributor (LAYOUT_WEDGED). The part that bears
## on the distributor stands over the origin; the rest reaches toward -X, the side the mechanic
## reaches in from. Everything rests on the origin's plane (the table's top).
static func _wedged_visual(kind: String) -> Node3D:
	var root: Node3D = Node3D.new()
	# Brighter than J1's: these stand against the distributor's dark underside.
	var steel: Color = Color(0.78, 0.79, 0.82)
	match kind:
		"pin":
			var pin: Node3D = (load(PIN_GLB) as PackedScene).instantiate() as Node3D
			for body: Node in pin.find_children("*", "CollisionObject3D", true, false):
				body.free()
			# Lying along X, its head toward the aisle, its widest part over the origin.
			pin.rotation = Vector3(0.0, 0.0, PI / 2.0)
			pin.position = Vector3(PIN_WIDEST_FROM_BASE_M, 0.0, 0.0)
			root.add_child(pin)
		"tool":
			# A socket wrench: the socket stands under the distributor, the handle lies toward the aisle.
			root.add_child(_part(Vector3(0.045, 0.07, 0.045), Vector3(0.0, 0.035, 0.0), steel, 0.25))
			root.add_child(_part(Vector3(0.26, 0.022, 0.03), Vector3(-0.15, 0.011, 0.0), Color(0.9, 0.38, 0.08), 0.5))
		_:
			# broken_part, foreign_object: a bent bracket, its bent leg standing under the distributor.
			var bare: Color = Color(0.72, 0.66, 0.52)
			root.add_child(_part(Vector3(0.006, 0.072, 0.05), Vector3(0.0, 0.036, 0.0), bare, 0.6))
			root.add_child(_part(Vector3(0.17, 0.006, 0.05), Vector3(-0.085, 0.003, 0.0), bare, 0.6))
	# Rest on the origin's plane.
	var bottom: float = local_bounds(root).position.y
	for child: Node in root.get_children():
		(child as Node3D).position.y -= bottom
	return root


## LAYOUT_CENTERED and LAYOUT_SHARK (see the header): centred on the origin.
static func _centered_visual(kind: String, layout: StringName) -> Node3D:
	var root: Node3D = Node3D.new()
	if kind == "ball":
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = BALL_DIAMETER_M * 0.5
		sphere.height = BALL_DIAMETER_M
		var material: StandardMaterial3D = StandardMaterial3D.new()
		material.albedo_color = Color(0.12, 0.2, 0.55)
		material.roughness = 0.25
		sphere.material = material
		var ball: MeshInstance3D = MeshInstance3D.new()
		ball.name = "HouseBall"
		ball.mesh = sphere
		root.add_child(ball)
		return root
	if kind == "pin":
		var angles: Array[float] = [0.0]
		if layout == LAYOUT_SHARK:
			angles = [0.35, -0.35]
		var index: int = 0
		for yaw: float in angles:
			var pin: Node3D = (load(PIN_GLB) as PackedScene).instantiate() as Node3D
			for body: Node in pin.find_children("*", "CollisionObject3D", true, false):
				body.free()
			# Lying along X, its middle on the origin (two pins: crossed, one above the other).
			var lying: Basis = Basis(Vector3.UP, yaw) * Basis(Vector3.BACK, PI / 2.0)
			pin.transform = Transform3D(lying, lying * Vector3(0.0, -Pin.HEIGHT_M * 0.5, 0.0) + Vector3(0.0, 0.06 * float(index), 0.0))
			root.add_child(pin)
			index += 1
		return root
	# Anything else: a bent bracket, centred.
	var bare: Color = Color(0.55, 0.56, 0.6)
	root.add_child(_part(Vector3(0.12, 0.006, 0.04), Vector3.ZERO, bare, 0.6))
	root.add_child(_part(Vector3(0.006, 0.05, 0.04), Vector3(0.06, 0.025, 0.0), bare, 0.6))
	return root


static func _part(size: Vector3, offset: Vector3, color: Color, roughness: float) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = 0.7
	material.roughness = roughness
	mesh.material = material
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = offset
	return instance
