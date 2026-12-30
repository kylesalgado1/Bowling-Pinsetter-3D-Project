class_name GsPhysics
extends RefCounted
## Optional native mechanics. The same project also runs without extensions.
static func create(kind: StringName) -> RefCounted:
	if OS.get_environment("BOWLINGSIM_NATIVE") == "0" or OS.get_environment("BOWLINGSIM_CPP") == "0":
		return null
	if not ClassDB.class_exists(kind):
		return null
	return ClassDB.instantiate(kind) as RefCounted
