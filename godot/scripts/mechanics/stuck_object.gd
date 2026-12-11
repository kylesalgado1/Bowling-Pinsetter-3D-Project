class_name StuckObject
extends RefCounted
## Builds the visible object stuck in the setting table for J1 cause 1 (GS-TS p.6-12, item 1:
## "a pin, broken part or tool"). The obstruction value of table.swing_shaft says which.
## Shape, size and place are gameplay_assumption: the manual names only the kind of object.

const PIN_GLB: String = "res://assets/models/pin.glb"


## A visual-only node (no physics body: the core holds the obstruction; removing it is the
## clear_obstruction interaction on table.swing_shaft). Local to the swing shaft's node.
static func build(kind: String) -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = "StuckObject_%s" % kind
	match kind:
		"pin":
			var pin: Node3D = (load(PIN_GLB) as PackedScene).instantiate() as Node3D
			for body: Node in pin.find_children("*", "CollisionObject3D", true, false):
				body.free()
			# Lying across the tray in front of the shaft, wedged against it.
			pin.rotation = Vector3(0.0, 0.0, PI / 2.0)
			pin.position = Vector3(0.12, -0.06, 0.09)
			root.add_child(pin)
		"tool":
			root.add_child(_part(Vector3(0.22, 0.012, 0.03), Vector3(0.05, -0.04, 0.08), Color(0.55, 0.56, 0.6), 0.25))
			root.add_child(_part(Vector3(0.05, 0.014, 0.05), Vector3(0.17, -0.04, 0.08), Color(0.55, 0.56, 0.6), 0.25))
		_:
			# broken_part, foreign_object: a bent bracket.
			root.add_child(_part(Vector3(0.10, 0.006, 0.04), Vector3(0.04, -0.05, 0.08), Color(0.35, 0.36, 0.34), 0.6))
			root.add_child(_part(Vector3(0.006, 0.06, 0.04), Vector3(0.09, -0.03, 0.08), Color(0.35, 0.36, 0.34), 0.6))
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
