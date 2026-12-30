#include "bodies.hpp"
#include "ball_model.hpp"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <numbers>

namespace godot {
namespace {
constexpr double tau = 2.0 * std::numbers::pi;
} // namespace

void GsBodies::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_wear"), &GsBodies::get_wear);
    ClassDB::bind_method(D_METHOD("set_wear", "values"), &GsBodies::set_wear);
    ClassDB::bind_method(D_METHOD("friction", "x", "distance", "half_width", "length", "cover"), &GsBodies::friction);
    ClassDB::bind_method(D_METHOD("ball_moment", "pounds", "mass", "radius"), &GsBodies::ball_moment);
    ClassDB::bind_method(D_METHOD("release_spin", "direction", "rpm", "rotation", "tilt"), &GsBodies::release_spin);
    ClassDB::bind_method(D_METHOD("pin_hull", "profile", "first", "last"), &GsBodies::pin_hull);
}

PackedFloat32Array GsBodies::get_wear() const {
    return wear;
}

void GsBodies::set_wear(const PackedFloat32Array &values) {
    if (values.is_empty() || values.size() == gs::Lane::boards * gs::Lane::rows) {
        wear = values;
    }
}

float *GsBodies::film_cells() {
    if (wear.is_empty()) {
        wear.resize(gs::Lane::boards * gs::Lane::rows);
        wear.fill(0.0f);
    }
    return wear.ptrw();
}

double GsBodies::friction(double x, double distance, double half_width, double length, double cover) const {
    if (distance < 0 || half_width <= 0) {
        return gs::dry_mu * cover;
    }
    const gs::Lane lane{half_width, length};
    const double worn = wear.is_empty() ? 0.0 : wear[lane.cell(x, distance)];
    return (gs::dry_mu + (gs::oil_mu - gs::dry_mu) * gs::Lane::film(lane.dressed(x, distance), worn)) * cover;
}

double GsBodies::ball_moment(double pounds, double mass, double radius) const {
    // Mean moment of the core. Keep the existing house-ball inertia range.
    const double factor = std::lerp(0.43, 0.37, std::clamp((pounds - 6.0) / 10.0, 0.0, 1.0));
    return mass * radius * radius * factor;
}

Vector3 GsBodies::release_spin(Vector3 direction, double rpm, double rotation, double tilt) const {
    const Vector3 up(0, 1, 0);
    const auto axis = up.cross(direction) * std::cos(rotation) + direction * std::sin(rotation);
    return (axis * std::cos(tilt) + up * std::sin(tilt)) * (rpm * tau / 60.0);
}

PackedVector3Array GsBodies::pin_hull(const PackedVector2Array &profile, int first, int last) const {
    // Three hulls on the same body leave the waist free. Use exactly the
    // rings of the imported pin, including a single vertex at the crown.
    constexpr int sides = 16;
    PackedVector3Array points;
    if (first < 0 || last >= profile.size() || first > last) {
        return points;
    }
    for (int i = first; i <= last; ++i) {
        const Vector2 ring = profile[i];
        for (int side = 0; side < sides; ++side) {
            const double angle = side * tau / sides;
            points.append(Vector3(std::cos(angle) * ring.y, ring.x, std::sin(angle) * ring.y));
            if (ring.y == 0) {
                break;
            }
        }
    }
    return points;
}

void GsPinSupport::_bind_methods() {
    ClassDB::bind_method(D_METHOD("setup", "height", "cog", "mass", "moment", "gravity"), &GsPinSupport::setup);
    ClassDB::bind_method(D_METHOD("advance", "target", "dt", "frame", "impact", "limit"), &GsPinSupport::advance);
    ClassDB::bind_method(D_METHOD("pose", "fraction"), &GsPinSupport::pose);
    ClassDB::bind_method(D_METHOD("stop_at", "fraction"), &GsPinSupport::stop_at);
    ClassDB::bind_method(D_METHOD("set_down", "floor"), &GsPinSupport::set_down);
    ClassDB::bind_method(D_METHOD("slipped"), &GsPinSupport::slipped);
    ClassDB::bind_method(D_METHOD("release_velocity"), &GsPinSupport::release_velocity);
    ClassDB::bind_method(D_METHOD("release_spin"), &GsPinSupport::release_spin);
}

void GsPinSupport::setup(double height, double cog, double mass, double moment, Vector3 g) {
    tick = -1;
    slipping = false;
    pivot = Vector3(0, height, 0);
    gravity = g;
    lever = cog - height;
    inverse_inertia = 1.0 / std::max(1e-8, moment + mass * lever * lever);
    mass_over_inertia = mass * inverse_inertia;
}

