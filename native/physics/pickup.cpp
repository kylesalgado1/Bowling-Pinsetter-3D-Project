#include "pickup.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>
#include <numbers>

using namespace godot;

namespace {
// Each guide bends the direction of travel. A unilateral end stop consumes
// the outward impulse. A refused trial discards the step and resets speed.
Vector4 slide(Vector3 center, Vector3 goal, double velocity, double speed,
              double acceleration, double dt) {
    const double duration = std::clamp(dt, 0., .04);
    const double v0 = std::max(0., velocity);
    const double limit = std::max(0., speed);
    const double v1 = std::min(limit, v0 + std::max(0., acceleration) * duration);
    const double distance = .5 * (std::min(limit, v0) + v1) * duration;
    const double gap = center.distance_to(goal);
    if (distance >= gap) return {goal.x, goal.y, goal.z, 0};
    const auto point = center.move_toward(goal, distance);
    return {point.x, point.y, point.z, real_t(v1)};
}

double ramp(double x) {
    x = std::clamp(x, 0., 1.);
    return x * x * (3 - 2 * x);
}
} // namespace

void GsPickup::_bind_methods() {
#define PICKUP(method, ...) ClassDB::bind_method(D_METHOD(#method, __VA_ARGS__), &GsPickup::method)
    PICKUP(deflector_impulse, "pose", "velocity", "spin", "inner", "outer", "target",
           "profile", "cog", "mass", "inertia");
    PICKUP(intake, "center", "axis", "velocity", "spin", "left", "right", "floor", "lip",
           "belt", "mass", "inertia", "gravity", "friction", "bridged");
    PICKUP(band_impact, "rear", "front", "incoming", "ahead", "profile", "body",
           "material", "stopped");
    PICKUP(band_yaw, "motion", "inertia", "dt", "lifting");
    PICKUP(support, "profile", "vertical");
    PICKUP(curtain_retention, "mass", "inertia", "dt");
    PICKUP(align, "current", "goal", "center", "level", "speed", "inertia", "profile", "dt");
    PICKUP(convey, "center", "slot", "velocity", "speed", "mass", "gravity", "dt");
    PICKUP(discharge, "center", "motion", "rotation", "rocking", "seat", "seat_velocity", "angle",
           "tip", "belt", "body", "material", "rings", "dt");
    PICKUP(blade_contact, "center", "basis", "guide", "push", "blade");
    PICKUP(breakaway, "state", "angle", "gravity", "mass", "inertia", "radius", "friction", "dt");
#undef PICKUP
}

// A blow to the flared plate travels a short distance along the feed
// guides. Find the closest part of the pin, including a head or belly
// resting on the upper edge. All impulses are in the world frame.
PackedVector3Array GsPickup::deflector_impulse(Transform3D pose, Vector3 velocity, Vector3 spin,
                                             Vector3 inner, Vector3 outer, Vector3 target,
                                             const PackedVector2Array &profile, double cog,
                                             double mass, Vector3 inertia) const {
    PackedVector3Array result;
    const auto axis = pose.basis.get_column(1);
    const auto com = pose.origin + axis * cog;
    const auto edge = Vector3(outer.x - inner.x, 0, outer.z - inner.z);
    if (edge.is_zero_approx() || mass <= 0 || inertia.x <= 0 || inertia.y <= 0) return result;
    double gap = .19;
    Vector3 contact;
    for (const auto ring : profile) {
        const auto center = pose.origin + axis * ring.x;
        auto plate = inner + edge * std::clamp((center - inner).dot(edge) / edge.length_squared(), real_t(0), real_t(1));
        plate.y = std::clamp(center.y, inner.y, outer.y);
        const auto radial = (plate - center).slide(axis).limit_length(ring.y);
        const double clearance = (center + radial).distance_to(plate);
        if (clearance < gap) {
            gap = clearance;
            contact = center + radial;
        }
    }
    // The plate pushes inward and back onto the sheet. Limit the impulse
    // by both the available strike and the effective mass at the contact.
    const double coupling = 1. - ramp((gap - .055) / .135);
    if (coupling <= 0) return result;
    // At the top edge the inboard end must turn clear of the upright
    // before the body can move inward. Below the rim it slides on the belt.
    const double perched = ramp((com.y - outer.y + .025) / .065);
    auto direction = target - com;
    direction.x *= 1. - .72 * perched;
    direction.y = .15 - .08 * perched;
    direction.z = std::max(direction.z, real_t(.23));
    direction.normalize();
    // The plate and flexible sheet share the blow. Use the centre of
    // pressure between the closest contact and the weight on the sheet.
    const auto arm = (contact - com) * .45 + axis * std::clamp(double((inner - com).dot(axis)), -.079, .079) * perched;
    const auto moment = arm.cross(direction);
    const double axial = moment.dot(axis);
    const double inverse_mass = 1. / mass + moment.slide(axis).length_squared() / inertia.x +
                                axial * axial / inertia.y;
    const double separating = direction.dot(velocity + spin.cross(arm));
    const double impulse = coupling * std::clamp((1.65 - separating) / inverse_mass, 0., 2.05);
    if (impulse < .01) return result;
    result.push_back(direction * impulse);
    result.push_back(moment * impulse);
    return result;
}

