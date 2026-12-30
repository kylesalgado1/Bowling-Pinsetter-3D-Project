class_name PartNames
extends RefCounted
## Short names for parts: without their lane and without the remark in brackets, and one name for
## several of a kind, such as the ten pin holders.


const Locator := preload("res://scripts/highlighting/fault_locator.gd")


static func of(id: StringName) -> String:
	var base: StringName = ComponentRegistry.base_id(id)
	var short: Dictionary = Locator.SHORT_LABELS
	var whole: String = short.get(String(base), ComponentRegistry.display_name(base).trim_suffix(" to Nexgen Controller"))
	# The side is a part of the name, any other bracket is a remark.
	return whole if whole.ends_with("(left)") or whole.ends_with("(right)") else whole.get_slice(" (", 0)


## What numbered parts have in common ("table.pinholder"), "" for a part that is one of its kind.
static func family(id: StringName) -> String:
	var base: String = String(ComponentRegistry.base_id(id))
	var dot: int = base.rfind(".")
	return base.left(dot) if dot > 0 and base.length() - dot == 3 and base.right(2).is_valid_int() else ""


## "Pin holder 3", or "10 × Pin holder" for a whole family.
static func of_all(ids: PackedStringArray) -> String:
	var first: String = of(StringName(ids[0]))
	if ids.size() == 1:
		return first
	return "%d × %s" % [ids.size(), first.get_slice(" (", 0).rstrip("0123456789 ")]


## The machine a part stands on, or the pair that shares it: "LANE 2", "LANES 1+2".
static func lane_words(id: StringName) -> String:
	var number: int = maxi(1, ComponentRegistry.instance_lane(id))
	if number % 2 == 1 and ComponentRegistry.mounted_id(ComponentRegistry.base_id(id), number + 1) == id:
		return "LANES %d+%d" % [number, number + 1]
	return "LANE %d" % number