Transform3D GsPinSupport::advance(Transform3D target, double dt, int64_t frame, Vector3 impact, double limit) {
    constexpr double frequency = tau * 4.5;
    constexpr double damping_ratio = 0.56;
    constexpr double stop = 0.055;
    constexpr double rate_limit = 1.9;
    slipping = false;
    if (tick < 0 || frame > tick + 1 || dt <= 0 || dt > 0.04) {
        tick = frame;
        previous = current = Sample{target, {}, {}, {}, {}};
        return target;
    }
    if (frame != tick) {
        tick = frame;
        previous = current;
    }
    current = Sample{target, {}, {}, {}, {}};
    if (impact == Vector3() && previous.mount == target && previous.tilt == Vector3() &&
        previous.rate == Vector3() && previous.turn == Vector3() && previous.velocity == Vector3()) {
        return target;
    }
    const auto axis = target.basis.get_column(1).normalized();
    const auto old_axis = previous.mount.basis.get_column(1).normalized();
    const auto travel = target.xform(pivot) - previous.mount.xform(pivot);
    if (travel.length_squared() > 0.06 * 0.06 || old_axis.dot(axis) < 0.95) {
        return target; // transfer or service reset, no inherited velocity
    }
    current.velocity = travel / dt;
    current.turn = old_axis.cross(axis) / dt;
    auto tilt = previous.tilt.slide(axis);
    const auto arm = axis * lever;
    const auto change = tilt.cross(arm);
    const auto velocity_change = current.velocity - previous.velocity;
    auto rate = previous.rate + impact * inverse_inertia - (current.turn - previous.turn);
    rate -= (arm + change).cross(velocity_change) * mass_over_inertia;
    rate += (change.cross(gravity) * mass_over_inertia - tilt * frequency * frequency) * dt;
    rate /= 1.0 + 2.0 * damping_ratio * frequency * dt;
    rate = rate.slide(axis).limit_length(rate_limit);
    tilt += rate * dt;
    if (tilt.length_squared() > stop * stop) {
        tilt = tilt.limit_length(stop);
        rate = rate.slide(tilt.normalized());
    }
    if (tilt.length_squared() < 0.00002 * 0.00002 && rate.length_squared() < 0.0006 * 0.0006) {
        tilt = rate = Vector3();
    }
    current.tilt = tilt;
    current.rate = rate;
    // Only a measured transverse impact can force an otherwise closed
    // grip. A commanded stroke, reset or shovel cannot trip this latch.
    slipping = limit > 0 && impact.slide(axis).length() > limit;
    return pose(1.0);
}

Transform3D GsPinSupport::pose(double fraction) const {
    const auto &target = current.mount;
    const double angle = current.tilt.length();
    if (angle == 0 || fraction <= 0) {
        return target;
    }
    const Basis basis = Basis(current.tilt / angle, angle * fraction) * target.basis;
    return Transform3D(basis, target.xform(pivot) - basis.xform(pivot));
}

Transform3D GsPinSupport::stop_at(double fraction) {
    const auto outward = current.tilt.normalized();
    current.rate -= outward * std::max(0.0, double(current.rate.dot(outward)));
    current.tilt *= fraction;
    return pose(1.0);
}

// At release the sole can already be bearing on the deck. A supporting
// plane absorbs downward motion only at contact. Preserve transverse
// position, tilt, and momentum for a displaced or still moving grip.
Transform3D GsPinSupport::set_down(double floor) {
    auto body = pose(1.);
    const auto axis = body.basis.get_column(1).normalized();
    constexpr double sole_radius = .02579, contact_gap = .001;
    const double gap = body.origin.y - floor - sole_radius * std::sqrt(std::max(0., 1. - axis.y * axis.y));
    if (axis.y > .9 && gap <= contact_gap && gap >= -.015) {
        body.origin.y -= gap;
        const auto v = release_velocity();
        if (v.y < 0) current.velocity.y -= v.y;
        // Reject numerical chatter at the bottom of the imported tracks.
        if (current.velocity.length_squared() < 1e-9) current.velocity = {};
        if (release_spin().length_squared() < 1e-8) current.rate = current.turn = {};
    }
    return body;
}

bool GsPinSupport::slipped() const {
    return slipping;
}

Vector3 GsPinSupport::release_velocity() const {
    const auto arm = pose(1.0).basis.get_column(1).normalized() * lever;
    return current.velocity + release_spin().cross(arm);
}

Vector3 GsPinSupport::release_spin() const {
    return current.turn + current.rate;
}

} // namespace godot
