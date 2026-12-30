extends RefCounted
## What the renderer may leave out without anyone noticing. A machine is about seven hundred separate
## parts, because each one can be inspected, so most of the drawing time goes into small hardware.
##
## Parts under a certain size stop casting shadows, and disappear once they would cover only a pixel or
## two. Both limits depend on the graphics preset. (Occlusion culling with the masking wall was tried:
## it hides a tenth of the parts and costs more than it saves.)
## Nothing here touches a collider, a pick ray or a component's own visibility, so a part that is too
## small to draw from across the room can still be found, inspected and highlighted.

const CASTS: StringName = &"casts_shadow"
## A part with this mark is a signal, such as a lamp. It is drawn at any distance, however small it is.
const SIGNAL: StringName = &"signal"
## Smallest part that casts a shadow, in metres, and the size in pixels below which a part is skipped.
const SHADOW_FROM_M: Array[float] = [0.30, 0.20, 0.12, 0.03]
const SKIP_BELOW_PX: Array[float] = [5.0, 3.5, 2.5, 1.5]
## Angle of one pixel at 1080 lines and a 70 degree field of view.
const PIXEL_RAD: float = 0.0012967
const LONGEST_ROOM_M: float = 42.0


static func apply(root: Node, quality: int) -> void:
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		if part.mesh == null:
			continue
		var size: float = (part.global_basis * part.get_aabb().size).abs().length()
		if not part.has_meta(CASTS):
			part.set_meta(CASTS, part.cast_shadow)
		var own: GeometryInstance3D.ShadowCastingSetting = part.get_meta(CASTS)
		part.cast_shadow = own if size >= SHADOW_FROM_M[quality] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var reach: float = size / (SKIP_BELOW_PX[quality] * PIXEL_RAD)
		var skipped: bool = reach < LONGEST_ROOM_M and not part.has_meta(SIGNAL)
		part.visibility_range_end = reach if skipped else 0.0
		part.visibility_range_end_margin = reach * 0.08 if skipped else 0.0

