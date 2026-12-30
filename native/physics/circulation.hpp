#pragma once

#include "chain.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <optional>
#include <vector>

namespace godot {

// One instance per mounted elevator. No scene pointers or independent clock.
class GsCirculation : public RefCounted {
    GDCLASS(GsCirculation, RefCounted)

    struct Flight {
        Transform3D rest;
        double s;
        double angle;
        int link;
    };
    std::vector<Flight> flights;
    mutable gs::ElevatorChain chain;
    mutable std::optional<double> solved_at;
    int chain_tension = 2;
    double payload_kg = 0.;
    PackedVector2Array cam;
    Vector2 upper, lower, ec;
    double length = 4.0005, pitch = 0.28575;
    double omega = 0, slack = 0;
    double loop(double s) const;
    double phase(double advance) const;
    void solve(double advance) const;

protected:
    static void _bind_methods();

public:
    void configure(Vector2 top, Vector2 bottom, double gear_radius, double path_length,
                   double spacing, Vector2 switch_window, const PackedVector2Array &keys);
    void add_flight(const Transform3D &rest, double s, double angle_deg);
    void set_payloads(double advance, const PackedFloat32Array &kg, int tension);
    PackedVector2Array link_points(double advance) const;
    PackedVector2Array link_loads(double advance) const;
    double peak_tension(double advance) const;
    PackedFloat32Array link_buffer(double advance) const;
    Vector4 sprockets(double advance) const;
    Vector2 path(double s) const;
    double attitude(double s) const;
    Vector3 axle(int index, double advance) const;
    Transform3D flight_pose(int index, double advance) const;
    Vector3 seat(double s, double x) const;
    int pickup(double advance, int excluded) const;
    int crossings(double start, double end) const;
    bool contact(double advance) const;
    Vector4 drive(double dt, bool powered, bool locked, bool coupled, bool blocked,
                  double carried_kg, double wear, double belt_slip, double drag, int tension);
    double chain_travel(double dt, double ratio, int tension);
    Vector2 state() const;
    void restore(Vector2 saved);
    Vector2 swing(Vector2 motion, double target, double limit, double hz_rad, double dt) const;
    Vector3 rod(double lift, double speed, double target, double inertia, double frequency,
                double low, double high) const;
    Vector3 reaction(Vector3 compression, Vector3 velocity) const;
    double lift_force(double speed, double mass, double gravity) const;
    int station(const PackedVector3Array &positions, int excluded, Vector3 midpoint,
                Vector3 approach, double center, double reach) const;
};

} // namespace godot
