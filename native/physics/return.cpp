#include "return.hpp"
#include "motor.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>
#include <numbers>

namespace godot {
namespace {
constexpr double pi = std::numbers::pi;
constexpr double drum_radius = 0.105; // imported frame estimate
constexpr double target_rim_speed = 6.15;
constexpr double gravity = 9.81;
constexpr double pit_acceleration = gravity * 0.145;
constexpr double pit_terminal = 0.72;
constexpr double max_step = gs::tick;

double approach(double value, double target, double limit) {
    return value + std::clamp(target - value, -limit, limit);
}
} // namespace

void GsReturn::_bind_methods() {
    ClassDB::bind_method(D_METHOD("clears_jamb", "base_z", "axis_z", "half_width", "profile"),
                         &GsReturn::clears_jamb);
    ClassDB::bind_method(D_METHOD("drum_step", "dt", "powered", "locked"), &GsReturn::drum_step);
    ClassDB::bind_method(D_METHOD("grip"), &GsReturn::grip);
    ClassDB::bind_method(D_METHOD("restore_drum", "speed"), &GsReturn::restore_drum);
    ClassDB::bind_method(D_METHOD("heat_step", "heat", "elapsed", "heating", "rate", "limit"), &GsReturn::heat_step);
    ClassDB::bind_method(D_METHOD("cushion_step", "state", "impulse_moment", "dt"), &GsReturn::cushion_step);
    ClassDB::bind_method(D_METHOD("pit_force", "offset", "velocity", "mass", "at_lip"), &GsReturn::pit_force);
    ClassDB::bind_method(D_METHOD("door_lip", "offset", "axis", "velocity", "spin", "mass", "inward"),
                         &GsReturn::door_lip);
    ClassDB::bind_method(D_METHOD("guide_step", "dt", "speed", "mass", "radius", "inertia",
                                  "band_speed", "clearance", "section"), &GsReturn::guide_step);
    ClassDB::bind_method(D_METHOD("impact", "speed", "other_speed", "mass", "other_mass",
                                  "projection", "other_projection"), &GsReturn::impact);
    ClassDB::bind_method(D_METHOD("approaching", "start", "end", "other", "diameter"), &GsReturn::approaching);
    ClassDB::bind_method(D_METHOD("pin_clearance", "local", "radius", "profile"), &GsReturn::pin_clearance);
    ClassDB::bind_method(D_METHOD("path_length", "path", "index"), &GsReturn::path_length);
    ClassDB::bind_method(D_METHOD("path_point", "path", "distance"), &GsReturn::path_point);
    ClassDB::bind_method(D_METHOD("hinge_step", "position", "goal", "remaining"), &GsReturn::hinge_step);
    ClassDB::bind_method(D_METHOD("pin_roll", "state", "body", "motion", "material", "profile",
                                  "axis_x", "dt", "lifting"), &GsReturn::pin_roll);
    ClassDB::bind_method(D_METHOD("pin_orientation", "axis", "phase", "tilt", "yaw"), &GsReturn::pin_orientation);
    ClassDB::bind_method(D_METHOD("band_pose", "axis", "center", "slot", "trial", "yaw", "lateral", "recoil"),
                         &GsReturn::band_pose);
    ClassDB::bind_method(D_METHOD("convey", "start", "end", "speed", "dt"), &GsReturn::convey);
    ClassDB::bind_method(D_METHOD("pin_traction", "motion", "velocity", "speed", "mass", "gravity"),
                         &GsReturn::pin_traction);
    ClassDB::bind_method(D_METHOD("band_heading", "incoming"), &GsReturn::band_heading);
    ClassDB::bind_method(D_METHOD("band_spin", "axis", "spin", "pitch_rate", "yaw_rate"), &GsReturn::band_spin);
}

Vector4 GsReturn::drum_step(double dt, bool powered, bool locked) {
    // Explicit coupling. Sum the preceding tick's traction from every ball
    // under the SAME belt before stepping its rotor once for the whole pair.
    const auto step = gs::rotor(std::clamp(dt, 0.0, 1.0), omega, target_rim_speed / drum_radius,
                                245.0, 0.019, 0.35 + drum_radius * load_n, 1.7, powered, locked);
    omega = step.omega;
    load_n = squeeze = 0.0;
    return Vector4(omega * 30.0 / pi, step.torque, step.current, omega * drum_radius);
}

Vector2 GsReturn::grip() const { return Vector2(load_n, squeeze); }

void GsReturn::restore_drum(double speed) {
    omega = std::clamp(speed, 0.0, target_rim_speed * 1.1) / drum_radius;
    load_n = squeeze = 0.0;
}

int64_t GsReturn::heat_step(int64_t heat, int64_t elapsed, int64_t heating, int64_t rate, int64_t limit) const {
    // Preserve the original integer heat and exact split-step replay. Trip
    // deadlines and the AS latch remain with the paired controller.
    heating = std::clamp<int64_t>(heating, 0, std::max<int64_t>(0, elapsed));
    const auto warm = std::min(limit, heat + heating * rate);
    return std::max<int64_t>(0, warm - (elapsed - heating));
}

Vector2 GsReturn::cushion_step(Vector2 state, double impulse_moment, double dt) const {
    // The pit board swings rearward under a ball (+), forward under a
    // mechanic's kick (-). The shock damps both strokes at the same pivot.
    constexpr double inertia = 11.5, spring = 3300.0, damper = 310.0;
    constexpr double stop = 4.0 * pi / 180.0;
    double angle = state.x, rate = state.y + impulse_moment / inertia;
    for (double left = std::clamp(dt, 0.0, 1.0); left > 0.0; left -= max_step) {
        const double h = std::min(left, max_step);
        rate -= (spring * angle + damper * rate) * (h / inertia);
        angle += rate * h;
        if (std::abs(angle) >= stop) { angle = std::copysign(stop, angle); rate = 0.0; }
        // Seat at neutral on the unforced return, but allow a new impact
        // from the opposite side to drive the board through that point.
        if (impulse_moment == 0.0 && state.x * angle <= 0.0) return Vector2();
    }
    return Vector2(angle, rate);
}

Vector3 GsReturn::pit_force(Vector3 offset, Vector3 velocity, double mass, bool at_lip) const {
    offset.y = velocity.y = 0.0;
    auto force = offset * (pit_acceleration / std::max(0.08, double(offset.length())))
                 - velocity * (pit_acceleration / pit_terminal);
    if (at_lip) force.x = 185.0 * offset.x - 18.0 * velocity.x;
    return force * mass;
}

// Project each circular section onto the width of the door. Until the
// widest section clears the jamb the sheet still drives the pin past it.
bool GsReturn::clears_jamb(double base_z, double axis_z, double half_width,
                           const PackedVector2Array &profile) const {
    const double radial = std::sqrt(std::max(0., 1. - axis_z * axis_z));
    for (const auto ring : profile)
        if (std::abs(base_z + ring.x * axis_z) + radial * ring.y > half_width) return false;
    return !profile.is_empty();
}

// An end over the tapered edge rolls toward the ball door. Model the
// sheet and the lip before the door as compliant supports. The actual panel, other
// pins and channel walls still take the impacts in Jolt. Estimated SI values.
PackedVector3Array GsReturn::door_lip(Vector3 offset, Vector3 axis, Vector3 velocity, Vector3 spin,
                                     double mass, double inward) const {
    const double rise = std::clamp((.19 - inward * offset.x) * .25, 0., .020);
    const double height_error = offset.y - .060 + rise;
    const double support = std::clamp(mass * gravity + 650. * height_error - 35. * velocity.y, 0., 32.);
    const auto force = Vector3(inward * mass * pit_acceleration - 4. * velocity.x, support,
                              470. * offset.z - 37. * velocity.z);
    const auto along = Vector3(axis.x > 0 ? 1 : -1, 0, 0);
    const auto torque = axis.cross(along) * 5. - spin.slide(axis) * .38;
    PackedVector3Array result;
    result.push_back(force.limit_length(32.));
    result.push_back(torque.limit_length(1.8));
    return result;
}

Vector2 GsReturn::guide_step(double dt, double speed, double mass, double radius, double inertia,
                            double band_speed, double clearance, int64_t section) {
    if (!(dt > 0 && mass > 0 && radius > 0 && inertia >= 0)) return Vector2();
    const double rolling_mass = mass + inertia / (radius * radius);
    const double rim = omega * drum_radius;
    double distance = 0, reaction = 0;
    speed = std::max(0.0, speed);
    dt = std::min(dt, 1.0);
    for (double left = dt; left > 0.0; left -= max_step) {
        const double h = std::min(left, max_step), previous = speed;
        switch (section) {
        case 0: // Unpowered tapered support
            speed = approach(speed, pit_terminal, mass * pit_acceleration * h / rolling_mass);
            break;
        case 1: // Belt at the pit and directed feed through an admitted door
            speed = approach(speed, band_speed, 0.65 * gravity * mass * h / rolling_mass);
            break;
        case 2: { // Top belt. A ball rolling on stationary rods moves at half the belt speed.
            const double depth = std::clamp(0.003 - clearance, 0.0, 0.004);
            const double normal = 14500.0 * depth;
            const double drag = speed > 0 ? 0.025 * mass : 0.0;
            const double required = 0.5 * (rolling_mass * (0.5 * rim - speed) / h + drag);
            const double traction = std::clamp(required, -0.52 * normal, 0.52 * normal);
            speed = std::max(0.0, speed + (2.0 * traction - drag) * h / rolling_mass);
            reaction += std::max(0.0, traction) * h;
            squeeze = std::max(squeeze, depth);
            break;
        }
        case 3: // Gravity return track. Effective downslope and rolling resistance.
            speed = std::max(0.0, speed + (0.011 * gravity - 0.039 * speed) * mass * h / rolling_mass);
            break;
        case 4: // Final powered lift against gravity
            speed = approach(speed, 3.0, 3.5 * h);
            break;
        default: return Vector2();
        }
        distance += 0.5 * (speed + previous) * h;
    }
    load_n += reaction / dt;
    return Vector2(speed, distance);
}

Vector2 GsReturn::impact(double speed, double other_speed, double mass, double other_mass,
                        double projection, double other_projection) const {
    // Resolve only compression along the two guided tangents. The rail
    // reacts the transverse component and the gate can absorb a rebound.
    const double a = std::max(0.0, projection), b = std::max(0.0, other_projection);
    const double closing = speed * a - other_speed * b;
    if (closing <= 0 || mass <= 0 || other_mass <= 0) return Vector2(speed, other_speed);
    const double impulse = 1.05 * closing / std::max(0.0001, a * a / mass + b * b / other_mass);
    return Vector2(std::max(0.0, speed - impulse * a / mass), other_speed + impulse * b / other_mass);
}

bool GsReturn::approaching(Vector3 start, Vector3 end, Vector3 other, double diameter) const {
    const auto motion = end - start;
    const auto towards = other - start;
    if (motion.dot(towards) <= 0) return false;
    const double fraction = std::min(1.0, double(motion.dot(towards)) / motion.length_squared());
    return (towards - motion * fraction).length_squared() < diameter * diameter;
}

double GsReturn::path_length(const PackedVector3Array &path, int64_t index) const {
    double length = 0;
    for (int64_t i = 1; i < path.size() && i <= index; ++i)
        length += path[i - 1].distance_to(path[i]);
    return length;
}

Vector3 GsReturn::path_point(const PackedVector3Array &path, double distance) const {
    if (path.is_empty()) return Vector3();
    for (int64_t i = 1; i < path.size(); ++i) {
        const double length = path[i - 1].distance_to(path[i]);
        if (length > 0.0 && distance <= length)
            return path[i - 1].lerp(path[i], std::max(0.0, distance / length));
        distance -= length;
    }
    return path[path.size() - 1];
}

Vector3 GsReturn::hinge_step(double position, double goal, double remaining) const {
    // Quarter turns. One common travel budget prevents the opposing leaves
    // from crossing. Rest-to-rest rotation under piecewise constant torque.
    const double next = approach(position, goal, remaining);
    const double t = next - std::floor(next);
    const double angle = t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t);
    return Vector3(next, std::max(0.0, remaining - std::abs(goal - position)),
                   (std::floor(next) + angle) * (pi / 2.0));
}

