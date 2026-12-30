#include "overflow.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;

void GsOverflow::_bind_methods() {
    ClassDB::bind_method(D_METHOD("configure", "midpoints", "axes", "lip", "half_height", "cog", "kg",
                                 "transverse_inertia", "belt_friction", "incoming_speed"), &GsOverflow::configure);
    ClassDB::bind_method(D_METHOD("advance", "dt", "motor_on", "belt_speed", "gravity", "try_place"),
                         &GsOverflow::advance);
    ClassDB::bind_method(D_METHOD("powered"), &GsOverflow::powered);
    ClassDB::bind_method(D_METHOD("motion"), &GsOverflow::motion);
}

void GsOverflow::configure(const PackedVector3Array &midpoints, const Array &axes, int lip,
                           double half_height, double cog, double kg, double transverse_inertia,
                           double belt_friction, double incoming_speed) {
    guide.clear();
    index = 0;
    travel = speed = slip = blocked = 0;
    if (midpoints.size() < 2 || midpoints.size() != axes.size() || half_height <= 0 || kg <= 0 || transverse_inertia <= 0) return;
    half = half_height;
    mass = kg;
    inertia = transverse_inertia;
    orientation = axes[0];
    spin = Vector3();
    friction = std::max(0., belt_friction);
    guide.reserve(midpoints.size());
    for (int i = 1; i < midpoints.size(); ++i) {
        const Vector3 a = midpoints[i - 1], b = midpoints[i];
        const Basis start = axes[i - 1], finish = axes[i];
        // The guide constrains the two ends. Its frame has no purchase
        // on the printed face about the pin's long axis.
        const auto heading = start.get_column(1).normalized();
        const auto exit = finish.get_column(1).normalized();
        const double angle = heading.angle_to(exit);
        auto normal = heading.cross(exit).normalized();
        if (normal.is_zero_approx() && angle > 1.)
            normal = start.get_column(0).normalized();
        // Raising one end off the band costs energy even if the midpoint
        // barely moves. Use a work coordinate with K = m * speed² / 2.
        const Vector3 dc = b - a + (finish.get_column(1) - start.get_column(1)) * (cog - half);
        const double length = std::sqrt(dc.length_squared() + transverse_inertia / kg * angle * angle);
        if (length < 1e-7) continue;
        const double swept = std::max(double(a.distance_to(b)), angle * half);
        guide.push_back({a, (b - a) / length, heading, normal * (angle / length),
                         length, length / swept, -dc.y / length, i <= lip});
    }
    // The pin crossing the last ejector is already moving on the belt.
    // A hand-fed pin in the sleeve starts at rest even on a running lane.
    if (powered()) speed = std::max(0., incoming_speed) * guide.front().scale;
}

bool GsOverflow::powered() const {
    return index < guide.size() && guide[index].driven;
}

Vector4 GsOverflow::motion() const {
    // Effective kinetic speed (m/s), belt slip (m/s), time in contact
    // with an obstruction (s), distance accepted on this span (m).
    return Vector4(speed, slip, blocked, travel);
}

bool GsOverflow::advance(double dt, bool motor_on, double belt_speed, double gravity, const Callable &try_place) {
    if (guide.empty() || !try_place.is_valid()) return false;
    const double belt = motor_on ? std::max(0., belt_speed) : 0.;
    const double g = std::max(0., gravity);
    // Estimated preload per side of a pin between the twin belts, sleeve
    // sliding resistance, and travel ceiling for the soft sleeve and hem.
    constexpr double preload_n = 24., sleeve_drag = .045, limit = 2.5;
    while (dt > 1e-10 && index < guide.size()) {
        const Span &s = guide[index];
        if (s.driven && belt == 0) {
            // The drive brake holds the belt. A pin beyond the lip
            // continues to descend with the distributor switched off.
            speed = slip = 0;
            spin = Vector3();
            return false;
        }
        // At most 5.21 mm of translation or angular tip travel per query.
        double h = std::min(dt, 1. / 480.);
        const double cap = limit * s.scale;
        const double v = std::min(speed, cap);
        double next = v + g * s.descent * h;
        if (s.driven) {
            // Friction must both overcome the grade and entrain the pin.
            // On binding or restart, finite traction permits belt slip.
            const double dv = friction * (g + 2. * preload_n / mass) * h;
            next += std::clamp(belt * s.scale - next, -dv, dv);
        } else {
            next -= sleeve_drag * g * std::sqrt(std::max(0., 1. - s.descent * s.descent)) * h;
        }
        next = std::clamp(next, 0., cap);
        const double step = .5 * (v + next) * h;
        if (step == 0) {
            speed = 0;
            slip = s.driven ? belt : 0.;
            return false;
        }
        const double left = s.length - travel;
        const bool at_end = step >= left;
        if (at_end) {
            // Spend only the time to reach the joint and preserve the
            // remaining interval for the next constraint, even at the lip.
            next = std::sqrt(std::max(0., v * v + 2. * (next - v) * left / h));
            h = 2. * left / (v + next);
        }
        // Opposing contacts at the two ends deflect the sleeve. Integrate
        // their damped couple against the transverse moment of inertia.
        // The guide can change curvature at a joint without resetting spin.
        const double distance = at_end ? s.length : travel + step;
        const double bend = s.curvature.length();
        const auto guide_axis = [&](double at) {
            return bend > 1e-7 ? s.heading.rotated(s.curvature / bend, bend * at) : s.heading;
        };
        const auto axis = orientation.get_column(1);
        const auto relative = (s.curvature * v - spin).slide(axis);
        constexpr double stiffness = 3000.; // N/m per end, estimated
        const double k = 2. * stiffness * half * half;
        const auto couple = axis.cross(guide_axis(travel)) * k + relative * (2. * std::sqrt(k * inertia));
        auto next_spin = spin + couple.limit_length(2. * preload_n * half) * (h / inertia);
        const auto rotation = (spin + next_spin) * (.5 * h);
        auto trial = orientation;
        if (rotation.length_squared() > 1e-14)
            trial = (Basis(rotation.normalized(), rotation.length()) * orientation).orthonormalized();
        // Stop outward motion against the backing, allowing 2 mm of
        // compression at each end before the unilateral constraint binds.
        const auto bearing = guide_axis(distance);
        const auto tip = trial.get_column(1);
        const double penetration = tip.angle_to(bearing) - .002 / half;
        if (penetration > 0.) {
            const auto n = tip.cross(bearing).normalized();
            trial = (Basis(n, penetration) * trial).orthonormalized();
            next_spin += n * std::max(0., double((s.curvature * next - next_spin).dot(n)));
        }
        const Transform3D pose(trial, s.origin + s.tangent * distance - trial.get_column(1) * half);
        if (!bool(try_place.call(pose))) {
            // Inelastic stop at the last non-penetrating pose. Never bank
            // unused time, motor travel or falling speed behind a blockage.
            speed = 0;
            spin = Vector3();
            slip = s.driven ? belt : 0.;
            blocked += dt;
            return false;
        }
        blocked = 0;
        orientation = trial;
        spin = next_spin.slide(orientation.get_column(1));
        speed = next;
        slip = s.driven ? belt - speed / s.scale : 0.;
        travel = at_end ? 0. : travel + step;
        if (at_end) ++index;
        dt -= h;
    }
    return index == guide.size();
}