// Loose pins remain dynamic Jolt bodies. The input pose is the measured
// midpoint, not a vacant slot. Opposed tapered guides bear on either end
// and the rear stop reacts only when the load compresses it. The first
// two vectors are a force (N) and moment (Nm) at the mass centre. The
// third reports the physical side, capture clearance and normal load.
PackedVector3Array GsPickup::intake(Vector3 center, Vector3 axis, Vector3 velocity, Vector3 spin,
                                  Vector3 left, Vector3 right, double floor, double lip, double belt,
                                  double mass, double inertia, double gravity, double friction, bool bridged) const {
    const bool second = center.x >= (left.x + right.x) * .5;
    const Vector3 rail = second ? right : left;
    const double dx = rail.x - center.x;
    const double height = center.y - floor;
    const double rear = rail.z - center.z;
    const double weight = mass * gravity;
    Vector3 force, moment;
    double load = 0;
    if (belt > 0 && mass > 0 && gravity > 0) {
        // Estimate the belt load over the last few mm of the compliant
        // surface. A pin resting on another receives the pin's reaction
        // through Jolt, not full conveyor thrust through the pile.
        load = weight * (bridged ? .8 : ramp((.028 - height) / .026));
        const double mu = std::clamp(friction, 0., 1.5);
        const double thrust = std::min(12., 2.2 * mu * load);
        // The flexible top run supports part of the weight. Jolt
        // resolves the balance against the deflected collision surface.
        if (!bridged) force.y = .78 * load;
        force.z = std::clamp((-belt - velocity.z) * 32., -thrust, thrust);
        // Spring reactions at the guide faces. A motion into a wall
        // compresses it and the dashpot damps the rebound. A guide can
        // apply only its preload even when a pile completely blocks it.
        const double contact = bridged ? 1. : ramp((.14 - height) / .10);
        if (contact > 0) {
            force.x = contact * std::clamp(330. * dx - 34. * velocity.x, -24., 24.);
            const double stop = rear > -.085
                ? std::clamp(850. * (rear + .085) - 54. * velocity.z, 0., 48.) : 0.;
            force.z += contact * stop;
            const auto across = Vector3(axis.x > 0 ? 1 : -1, 0, 0);
            auto arm = axis.cross(across);
            const double angle = axis.angle_to(across);
            // Opposed forces on the shoulders, leaving axial roll free.
            // As a nose-first pin compresses the stop, the taper bears
            // on its leading end. Use the projected 127 mm guide arm and
            // cap the lateral reaction at the same 24 N as the rails.
            const double couple = .127 * std::abs(axis.z) * std::min(stop, 24.);
            moment = ((arm.normalized() * (angle * 325.) - spin.slide(axis) * 26.) * inertia)
                          .limit_length((1.85 + couple) * contact);
        }
    }
    // An airborne load, a slipping end over the lip or a pin on a
    // stopped run cannot become a constrained load between the guides.
    const bool fits = load > 0 && friction > 0 && !bridged && center.z <= lip && rear <= .005 &&
                      std::abs(dx) < .043 && std::abs(axis.x) >= .96 && std::abs(axis.z) < .16 &&
                      std::abs(height) < .035 && std::abs(velocity.y) < .85 && velocity.z <= .08 &&
                      spin.slide(axis).length_squared() < 36.;
    PackedVector3Array response;
    response.push_back(force);
    response.push_back(moment);
    response.push_back(Vector3(second ? 1 : 0, fits ? 1 : 0, load));
    // Preserve signed roll and yaw on capture. The receiving sheet
    // limits forward travel to its own speed.
    response.push_back(Vector3(std::clamp(-double(velocity.z), 0., std::max(0., belt)),
                               spin.dot(axis), spin.slide(axis).y));
    return response;
}

