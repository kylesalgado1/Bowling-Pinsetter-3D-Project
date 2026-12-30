#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <vector>

namespace godot {

// A guided pin on the outer belts and in the flexible overflow sleeve.
// Each body has its own state. No scene references survive a step.
class GsOverflow : public RefCounted {
    GDCLASS(GsOverflow, RefCounted)

    struct Span {
        Vector3 origin, tangent, heading, curvature;
        double length, scale, descent;
        bool driven;
    };
    std::vector<Span> guide;
    size_t index = 0;
    Basis orientation;
    Vector3 spin;
    double half = 0, mass = 0, inertia = 0, friction = 0;
    double travel = 0, speed = 0, slip = 0, blocked = 0;

protected:
    static void _bind_methods();

public:
    void configure(const PackedVector3Array &midpoints, const Array &axes, int lip,
                   double half_height, double cog, double kg, double transverse_inertia,
                   double belt_friction, double incoming_speed);
    bool advance(double dt, bool motor_on, double belt_speed, double gravity, const Callable &try_place);
    bool powered() const;
    Vector4 motion() const;
};

} // namespace godot
