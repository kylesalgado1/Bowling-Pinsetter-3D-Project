#pragma once

#include "ball_model.hpp"
#include "bodies.hpp"

#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

namespace godot {

// One bowling ball: its weight block and the oil on its cover. Jolt moves the
// body and resolves every impact. This adds what happens where it meets the
// boards. ball_model.hpp has the physics, ball_test.cpp checks it.
class GsBall : public RefCounted {
    GDCLASS(GsBall, RefCounted)

    gs::Ball ball;
    gs::Skin skin;
    int64_t changes = 0;

protected:
    static void _bind_methods();

public:
    void setup(double mass, double radius, double mean_moment, double differential, double grip, double uptake);
    Vector3 core_moment() const;
    Basis grip(Vector3 spin, Vector3 direction) const;
    Vector3 lane_impulse(Basis basis, Vector3 velocity, Vector3 spin, double mu, double dt) const;
    double rolling_scale(Vector3 velocity, Vector3 spin, double drag, double dt) const;
    void roll_on_boards(PhysicsDirectBodyState3D *state, const Ref<GsBodies> &oil, double x, double distance,
                        double half_width, double length, double drag);
    void roll_elsewhere(PhysicsDirectBodyState3D *state, double drag) const;
    PackedVector3Array preview(const Ref<GsBodies> &oil, Vector3 at, Vector3 velocity, Vector3 spin,
                               double foul_z, double head_z, double half_width, double length, double drag,
                               double linear_damping, double angular_damping) const;
    void wipe();
    int64_t skin_changes() const;
    PackedByteArray skin_image() const;
};

} // namespace godot