PackedFloat64Array GsReturn::pin_roll(Vector4 state, Vector4 body, Vector3 motion, Vector3 material,
                                      const PackedVector2Array &profile, double axis_x, double dt, bool lifting) const {
    if (profile.size() <= 14) return {};
    const auto belly = profile[5], head = profile[14];
    // A transverse pin pivots about its belly until the head also touches.
    // Shift the transverse inertia from the mass centre to this contact.
    const double mass = std::max(.01, double(body.x)), inertia = std::max(1e-6, double(body.y));
    const double arm = body.w - belly.x, weight = mass * material.z;
    const double pitch_inertia = body.z + mass * (arm * arm + belly.y * belly.y);
    const double rest_tilt = std::atan2(belly.y - head.y, head.x - belly.x);
    const double direction = (axis_x > 0.) - (axis_x < 0.);
    const double r = direction * belly.y;
    const double offset = direction * (.5 * profile[profile.size() - 1].x - belly.x);
    const double grip = std::max(0., material.x * weight);
    // A single contact impulse changes both the centre speed and spin.
    // The signed belly radius accounts for which end of the pin leads.
    const double belt = lifting ? 0. : std::max(0., double(motion.x));
    const double gap = lifting ? 0. : std::max(0., double(motion.z));
    // On a slowing sheet the incoming body can outrun the surface.
    // Friction brakes it over time instead of clipping its momentum.
    // A contact can send a pin briefly back up the sheet.
    double v = motion.y, spin = state.y;
    double distance = 0., angle = state.x, impulse = 0.;
    dt = std::clamp(dt, 0., .04);
    for (double remaining = dt; remaining > 1e-9;) {
        const double h = std::min(remaining, 1. / 480.);
        remaining -= h;
        const bool free = distance < gap;
        const double prior = spin, start = v;
        // Estimated drag from rubbing the centering guides in transit.
        // At a hard stop the guide takes the entire forward reaction.
        if (free) {
            v /= 1. + h * 3. / mass;
            spin /= 1. + h * .068 / inertia;
        } else {
            v = 0.;
        }
        const double slip = belt - v - r * spin;
        const double inverse_mass = (free ? 1. / mass : 0.) + r * r / inertia;
        // In transit the side guides add the same preload as the loose
        // intake. The band's share of drive thrust is capped at 12 N.
        const double limit = std::min(12., (free ? 2.2 : 1.) * grip) * h;
        const double j = std::clamp(slip / std::max(1e-9, inverse_mass), -limit, limit);
        impulse += j;
        spin += j * r / inertia;
        angle += .5 * (prior + spin) * h;
        if (free) {
            v += j / mass;
            distance = std::min(gap, distance + .5 * (start + v) * h);
            if (distance >= gap) v = 0.;
        }
    }
    // Gravity rocks the head down to the second contact ring. The
    // shovel lifts it back to level as the belly leaves the sheet.
    const double pitch = state.z;
    if (lifting) {
        state.z = approach(state.z, 0.0, 2 * dt);
        state.w = 0;
    } else if (state.z < rest_tilt || state.w < 0) {
        state.w += weight * arm / std::max(1e-6, pitch_inertia) * dt;
        state.z += state.w * dt;
        if (state.z >= rest_tilt) {
            state.z = rest_tilt;
            state.w = state.w > 0.65 ? -state.w * material.y : 0.0;
        }
    }
    // The centre moves sideways as the pin rocks around its belly.
    // The guide absorbs that motion over the last diameter of travel.
    const double side_step = offset * (std::cos(state.z) - std::cos(pitch)) +
                             r * (std::sin(state.z) - std::sin(pitch));
    PackedFloat64Array result;
    result.resize(8);
    auto *out = result.ptrw();
    out[0] = std::remainder(angle, 2 * pi);
    out[1] = spin;
    out[2] = state.z;
    out[3] = state.w;
    out[4] = distance;
    out[5] = v;
    out[6] = dt > 0 ? std::max(0., impulse / dt) : 0.;
    out[7] = side_step * std::clamp((gap - distance) / std::max(1e-6, 2 * std::abs(r)), 0., 1.);
    return result;
}

