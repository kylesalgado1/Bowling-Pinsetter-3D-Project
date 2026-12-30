#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <array>

namespace godot {

// One dynamical constraint per transported pin. The scene supplies measured
// poses and tests the proposed hull in Jolt. Never retain a body or callback.
class GsTransfer : public RefCounted {
    GDCLASS(GsTransfer, RefCounted)

    struct Run {
        Vector3 from, to, tangent, heading;
        double length;
        bool chute;
    };
    std::array<Run, 4> runs;
    int count = 0, index = 0;
    double half = .1905, mass = 1.588, inertia = .0133, g = 9.8;
    double travel = 0, speed = 0, slip = 0, force = 0;
    bool on_belts = false;
    Vector2 belly;
    double axial_inertia = 0, axial_speed = 0;
    Vector3 offset, drift, velocity, spin;
    Transform3D pose;
    bool caught = false, missed = false;
    void segment(Vector3 target, Basis axis, bool chute);
    double traction(double dt, double belt, double mu);
    Vector3 steer(const Run &run, double dt, double belt, double mu) const;

protected:
    static void _bind_methods();

public:
    // Geometry and inertial properties are in SI units.
    void setup(double height, double kg, double moment, double gravity, double initial);
    void set_roller(Vector2 ring, double moment, double omega);
    void set_speed_m_s(double value) { speed = value; }
    void set_spin_rad_s(double omega) { axial_speed = omega; }
    Vector3 angular_velocity(Basis before, Basis after, double dt) const;
    Vector3 center_velocity(Transform3D before, Transform3D after, Vector3 cog, double dt) const;
    void impact_at(Vector3 impulse, Vector3 point, Vector3 cog);
    PackedVector3Array upper_impact(Transform3D a, Transform3D b, Vector3 va, Vector3 vb,
                                   Vector3 wa, Vector3 wb, const PackedVector2Array &profile,
                                   Vector4 body, Vector2 material, bool fixed_b) const;
    Vector2 roll_step(Transform3D from, Transform3D to, Vector3 surface, Vector2 ring,
                      double omega, double moment, double traction_n, double dt) const;
    Basis rolled(Basis from, Basis to, double angle) const;
    void guide(Transform3D start, Transform3D bow, Transform3D receiver, bool holder,
               const PackedVector3Array &stock, double diameter);
    void arrive(Vector3 incoming, Vector3 rotation);
    void impact(Vector3 impulse, Vector3 angular);
    Transform3D advance(Transform3D actual, double dt, double belt, double friction, const Callable &contact);
    double convey(double dt, double belt, double friction);
    void stop(double belt, double friction);
    bool arrived() const { return count > 0 && index == count && !missed; }
    bool jammed() const { return caught; }
    bool escaped() const { return missed; }
    double speed_m_s() const { return speed; }
    double slip_m_s() const { return slip; }
    double load_n() const { return force; }
    Vector3 release_velocity() const { return velocity + drift; }
    Vector3 release_spin() const { return spin + pose.basis.get_column(1) * axial_speed; }
    int receiver(Vector3 source, const PackedVector3Array &positions, int available) const;
};

} // namespace godot