namespace {
// Furthest point on a surface of revolution in a given direction.
// Both bodies use the same swept contour, including when a narrow neck
// is passing the other pin's belly. No dependence on the print's phase.
Vector3 rim(const Transform3D &pose, const PackedVector2Array &profile, Vector3 direction) {
    const auto axis = pose.basis.get_column(1);
    const auto radial = direction.slide(axis);
    const Vector2 projection(axis.dot(direction), radial.length());
    Vector2 best = profile[0];
    for (const auto ring : profile)
        if (ring.dot(projection) > best.dot(projection)) best = ring;
    return pose.origin + axis * best.x + radial.normalized() * best.y;
}
} // namespace

// Find the plane separating two guided pins as viewed from above. For
// n=(s,0,1), clearance along Z is concave in s. Its slope is the difference
// in X between the two supporting rings. Bisect until those contacts meet.
PackedVector3Array GsPickup::band_impact(Transform3D rear, Transform3D front, Vector3 incoming,
                                       Vector3 ahead, const PackedVector2Array &profile, Vector4 body,
                                       Vector2 material, bool stopped) const {
    PackedVector3Array result;
    if (profile.is_empty() || body.x <= 0 || body.y <= 0 || body.z <= 0) return result;
    const auto separation = [&](double slope, Vector3 &point) {
        const Vector3 n(slope, 0, 1);
        const auto p = rim(rear, profile, -n), q = rim(front, profile, n);
        point = (p + q) * .5;
        return p - q;
    };
    // Clearance for the smooth profile between the sampled rings.
    constexpr double skin = .0015;
    Vector3 point;
    if (separation(0., point).z > skin) return result;
    double lo = -1., hi = 1.;
    Vector3 normal, left, right;
    double dx_left = 0., dx_right = 0.;
    double recoil = 0;
    for (int i = 0; i < 12; ++i) {
        const double slope = .5 * (lo + hi);
        const auto gap = separation(slope, point);
        normal = Vector3(slope, 0, 1);
        recoil = skin - gap.dot(normal);
        if (recoil < 0.) return result;
        if (std::abs(gap.x) < 1e-6) break;
        if (gap.x > 0.) {
            lo = slope;
            left = point;
            dx_left = gap.x;
        } else {
            hi = slope;
            right = point;
            dx_right = gap.x;
        }
    }
    // At a flat between sampled rings the support jumps between its ends.
    // Interpolate the witnesses to keep the contact arm continuous.
    if (dx_left > 0. && dx_right < 0.)
        point = left.lerp(right, dx_left / (dx_left - dx_right));

    // The band and guides constrain the other degrees of freedom. Apply
    // equal and opposite impulses to forward travel, axial spin and yaw.
    // body = mass, axial inertia, transverse inertia, centre of gravity.
    // Columns map the three rates into velocity at the impact point.
    const auto jacobian = [&](const Transform3D &pose, bool at_stop) {
        const auto axis = pose.basis.get_column(1);
        const auto arm = point - (pose.origin + axis * body.w);
        return Basis(Vector3(0, 0, at_stop ? 0 : -1), axis.cross(arm), Vector3(0, 1, 0).cross(arm));
    };
    const Basis a = jacobian(rear, false), b = jacobian(front, stopped);
    const Vector3 inv(1 / body.x, 1 / body.y, 1 / body.z);
    const auto relative = [&]() { return a.xform(incoming) - b.xform(ahead); };
    const auto resolve = [&](Vector3 direction, double speed, double cap) {
        const auto u = a.transposed().xform(direction), v = b.transposed().xform(direction);
        const double inverse_mass = u.dot(inv * u) + v.dot(inv * v);
        if (inverse_mass < 1e-6) return 0.;
        const double impulse = std::min(cap, speed / inverse_mass);
        incoming += inv * u * impulse;
        ahead -= inv * v * impulse;
        return impulse;
    };
    normal.normalize(); // from the leading pin towards the follower
    const double closing = -relative().dot(normal);
    if (closing > 0.) {
        // Small sustained compressions are inelastic. Use the pin material
        // for an impact and Coulomb friction for the remaining surface slip.
        const double bounce = closing > .09 ? material.y : 0.;
        const double impulse = resolve(normal, (1. + bounce) * closing, INFINITY);
        const auto slip = relative().slide(normal);
        if (slip.length_squared() > 1e-10)
            resolve(-slip.normalized(), slip.length(), impulse * material.x);
    }
    result.push_back(incoming);
    result.push_back(ahead);
    result.push_back(Vector3(0, 0, recoil));
    return result;
}