Basis GsReturn::pin_orientation(Basis axis, double phase, double tilt, double yaw) const {
    const Vector3 up(0, 1, 0);
    const auto pivot = axis.get_column(1).cross(-up).normalized();
    if (!pivot.is_zero_approx()) axis = Basis(pivot, tilt) * axis;
    return Basis(up, yaw) * (axis * Basis(up, phase));
}

// Return the midpoint frame for the scene to probe against the flexing
// sheet. A neighbouring pin absorbs the sideways reaction in compression.
Transform3D GsReturn::band_pose(Basis axis, Vector3 center, Vector3 slot, const PackedFloat64Array &trial,
                                 double yaw, bool lateral, bool recoil) const {
    if (trial.size() < 8) return {axis, center};
    auto next = center.move_toward(slot, trial[4]);
    if (lateral) next.x += trial[7];
    if (recoil) next.z += .0005; // maximum facet clearance against a rigid stop
    return {pin_orientation(axis, trial[0], trial[2], yaw), next};
}

Vector3 GsReturn::convey(Vector3 start, Vector3 end, double speed, double dt) const {
    return start.move_toward(end, std::max(0.0, speed * dt));
}

// The pin is a solid of revolution. In its meridian plane each contour
// segment is a tapered surface, including the flat sole and rounded crown.
double GsReturn::pin_clearance(Vector3 local, double radius, const PackedVector2Array &profile) const {
    const Vector2 center(local.y, std::hypot(local.x, local.z));
    Vector2 start;
    real_t closest = center.length_squared();
    for (int i = 0; i < profile.size(); ++i) {
        const Vector2 end = profile[i], edge = end - start;
        const auto length2 = edge.length_squared();
        if (length2 > 0) {
            const auto t = std::clamp((center - start).dot(edge) / length2, real_t(0), real_t(1));
            closest = std::min(closest, center.distance_squared_to(start + t * edge));
        }
        start = end;
    }
    return std::sqrt(closest) - radius;
}

Vector3 GsReturn::pin_traction(Vector3 motion, Vector3 velocity, double speed, double mass, double g) const {
    motion.y = 0;
    const auto direction = motion.normalized();
    const double slip = speed - velocity.dot(direction);
    return direction * (mass * std::clamp(slip * 16., 0., .65 * std::max(0., g)));
}

// Preserve the leading end and printed face while the two guides turn
// the long axis across the conveyor.
Basis GsReturn::band_heading(Basis incoming) const {
    const auto axis = incoming.get_column(1);
    return Basis(Quaternion(axis, Vector3(axis.x > 0 ? 1 : -1, 0, 0))) * incoming;
}

Vector3 GsReturn::band_spin(Vector3 axis, double spin, double pitch_rate, double yaw_rate) const {
    const Vector3 up(0, 1, 0);
    return axis * spin + axis.cross(-up).normalized() * pitch_rate + up * yaw_rate;
}
} // namespace godot
