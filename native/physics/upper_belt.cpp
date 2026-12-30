#include "upper_belt.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr Vector3 up(0, 1, 0);
constexpr Vector3 forward(0, 0, 1);
constexpr double hull_step = .005;
constexpr double contact_step = .001;
constexpr double max_step_time = 1. / 240.;
constexpr double epsilon = 1e-8;
Vector3 axis(const Transform3D &pose) { return pose.basis.get_column(1); }
}

void GsUpperBelt::_bind_methods() {
#define BIND(m, ...) ClassDB::bind_method(D_METHOD(#m __VA_OPT__(,) __VA_ARGS__), &GsUpperBelt::m)
    BIND(advance, "motor", "actual", "path", "drive", "body", "rings", "fork", "support",
         "seat", "blade", "contact", "commit");
    BIND(arrive, "linear", "angular");
    BIND(linear, "speed");
    BIND(angular, "axis", "spin");
    BIND(react, "axis", "before", "after", "w_before", "w_after", "speed");
    BIND(clear_pressure);
    BIND(set_side_load, "load");
    BIND(pressure, "rear", "front", "normal", "drive", "settle", "exposed");
    BIND(stop);
#undef BIND
}

void GsUpperBelt::arrive(Vector3 linear, Vector3 angular) {
    moving = true;
    velocity = linear;
    rotation = angular;
}

Vector3 GsUpperBelt::linear(double speed) const {
    return moving ? velocity : forward * speed;
}

Vector3 GsUpperBelt::angular(Vector3 unit, double spin) const {
    return moving ? rotation.slide(unit) + unit * spin : unit * spin;
}

Vector2 GsUpperBelt::react(Vector3 unit, Vector3 before, Vector3 after, Vector3 w_before,
                          Vector3 w_after, double speed) {
    const auto dv = after - before;
    // Only the transverse part of a push can unload the side of the
    // pin. Compare kinetic energy with the estimated breakaway speed.
    if (dv.z > 0.) {
        const double across = dv.dot(up.cross(unit).normalized()) / .12;
        side_load = std::max(0., side_load - across * across);
    }

    moving = true;
    velocity = after;
    rotation = w_after;
    // The cords support the vertical component. Preserve recoil along
    // the drive, including backwards motion after an elastic collision.
    return {real_t(speed + dv.z), w_after.dot(unit)};
}

void GsUpperBelt::stop() {
    moving = false;
    velocity = rotation = Vector3();
}

void GsUpperBelt::clear_pressure() {
    held = side_speed = 0.;
}

// Count only loaded, arrested contact. Moving together in a queue is
// harmless. The two contact points must stay within one cord radius.
// drive = dt, cord speed, coefficient of friction, gravity.
Vector2 GsUpperBelt::pressure(Vector3 rear, Vector3 front, Vector3 normal, Vector4 drive,
                             double settle, bool exposed) {
    constexpr double radius = .006;
    if (drive.x <= 0 || drive.y <= 0 || drive.z <= 0 || drive.w <= 0) {
        clear_pressure();
        return {};
    }
    if (held == 0. || rear.distance_to(rear_start) > radius || front.distance_to(front_start) > radius) {
        clear_pressure();
        rear_start = rear;
        front_start = front;
    }
    held += drive.x;
    // A trapped pair under the fin holds the count linkage. Further
    // out the cords have no enclosing blade. Their continuing traction
    // loads the pin sideways along the contact normal until it can roll
    // over the outer cord. Limit the work to the moving belt's supply.
    if (!exposed) return {held >= settle ? 1.f : 0.f, 0.f};
    const double traction = drive.z * drive.w;
    const double fraction = std::clamp(double(normal.x), -1., 1.);
    side_speed += fraction * traction * drive.x;
    const double limit = std::min(double(drive.y), std::sqrt(2. * traction * drive.y * held));
    side_speed = std::clamp(side_speed, -limit, limit);
    const double lip = 2. * radius, half_spacing = .025;
    const double escape = 2. * drive.w * (lip + drive.z * half_spacing);
    if (side_speed * side_speed > escape)
        return {0.f, real_t(side_speed)};
    return {};
}

