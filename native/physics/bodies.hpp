#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>

namespace godot {

// One film per lane, shared by the delivery ball and loose balls. All distances
// in metres. GsBall works on the film where a ball touches the boards.
class GsBodies : public RefCounted {
    GDCLASS(GsBodies, RefCounted)

    PackedFloat32Array wear;

protected:
    static void _bind_methods();

public:
    PackedFloat32Array get_wear() const;
    void set_wear(const PackedFloat32Array &values);
    double friction(double x, double distance, double half_width, double length, double cover) const;
    double ball_moment(double pounds, double mass, double radius) const;
    Vector3 release_spin(Vector3 direction, double rpm, double rotation, double tilt) const;
    PackedVector3Array pin_hull(const PackedVector2Array &profile, int first, int last) const;
    // The cells for a ball that takes oil from them or leaves oil on them.
    float *film_cells();
    const PackedFloat32Array &film() const { return wear; }
};

// A moving grip is the pivot. Several absolute targets within one physics
// tick all start from the last completed sample, including contact retries.
class GsPinSupport : public RefCounted {
    GDCLASS(GsPinSupport, RefCounted)

    struct Sample {
        Transform3D mount;
        Vector3 velocity, turn, tilt, rate;
    };
    Sample previous, current;
    int64_t tick = -1;
    Vector3 pivot, gravity;
    double lever = 0, mass_over_inertia = 0, inverse_inertia = 0;
    bool slipping = false;

protected:
    static void _bind_methods();

public:
    void setup(double height, double cog, double mass, double moment, Vector3 gravity);
    Transform3D advance(Transform3D target, double dt, int64_t frame, Vector3 impact, double limit);
    Transform3D pose(double fraction) const;
    Transform3D stop_at(double fraction);
    Transform3D set_down(double floor);
    bool slipped() const;
    Vector3 release_velocity() const;
    Vector3 release_spin() const;
};

} // namespace godot
