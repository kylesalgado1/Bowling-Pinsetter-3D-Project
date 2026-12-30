#include "ball.hpp"

#include <godot_cpp/core/class_db.hpp>

namespace godot {
namespace {
gs::Vec from(Vector3 v) { return {v.x, v.y, v.z}; }
Vector3 to(gs::Vec v) { return Vector3(v.x, v.y, v.z); }
gs::Turn from(const Basis &b) {
    return {from(b.get_column(0)), from(b.get_column(1)), from(b.get_column(2))};
}
} // namespace

void GsBall::_bind_methods() {
    ClassDB::bind_method(D_METHOD("setup", "mass", "radius", "mean_moment", "differential", "grip", "uptake"), &GsBall::setup);
    ClassDB::bind_method(D_METHOD("core_moment"), &GsBall::core_moment);
    ClassDB::bind_method(D_METHOD("grip", "spin", "direction"), &GsBall::grip);
    ClassDB::bind_method(D_METHOD("lane_impulse", "basis", "velocity", "spin", "mu", "dt"), &GsBall::lane_impulse);
    ClassDB::bind_method(D_METHOD("rolling_scale", "velocity", "spin", "drag", "dt"), &GsBall::rolling_scale);
    ClassDB::bind_method(D_METHOD("roll_on_boards", "state", "oil", "x", "distance", "half_width", "length", "drag"),
                         &GsBall::roll_on_boards);
    ClassDB::bind_method(D_METHOD("roll_elsewhere", "state", "drag"), &GsBall::roll_elsewhere);
    ClassDB::bind_method(D_METHOD("preview", "oil", "at", "velocity", "spin", "foul_z", "head_z", "half_width",
                                 "length", "drag", "linear_damping", "angular_damping"), &GsBall::preview);
    ClassDB::bind_method(D_METHOD("wipe"), &GsBall::wipe);
    ClassDB::bind_method(D_METHOD("skin_changes"), &GsBall::skin_changes);
    ClassDB::bind_method(D_METHOD("skin_image"), &GsBall::skin_image);
}

void GsBall::setup(double mass, double radius, double mean_moment, double differential, double grip, double uptake) {
    ERR_FAIL_COND(mass <= 0 || radius <= 0 || mean_moment <= 0 || differential < 0);
    ball.mass = mass;
    ball.radius = radius;
    ball.grip = grip;
    ball.uptake = uptake;
    ball.core(mean_moment, differential);
}

Vector3 GsBall::core_moment() const {
    return to(ball.moment);
}

Basis GsBall::grip(Vector3 spin, Vector3 direction) const {
    const auto t = gs::grip(from(spin), from(direction));
    return Basis(to(t.x), to(t.y), to(t.z)).orthonormalized();
}

Vector3 GsBall::lane_impulse(Basis basis, Vector3 velocity, Vector3 spin, double mu, double dt) const {
    return ball.mass > 0 ? to(ball.impulse(from(basis), from(velocity), from(spin), mu, dt)) : Vector3();
}

double GsBall::rolling_scale(Vector3 velocity, Vector3 spin, double drag, double dt) const {
    velocity.y = 0;
    const double speed = std::max(double(velocity.length()), spin.length() * ball.radius);
    return speed > 0 ? std::clamp(1.0 - drag * dt / speed, 0.0, 1.0) : 0;
}

void GsBall::roll_on_boards(PhysicsDirectBodyState3D *state, const Ref<GsBodies> &oil, double x, double distance,
                            double half_width, double length, double drag) {
    if (!state || oil.is_null() || ball.mass <= 0) {
        return;
    }
    auto velocity = from(state->get_linear_velocity());
    auto spin = from(state->get_angular_velocity());
    const auto turn = from(state->get_transform().basis);
    ball.step(turn, velocity, spin, x, distance, gs::Lane{half_width, length}, oil->film_cells(), skin, drag, state->get_step());
    // Jolt keeps the mean moment for its impacts. Give it the resulting
    // motion and let it carry the ball on.
    state->set_linear_velocity(to(velocity));
    state->set_angular_velocity(to(spin));
    ++changes;
}

// Gutters, floors, rods and rails: rolling resistance alone. Reduce both
// speeds together so drag cannot generate side slip.
void GsBall::roll_elsewhere(PhysicsDirectBodyState3D *state, double drag) const {
    if (!state) {
        return;
    }
    const auto velocity = state->get_linear_velocity();
    const auto spin = state->get_angular_velocity();
    const double scale = rolling_scale(velocity, spin, drag, state->get_step());
    state->set_linear_velocity(velocity * Vector3(scale, 1, scale));
    state->set_angular_velocity(spin * scale);
}

PackedVector3Array GsBall::preview(const Ref<GsBodies> &oil, Vector3 at, Vector3 velocity, Vector3 spin,
                                   double foul_z, double head_z, double half_width, double length, double drag,
                                   double linear_damping, double angular_damping) const {
    constexpr double dt = 1.0 / 120.0;
    PackedVector3Array points;
    points.append(at);
    if (oil.is_null() || ball.mass <= 0 || half_width <= 0) {
        return points;
    }
    // Work on copies. A guide takes no oil and leaves none.
    std::vector<float> film(gs::Lane::boards * gs::Lane::rows);
    const auto &worn = oil->film();
    if (!worn.is_empty()) {
        std::copy(worn.ptr(), worn.ptr() + worn.size(), film.begin());
    }
    gs::Skin clean;
    const gs::Lane lane{half_width, length};
    auto turn = gs::grip(from(spin), from(velocity));
    auto p = from(at), v = from(velocity), w = from(spin);
    for (int i = 0; i < 960; ++i) { // eight seconds, even for a stalled ball
        ball.step(turn, v, w, p.x, foul_z - p.z, lane, film.data(), clean, drag, dt);
        v = v * (1.0 - dt * linear_damping);
        w = w * (1.0 - dt * angular_damping);
        const auto next = p + v * dt;
        if (next.z <= head_z && next.z < p.z) {
            points.append(to(p + (next - p) * ((head_z - p.z) / (next.z - p.z))));
            break;
        }
        if (std::abs(next.x) >= half_width && next.x != p.x) {
            const double edge = std::copysign(half_width, next.x);
            points.append(to(p + (next - p) * ((edge - p.x) / (next.x - p.x))));
            break;
        }
        if (i % 6 == 0) {
            points.append(to(next));
        }
        turn = turn.turned(w * dt);
        p = next;
    }
    return points;
}

void GsBall::wipe() {
    std::fill(skin.oil.begin(), skin.oil.end(), 0.0f);
    ++changes;
}

int64_t GsBall::skin_changes() const {
    return changes;
}

// Square root of the film, so that a thin ring still shows in eight bits.
PackedByteArray GsBall::skin_image() const {
    PackedByteArray bytes;
    bytes.resize(skin.oil.size());
    auto *out = bytes.ptrw();
    for (size_t i = 0; i < skin.oil.size(); ++i) {
        out[i] = uint8_t(255 * std::sqrt(std::clamp(skin.oil[i], 0.0f, 1.0f)) + .5f);
    }
    return bytes;
}

} // namespace godot