// The side guides resist a displaced shoulder, with a firmer grip in
// the receiving shoe. Keep the angular velocity across the handoff.
Vector2 GsPickup::band_yaw(Vector2 motion, double inertia, double dt, bool lifting) const {
    if (inertia <= 0.) return motion;
    const double stiffness = lifting ? 22. : 3.6;
    const double damping = 1.55 * std::sqrt(inertia * stiffness);
    for (double left = std::clamp(dt, 0., .04); left > 1e-9; left -= 1. / 480.) {
        const double h = std::min(left, 1. / 480.);
        const double torque = std::clamp(-stiffness * motion.x - damping * motion.y, -1.85, 1.85);
        motion.y += torque * h / inertia;
        motion.x += motion.y * h;
    }
    return motion;
}

double GsPickup::support(const PackedVector2Array &profile, double vertical) const {
    if (profile.is_empty()) return 0;
    const double half = .5 * profile[profile.size() - 1].x;
    const double radial = std::sqrt(std::max(0., 1. - vertical * vertical));
    double height = 0;
    for (const auto ring : profile)
        height = std::max(height, radial * ring.y - (ring.x - half) * vertical);
    return height;
}

// A flexible sheet wraps around the pin as it strikes. Jolt handles the
// unilateral stop. Integrate only the additional loss in the moving fabric,
// including the moment of the distributed drag about the centre of mass.
Vector2 GsPickup::curtain_retention(double mass, double inertia, double dt) const {
    constexpr double drag = 60.;  // estimated N/(m/s)
    constexpr double arm = .09;   // effective sheet contact radius, m
    const double impulse = drag * std::max(0., dt);
    return Vector2(std::exp(-impulse / std::max(.01, mass)),
                   std::exp(-impulse * arm * arm / std::max(1e-5, inertia)));
}

// The last few degrees of turn take place between the wedges. Limit the
// angular speed to the belt speed at the guide arm and to what the same
// 0.85 N m guide can arrest over the remaining angle. The returned origin
// is the pin midpoint, supported by the lowest ring of the tilted hull.
Transform3D GsPickup::align(Basis current, Basis goal, Vector3 center, double level, double speed,
                            double inertia, const PackedVector2Array &profile, double dt) const {
    const double h = std::clamp(dt, 0., .04);
    const double belt = std::max(0., speed);
    const double angle = current.get_rotation_quaternion().angle_to(goal.get_rotation_quaternion());
    const double rate = std::min(belt / .127, std::sqrt(2 * .85 * angle / std::max(inertia, 1e-6)));
    const Basis next = angle <= rate * h ? goal : current.slerp(goal, rate * h / angle);
    // The measured seat height already includes the target axis's tilt.
    // Add only the remaining change in support as the pin turns.
    const double floor = level + (support(profile, next.get_column(1).y)
                                - support(profile, goal.get_column(1).y));
    const double y = center.y + std::clamp(level - center.y, -belt * h, belt * h);
    center.y = std::max(floor, y);
    return {next, center};
}

// Estimated friction and the local 12 N share of band drive thrust limit
// acceleration after a stop. The column walls constrain the lateral axis.
Vector4 GsPickup::convey(Vector3 center, Vector3 slot, double velocity, double speed,
                         double mass, double gravity, double dt) const {
    slot.y = center.y;
    return slide(center, slot, velocity, speed, std::min(.75 * gravity, 12 / std::max(.01, mass)), dt);
}

Vector3 GsPickup::breakaway(Vector2 state, double angle, double gravity, double mass,
                            double inertia, double radius, double friction, double dt) const {
    // The bevel at the end of the cam unloads the retaining bead. A pin
    // must roll over the remaining lip before the wedge can carry it.
    // Static traction enforces rolling up to mu*N, then the belly slips.
    constexpr double lip = .018;
    const double normal = std::max(0., gravity * std::cos(angle));
    const double slope = gravity * std::sin(angle) - .035 * normal;
    const double ratio = std::max(0., inertia) / std::max(1e-9, mass * radius * radius);
    const double rolling = std::max(0., slope) * ratio / (1 + ratio);
    const double accel = slope - std::min(rolling, std::max(0., friction) * normal);
    const double h = std::clamp(dt, 0., .04);
    const double speed = std::max(0., state.y + accel * h);
    const double distance = std::min(lip, state.x + .5 * (state.y + speed) * h);
    return Vector3(distance, speed, distance >= lip ? 1 : 0);
}

