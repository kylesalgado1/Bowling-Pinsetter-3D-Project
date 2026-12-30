#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector4.hpp>

namespace godot {

// The drum and its reaction load are shared by the two sides. Each guided
// body supplies its own mass, moment and scalar speed. Jolt owns free bodies.
class GsReturn : public RefCounted {
    GDCLASS(GsReturn, RefCounted)

    double omega = 0.0;
    double load_n = 0.0;
    double squeeze = 0.0;

protected:
    static void _bind_methods();

public:
    Vector4 drum_step(double dt, bool powered, bool locked);
    Vector2 grip() const;
    void restore_drum(double speed);
    int64_t heat_step(int64_t heat, int64_t elapsed, int64_t heating, int64_t rate, int64_t limit) const;
    Vector2 cushion_step(Vector2 state, double impulse_moment, double dt) const;
    Vector3 pit_force(Vector3 offset, Vector3 velocity, double mass, bool at_lip) const;
    bool clears_jamb(double base_z, double axis_z, double half_width,
                     const PackedVector2Array &profile) const;
    PackedVector3Array door_lip(Vector3 offset, Vector3 axis, Vector3 velocity, Vector3 spin,
                                double mass, double inward) const;
    Vector2 guide_step(double dt, double speed, double mass, double radius, double inertia,
                       double band_speed, double clearance, int64_t section);
    Vector2 impact(double speed, double other_speed, double mass, double other_mass,
                   double projection, double other_projection) const;
    bool approaching(Vector3 start, Vector3 end, Vector3 other, double diameter) const;
    double pin_clearance(Vector3 local, double radius, const PackedVector2Array &profile) const;
    double path_length(const PackedVector3Array &path, int64_t index) const;
    Vector3 path_point(const PackedVector3Array &path, double distance) const;
    Vector3 hinge_step(double position, double goal, double remaining) const;
    PackedFloat64Array pin_roll(Vector4 state, Vector4 body, Vector3 motion, Vector3 material,
                               const PackedVector2Array &profile, double axis_x, double dt, bool lifting) const;
    Basis pin_orientation(Basis axis, double phase, double tilt, double yaw) const;
    Transform3D band_pose(Basis axis, Vector3 center, Vector3 slot, const PackedFloat64Array &trial,
                          double yaw, bool lateral, bool recoil) const;
    Vector3 convey(Vector3 start, Vector3 end, double speed, double dt) const;
    Vector3 pin_traction(Vector3 motion, Vector3 velocity, double speed, double mass, double gravity) const;
    Basis band_heading(Basis incoming) const;
    Vector3 band_spin(Vector3 axis, double spin, double pitch_rate, double yaw_rate) const;
};

} // namespace godot
