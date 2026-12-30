#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector4.hpp>

namespace godot {

// Reduced coordinates for a single contact at a time. State travels with
// the pin so grabbing, restoring or removing it also retires its velocity.
class GsPickup : public RefCounted {
    GDCLASS(GsPickup, RefCounted)

protected:
    static void _bind_methods();

public:
    PackedVector3Array deflector_impulse(Transform3D pose, Vector3 velocity, Vector3 spin,
                                        Vector3 inner, Vector3 outer, Vector3 target,
                                        const PackedVector2Array &profile, double cog,
                                        double mass, Vector3 inertia) const;
    PackedVector3Array intake(Vector3 center, Vector3 axis, Vector3 velocity, Vector3 spin,
                              Vector3 left, Vector3 right, double floor, double lip, double belt,
                              double mass, double inertia, double gravity, double friction, bool bridged) const;
    PackedVector3Array band_impact(Transform3D rear, Transform3D front, Vector3 incoming, Vector3 ahead,
                                   const PackedVector2Array &profile, Vector4 body, Vector2 material,
                                   bool stopped) const;
    Vector2 band_yaw(Vector2 motion, double inertia, double dt, bool lifting) const;
    double support(const PackedVector2Array &profile, double vertical) const;
    Vector2 curtain_retention(double mass, double inertia, double dt) const;
    Transform3D align(Basis current, Basis goal, Vector3 center, double level, double speed,
                      double inertia, const PackedVector2Array &profile, double dt) const;
    Vector4 convey(Vector3 center, Vector3 slot, double velocity, double speed,
                   double mass, double gravity, double dt) const;
    // motion = travel on tray, vertical speed, forward speed
    // rotation = spin, heading, heading rate. rocking = pitch, pitch rate
    // belt = grip, running level, speed. rings = belly and head heights, head radius, half length
    PackedVector3Array discharge(Vector3 center, Vector3 motion, Vector3 rotation, Vector2 rocking,
                                 Vector3 seat, Vector3 seat_velocity, double angle, Vector3 tip,
                                 Vector3 belt, Vector4 body, Vector4 material, Vector4 rings, double dt) const;
    PackedVector3Array blade_contact(Vector3 center, Basis basis, Vector3 guide, double push,
                                     const Callable &blade) const;
    Vector3 breakaway(Vector2 state, double angle, double gravity, double mass, double inertia,
                      double radius, double friction, double dt) const;
};

} // namespace godot