// The two flared wedges keep the midpoint in the conveyor's vertical
// plane. Integrate the remaining degrees of freedom (height, travel,
// pitch, turn about the vertical and roll about the long axis) as a trial.
// The caller commits only if the swept pin clears the other pins.
PackedVector3Array GsPickup::discharge(Vector3 p, Vector3 motion, Vector3 rotation, Vector2 rocking,
                                     Vector3 seat, Vector3 seat_velocity, double angle,
                                     Vector3 tip, Vector3 belt, Vector4 body,
                                     Vector4 material, Vector4 rings, double dt) const {
    constexpr double lip = .018, aligned = std::numbers::pi / 2.;
    const double mass = std::max(.01, double(body.x));
    const double roll_i = std::max(1.e-6, double(body.y)), turn_i = std::max(1.e-6, double(body.z));
    const double radius = body.w; // signed by the direction the crown faces
    const double g = std::max(0., double(material.x)), mu = std::max(0., double(material.y));
    const double restitution = std::clamp(double(material.z), 0., 1.);
    const double arm = .5 * material.w; // half the weight on each prong
    double pitch = rocking.x, rock_rate = rocking.y;
    double run = motion.x, vy = motion.y, speed = motion.z;
    double spin = rotation.x, turn = rotation.y, rate = rotation.z, phase = 0.;
    bool landed = false;
    // One tangential impulse, shared between translation and spin.
    auto grip = [&](double r, double normal, double surface, double friction) {
        const double slip = speed - spin * r - surface;
        const double cap = std::max(0., friction * normal);
        const double j = std::clamp(slip / (1. / mass + r * r / roll_i), -cap, cap);
        speed -= j / mass;
        spin += j * r / roll_i;
    };
    if (run < lip - 1.e-7) {
        // Follow the actual moving pan until the belly clears the bead.
        const double h = std::clamp(dt, 0., .04);
        const double before = speed;
        const double old_spin = spin;
        const double normal = g * std::cos(angle);
        speed += (g * std::sin(angle) - .035 * normal) * h;
        grip(radius, mass * normal * h, 0., mu);
        speed = std::max(0., speed);
        run = std::min(lip, run + .5 * (before + speed) * h);
        phase = .5 * (old_spin + spin) * h;
        p = seat + Vector3(0, -std::sin(angle), std::cos(angle)) * run;
        if (run >= lip - 1.e-7) {
            run = lip;
            vy = seat_velocity.y - std::sin(angle) * speed;
            speed = std::max(0., seat_velocity.z + std::cos(angle) * speed);
        }
    } else {
        // Equivalent support plane of the rear prongs in shark.py. They
        // start 34 mm ahead of the tip and slope down 1:4. As the heavy
        // base turns down through the gap it loses a further arm * dTurn
        // of support height. The same lever enters the contact impulse,
        // so the falling pin supplies the angular momentum for the turn.
        constexpr double rear_slope = .25, guide_slope = .035;
        const double rear = tip.z + .034, notch = tip.z + .129;
        // Model the bead as the same 8 mm round bar as the shovel.
        const double bead_radius = std::abs(radius) + .008;
        const auto bead = seat + Vector3(0, -.068 * std::cos(angle) - .013 * std::sin(angle),
                                            .013 * std::cos(angle) - .068 * std::sin(angle));
        const double top = belt.y + .162 + std::abs(radius) + .001; // contact skin
        // The rear prong catches the broad belly first. As the pin
        // pivots the opposite shoulder takes the head. Integrate height
        // at that support and reconstruct the midpoint about the pivot.
        const double belly = rings.x, head = rings.y, half = rings.w;
        const double cog = half - material.w;
        const double pitch_limit = std::max(0., std::atan2(std::abs(radius) - rings.z, head - belly));
        const auto height = [&]() {
            return (head - half) * std::sin(pitch) + arm * std::sin(turn);
        };
        p.y -= height();
        for (double left = std::clamp(dt, 0., .04); left > 1.e-9; left -= 1. / 480.) {
            const double h = std::min(left, 1. / 480.);
            const double old_spin = spin;
            vy -= g * h;
            p.y += vy * h;
            p.z += speed * h;
            turn = std::min(aligned, turn + rate * h);
            if (turn >= aligned) rate = 0.;
            pitch += rock_rate * h;
            if (pitch <= 0. || pitch >= pitch_limit) {
                pitch = std::clamp(pitch, 0., pitch_limit);
                rock_rate = 0.;
            }
            if (p.z < bead.z + bead_radius && turn == 0.) {
                const auto radial = p - bead;
                const double gap = radial.length();
                if (gap < bead_radius && gap > 1.e-7) {
                    const auto n = radial / gap;
                    const double vn = (Vector3(0, vy, speed) - seat_velocity).dot(n);
                    const double push = std::max(0., -vn);
                    p += n * (bead_radius - gap);
                    vy += push * n.y;
                    speed += push * n.z;
                    grip(radius, mass * push, 0., mu);
                }
            }
            // At the notch, load transfers to the shallow front strips.
            const double slope = p.z < notch ? rear_slope : guide_slope;
            const double support = top - rear_slope * (std::min(double(p.z), notch) - rear)
                    - guide_slope * std::max(0., p.z - notch) - arm * turn;
            if (turn < aligned && p.y <= support && p.z + std::abs(radius) >= rear) {
                p.y = support;
                const double approach = std::max(0., -(vy + slope * speed + arm * rate));
                const double rebound = approach > .15 ? restitution * .4 : 0.;
                const double j = (1. + rebound) * approach /
                        ((1. + slope * slope) / mass + arm * arm / turn_i);
                vy += j / mass;
                speed += slope * j / mass;
                rate += arm * j / turn_i;
                const double share = std::sin(turn) * std::sin(turn);
                const double lever = cog - belly - (head - belly) * share;
                if (pitch > 0. || lever > 0.) rock_rate += lever * j / turn_i;
                grip(radius * std::cos(turn), j, 0., mu);
            }
            if (p.y + height() <= belt.y) {
                p.y = belt.y - height();
                const double impact = std::max(0., -vy);
                vy = impact > .17 ? restitution * .18 * impact : 0.;
                grip(radius * std::cos(turn), mass * (impact + vy), belt.z, belt.x);
                landed = vy == 0. && turn >= aligned;
            }
            phase += .5 * (old_spin + spin) * h;
        }
        p.y += height();
    }
    PackedVector3Array step;
    step.push_back(p);
    step.push_back(Vector3(run, vy, speed));
    step.push_back(Vector3(spin, turn, rate));
    step.push_back(Vector3(phase, landed ? 1 : 0, run >= lip ? 1 : 0));
    const double side = std::copysign(1., radius);
    step.push_back(Vector3(side * std::cos(turn) * std::cos(pitch), -std::sin(pitch),
                           -std::sin(turn) * std::cos(pitch)));
    step.push_back(Vector3(pitch, rock_rate, 0));
    return step;
}