int GsUpperBelt::advance(const Ref<GsTransfer> &motor, Transform3D actual, Vector4 path,
                         Vector4 drive, Vector4 body, const PackedVector2Array &rings,
                         Vector2 fork, Vector4 support,
                         const Callable &seat, const Callable &blade,
                         const Callable &contact, const Callable &commit) {
    if (motor.is_null() || path.y <= 0 || path.z <= 0 || body.w <= 0 || rings.size() <= 14) return BLOCKED;
    const double gate = path.w, half = body.w, length = path.z;
    const double speed = drive.x, mu = drive.y, gravity = drive.w;
    const Vector2 ring = rings[5];
    const Vector3 mid = up * half, cog = up * body.z;
    const double center = fork.x, inner = fork.y;
    if (body.x <= 0 || support.z <= 0) return BLOCKED;
    // Support the lowest edge of the tilted body, including a crown
    // pressed downward by another pin. The belly alone can lose contact.
    const auto floor_at = [&](double y) {
        const double radius = std::sqrt(std::max(0., 1. - y * y));
        double height = 0.;
        for (const auto &section : rings)
            height = std::max(height, radius * section.y - y * section.x);
        return support.x - ring.y + height;
    };
    double run = support.w;
    double distance = path.x, omega = drive.z;
    double remaining = path.y;
    while (remaining > epsilon) {
        const double before = motor->speed_m_s();
        const double dt = std::min({remaining, max_step_time,
                                    hull_step / std::max({epsilon, std::abs(speed), std::abs(before)})});
        remaining -= dt;
        // Only apply traction while the body bears on the cords or
        // bridges the rear pulley. An airborne pin keeps its momentum.
        bool loaded = actual.origin.y <= floor_at(axis(actual).y) + .002;
        if (!loaded && seat.is_valid()) {
            auto probe = actual;
            probe.origin.y -= .003;
            const Transform3D contact_pose = seat.call(probe);
            loaded = contact_pose.origin.y > probe.origin.y;
        }
        const double friction = loaded ? std::clamp(mu, 0., 1.) : 0.;
        double travel = motor->convey(dt, speed, friction);
        // Sliding resistance inside the fork disappears as soon as
        // the crown clears it or the pin loses contact with the belt.
        if (loaded && side_load > 0. && distance < gate + half) {
            const double v = motor->speed_m_s();
            const double limit = .96 * gravity * side_load * dt;
            const double dv = -v * limit / std::max(.025 + limit, std::abs(v));
            motor->set_speed_m_s(v + dv);
            travel = .5 * (before + v + dv) * dt;
        }
        const double next = std::clamp(distance + travel, 0., length);
        const double step = next - distance;
        const Vector3 unit = axis(actual);
        const auto point = actual.xform(cog);
        auto v = velocity;
        auto w = rotation.slide(unit);
        // Estimate the compliant reactions of the two pairs of grooved
        // cords at the front and rear support patches. Each patch leaves
        // the common inlet independently. Only a physical blade contact
        // or a landing on an outgoing pair selects a side.
        const double arm = .5 * half;
        const double head = rings[14].x - body.z;
        const double load = body.x * gravity * friction;
        double force = 0., torque = 0.;
        for (const double r : {-arm, head}) {
            const auto lever = unit * r;
            const auto patch = point + lever;
            const double groove = patch.z >= support.y ? run : 0.;
            const double slip = (v + w.cross(lever)).x;
            const double gap = patch.x - (center + groove);
            // Effective lateral stiffness (N/m) and damping (N s/m)
            // estimated for a pin between the two round belts.
            const double max_force = 2.5 * load;
            const double reaction = std::clamp(-650. * gap - 42. * slip, -max_force, max_force);
            force += reaction;
            torque += lever.z * reaction;
        }
        // Longitudinal belt traction at the sole tips a standing service
        // pin onto the cords. The guide also resists a transverse heading.
        auto couple = unit.cross(-forward);
        if (couple.is_zero_approx() && unit.z > 0) couple = up;
        const double bearing = arm * load;
        const auto moment = couple * (2.0 * bearing) - w * (.32 * bearing);
        w += (moment + up * torque) * (dt / support.z);
        v.x += force * dt / body.x;
        v.y -= gravity * dt;
        const double angle = w.length() * dt;
        const auto b = angle > epsilon ? Basis(w.normalized(), angle) * actual.basis : actual.basis;
        const auto p = point + Vector3(v.x * dt, v.y * dt, step);
        Transform3D candidate(b, p - b.get_column(1) * body.z);
        // A returning pin can bridge a pulley or a closed bow above
        // the straight tangent. Ask the scene for those contacts only.
        const double floor = floor_at(b.get_column(1).y);
        candidate.origin.y = std::max(candidate.origin.y, real_t(floor));
        if (seat.is_valid()) candidate = seat.call(candidate);
        if (candidate.xform(cog).y > p.y) v.y = 0;
        double push = NAN;
        v.z = motor->speed_m_s();
        if (std::abs(next - gate) < 2 * half) {
            // Project only the closing speed at the actual fin contact.
            // n.xy is the planar normal, n.z its moment arm about Y.
            const Vector3 n = blade.call(candidate);
            if (n.x != 0) {
                const double inverse = (n.x * n.x + n.y * n.y) / body.x + n.z * n.z / support.z;
                const double closing = n.x * v.x + n.y * v.z + n.z * w.y;
                const double impulse = std::max(0., -closing) / inverse;
                v.x += impulse * n.x / body.x;
                v.z += impulse * n.y / body.x;
                w.y += impulse * n.z / support.z;
                // Resolve overlap without adding the projection to
                // velocity. A rejected trial commits no compression.
                const double lateral = n.x * n.x / body.x + n.z * n.z / support.z;
                bool clear = false;
                for (double dx = contact_step; dx <= inner; dx += contact_step) {
                    const double shift = contact_step / lateral;
                    auto origin = candidate.xform(cog);
                    origin.x += n.x * shift / body.x;
                    candidate.basis = Basis(up, n.z * shift / support.z) * candidate.basis;
                    candidate.origin = origin - axis(candidate) * body.z;
                    if (Vector3(blade.call(candidate)).x == 0) { clear = true; break; }
                }
                if (!clear) return BLOCKED;
                run = std::copysign(inner, n.x);
                push = std::copysign(std::abs(candidate.xform(mid).x - center), n.x);
            }
        }
        const auto trial = motor->roll_step(actual, candidate, forward * speed, ring,
                                            omega, body.y, load, dt);
        // The transverse increment is already part of the integrated
        // basis. Reconstructing it from two near-parallel axes can
        // discard the last fraction of a tick's rotation.
        candidate.basis = (candidate.basis * Basis(up, trial.x)).orthonormalized();
        const int hit = contact.call(candidate, next, dt);
        if (hit != MOVING) return hit;
        if (!bool(commit.call(candidate, next, trial, push))) return BLOCKED;
        velocity = v;
        motor->set_speed_m_s(v.z);
        rotation = w;
        moving = true;
        actual = candidate;
        omega = trial.y;
        distance = next;
        if (distance >= length - epsilon) return ARRIVED;
    }
    return MOVING;
}