// The base can meet the blade above the belt. Resolve the very first
// contact at the integrated height and leave the crown free to pivot.
PackedVector3Array GsPickup::blade_contact(Vector3 center, Basis basis, Vector3 guide,
                                          double push, const Callable &blade) const {
    PackedVector3Array result;
    const double lane = guide.x, inner = guide.y, half = guide.z;
    if (half <= 0 || inner <= 0) return result;
    for (;;) {
        // Pivot only as far as the actual contact requires. Once the
        // belly lands, traction and the fin impulses steer the two ends.
        auto axis = basis;
        auto point = center;
        if (push != 0) {
            point.x = lane + push;
            const double arm = std::min(std::abs(push), std::max(0., inner - std::abs(push)));
            const double yaw = std::asin(std::copysign(std::min(.99, arm / half), push));
            axis = Basis(Vector3(0, 1, 0), yaw) * basis;
        }
        const Transform3D pose(axis, point - axis.get_column(1) * half);
        const double side = blade.call(pose);
        if (side == 0.) {
            result.push_back(pose.origin + pose.basis.get_column(1) * half);
            result.push_back(pose.basis.get_column(1));
            return result;
        }
        if (std::abs(push) >= inner) return result;
        const double next = std::min(inner, std::abs(push) + .001);
        push = std::copysign(next, push == 0. ? side : push);
    }
}
