#include "transfer.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr Vector3 up(0, 1, 0);
constexpr double max_step = 1. / 480.;
constexpr double lip = .032; // estimated retaining lip height, m
constexpr double guide_stiffness = 1200.; // effective lateral stiffness per kg, s^-2
Vector3 axis(const Basis &b) { return b.get_column(1).normalized(); }
}

void GsTransfer::_bind_methods() {
#define BIND(m, ...) ClassDB::bind_method(D_METHOD(#m __VA_OPT__(,) __VA_ARGS__), &GsTransfer::m)
    BIND(setup, "height", "kg", "moment", "gravity", "initial");
    BIND(set_roller, "ring", "moment", "omega");
    BIND(set_speed_m_s, "value");
    BIND(set_spin_rad_s, "omega");
    BIND(angular_velocity, "before", "after", "dt");
    BIND(center_velocity, "before", "after", "cog", "dt");
    BIND(impact_at, "impulse", "point", "cog");
    BIND(upper_impact, "a", "b", "va", "vb", "wa", "wb", "profile", "body", "material", "fixed_b");
    BIND(roll_step, "from", "to", "surface", "ring", "omega", "moment", "traction_n", "dt");
    BIND(rolled, "from", "to", "angle");
    BIND(guide, "start", "bow", "receiver", "holder", "stock", "diameter");
    BIND(arrive, "incoming", "rotation");
    BIND(impact, "impulse", "angular");
    BIND(advance, "actual", "dt", "belt", "friction", "contact");
    BIND(convey, "dt", "belt", "friction");
    BIND(stop, "belt", "friction");
    BIND(arrived);
    BIND(jammed);
    BIND(escaped);
    BIND(speed_m_s);
    BIND(slip_m_s);
    BIND(load_n);
    BIND(release_velocity);
    BIND(release_spin);
    BIND(receiver, "source", "positions", "available");
#undef BIND
}

void GsTransfer::setup(double height, double kg, double moment, double gravity, double initial) {
    half = std::max(.001, height / 2);
    mass = std::max(.001, kg);
    inertia = std::max(.00001, moment);
    g = std::max(0., gravity);
    speed = std::max(0., initial);
    travel = slip = force = 0;
    count = index = 0;
    caught = missed = false;
    velocity = spin = offset = drift = Vector3();
    axial_inertia = axial_speed = 0;
}

void GsTransfer::set_roller(Vector2 ring, double moment, double omega) {
    belly = ring;
    axial_inertia = moment;
    axial_speed = omega;
}

Vector3 GsTransfer::center_velocity(Transform3D before, Transform3D after, Vector3 cog, double dt) const {
    return dt > 0 ? (after.xform(cog) - before.xform(cog)) / dt : Vector3();
}

void GsTransfer::impact_at(Vector3 impulse, Vector3 point, Vector3 cog) {
    impact(impulse, (point - pose.xform(cog)).cross(impulse));
}

Vector3 GsTransfer::angular_velocity(Basis before, Basis after, double dt) const {
    if (dt <= 0.) return {};
    auto q = after.get_rotation_quaternion() * before.get_rotation_quaternion().inverse();
    if (q.w < 0) q = -q;
    const Vector3 v(q.x, q.y, q.z);
    const double s = v.length();
    return v * ((s < 1e-8 ? 2. : 2. * std::atan2(s, q.w) / s) / dt);
}

namespace {
constexpr double skin = .0015; // same clearance as on the transport band

// Match Pin's three convex hulls. The neck must remain clear when the
// belly of another pin crosses it at a turn.
struct Section {
    Vector3 base, axis, centre;
    double radius;
    const Vector2 *rings;
    int first, last;

    Vector3 support(Vector3 n) const {
        const auto radial = n.slide(axis);
        const Vector2 direction(n.dot(axis), radial.length());
        auto ring = rings[first];
        for (int i = first + 1; i <= last; ++i)
            if (rings[i].dot(direction) > ring.dot(direction)) ring = rings[i];
        auto p = base + axis * ring.x;
        if (direction.y > 1e-6) p += radial * (ring.y / direction.y);
        return p;
    }
};

auto sections(Vector3 base, Vector3 axis, const PackedVector2Array &profile) {
    const auto *rings = profile.ptr();
    const auto part = [&](int first, int last) {
        const double mid = (rings[first].x + rings[last].x) * .5;
        double r2 = 0.;
        for (int i = first; i <= last; ++i) {
            const double x = rings[i].x - mid, r = rings[i].y;
            r2 = std::max(r2, x * x + r * r);
        }
        return Section{base, axis, base + axis * mid, std::sqrt(r2), rings, first, last};
    };
    return std::array{part(0, 8), part(8, 10), part(10, profile.size() - 1)};
}

struct Contact {
    Vector3 a, b, normal;
    double gap() const { return (a - b).dot(normal.normalized()); }
};

// Clearance along n = centre_line + x*u + y*v is concave in the two
// slopes. Its derivative along each tangent is the separation of the
// two supporting points on that tangent. Interpolate across a jump
// between adjacent rings to find the contact arm on a flat face.
template<class Sample>
Contact peak(Vector3 tangent, Sample sample) {
    double lo = -8., hi = 8., dl = 0., dr = 0.;
    Contact left, right, c;
    for (int i = 0; i < 16; ++i) {
        const double t = .5 * (lo + hi);
        c = sample(t);
        const double d = (c.a - c.b).dot(tangent);
        if (std::abs(d) < 1e-6) return c;
        if (d > 0.) {
            lo = t;
            left = c;
            dl = d;
        } else {
            hi = t;
            right = c;
            dr = d;
        }
    }
    if (dl <= 0. || dr >= 0.) return c;
    const double f = dl / (dl - dr);
    return {left.a.lerp(right.a, f), left.b.lerp(right.b, f), left.normal.lerp(right.normal, f)};
}

void closest(const Section &a, const Section &b, double &gap, Contact &hit) {
    const double reach = a.radius + b.radius + skin;
    if (a.centre.distance_squared_to(b.centre) > reach * reach) return;
    auto line = b.centre.direction_to(a.centre);
    if (line.is_zero_approx()) line = Vector3(0, 0, -1);
    const auto evaluate = [&](Vector3 n) { return Contact{a.support(-n), b.support(n), n}; };
    if (evaluate(line).gap() > skin) return;
    const auto u = line.cross(std::abs(line.y) < .9 ? up : Vector3(1, 0, 0)).normalized();
    const auto v = line.cross(u);
    const auto c = peak(u, [&](double x) {
        return peak(v, [&](double y) { return evaluate(line + u * x + v * y); });
    });
    if (c.gap() <= gap) {
        gap = c.gap();
        hit = c;
    }
}
} // namespace

// The pin poses are at the bases. All four input/output rates are in
// world axes, with linear velocity measured at the centre of mass.
PackedVector3Array GsTransfer::upper_impact(Transform3D a, Transform3D b, Vector3 va, Vector3 vb,
                                           Vector3 wa, Vector3 wb, const PackedVector2Array &profile,
                                           Vector4 body, Vector2 material, bool fixed_b) const {
    PackedVector3Array result;
    if (profile.size() < 11 || body.x <= 0 || body.y <= 0 || body.z <= 0) return result;
    // Work about the midpoint of the bases. The same two contact arms
    // must be found when a neighbour makes the query in reverse order.
    const auto aa = axis(a.basis), ab = axis(b.basis), offset = (b.origin - a.origin) * .5;
    const auto parts_a = sections(-offset, aa, profile), parts_b = sections(offset, ab, profile);
    double gap = skin;
    Contact hit;
    for (const auto &pa : parts_a)
        for (const auto &pb : parts_b)
            closest(pa, pb, gap, hit);
    if (hit.normal.is_zero_approx()) return result;
    const auto n = hit.normal.normalized(), point = (hit.a + hit.b) * .5;
    const auto ra = point + offset - aa * body.w, rb = point - offset - ab * body.w;

    // body = mass, axial inertia, transverse inertia, centre of gravity.
    // Apply the inverse inertia tensor in world space at the shared point.
    const auto inv_i = [&](Vector3 axis, Vector3 torque) {
        return torque / body.z + axis * (axis.dot(torque) * (1 / body.y - 1 / body.z));
    };
    const auto relative = [&]() { return (va + wa.cross(ra)) - (vb + wb.cross(rb)); };
    Vector3 impulse;
    const auto resolve = [&](Vector3 d, double speed, double cap) {
        const auto ta = ra.cross(d), tb = rb.cross(d);
        const auto da = inv_i(aa, ta), db = inv_i(ab, tb);
        double inv_mass = 1 / body.x + ta.dot(da);
        if (!fixed_b) inv_mass += 1 / body.x + tb.dot(db);
        const double j = std::min(cap, speed / inv_mass);
        va += d * (j / body.x);
        wa += da * j;
        if (!fixed_b) {
            vb -= d * (j / body.x);
            wb -= db * j;
        }
        impulse += d * j;
        return j;
    };
    const double closing = -relative().dot(n);
    if (closing > 0.) {
        // Suppress repeated bounces from belt traction in a slow queue.
        const double bounce = closing > .09 ? std::clamp<double>(material.y, 0., 1.) : 0.;
        const double j = resolve(n, closing * (1. + bounce), INFINITY);
        const auto slip = relative().slide(n);
        if (slip.length_squared() > 1e-10)
            resolve(-slip.normalized(), slip.length(), j * std::max<double>(0., material.x));
    }
    // Position correction is separate from velocity, even on separation.
    for (const auto &value : {va, vb, wa, wb, n * (skin - gap), impulse, a.origin + (point + offset)})
        result.push_back(value);
    return result;
}

// The guide controls the centre and heading. Only the component of slip
// across the pin drives axial rotation. Measure at the belly, so the turn
// wedges and lateral motion at the fin both contribute to the contact speed.
// Return a trial angle increment and angular speed. A rejected hull test
// must leave the visible pose and the integrated angle at the last contact.
Vector2 GsTransfer::roll_step(Transform3D from, Transform3D to, Vector3 surface, Vector2 ring,
                             double omega, double moment, double traction_n, double dt) const {
    if (dt <= 0) return {0, real_t(omega)};
    const auto a = axis(from.basis), b = axis(to.basis);
    const auto tangent = (a + b).cross(-up).normalized();
    if (traction_n <= 0 || moment <= 0 || ring.y <= 0 || tangent.is_zero_approx())
        return {real_t(omega * dt), real_t(omega)};
    const auto motion = to.origin - from.origin + (b - a) * ring.x;
    const double target = tangent.dot(surface - motion / dt) / ring.y;
    const double accel = traction_n * ring.y / moment;
    const double change = std::clamp(target - omega, -accel * dt, accel * dt);
    // When rolling contact is reached mid-step, coast for the remainder.
    const double next = omega + change;
    const double angle = next * dt - .5 * change * std::abs(change) / accel;
    return {real_t(angle), real_t(next)};
}

// Transport the old mark through the shortest change of heading. Using a
// full guide basis at the next station would reset the printed face.
Basis GsTransfer::rolled(Basis from, Basis to, double angle) const {
    return (Basis(Quaternion(axis(from), axis(to))) * from * Basis(up, angle)).orthonormalized();
}

int GsTransfer::receiver(Vector3 source, const PackedVector3Array &positions, int available) const {
    double best = INFINITY;
    int result = 0;
    for (int i = 0; i < std::min<int64_t>(10, positions.size()); ++i) {
        if (!(available & (1 << i))) continue;
        const double distance = (source - positions[i]).slide(up).length_squared();
        if (distance < best) {
            best = distance;
            result = i + 1;
        }
    }
    return result;
}

void GsTransfer::segment(Vector3 target, Basis orientation, bool chute) {
    const auto p = count ? runs[count - 1].to : pose.origin + axis(pose.basis) * half;
    const auto previous = count ? runs[count - 1].heading : axis(pose.basis);
    const auto heading = axis(orientation);
    const double len = p.distance_to(target);
    if (!chute && len < .0001 && half * previous.angle_to(heading) < .0001) return;
    runs[count++] = {p, target, p.direction_to(target), heading, len, chute};
}

void GsTransfer::guide(Transform3D start, Transform3D bow, Transform3D receiver, bool holder,
                       const PackedVector3Array &stock, double diameter) {
    pose = start;
    count = index = 0;
    travel = 0;
    on_belts = !holder;
    const auto from = start.origin + axis(start.basis) * half;
    const auto to = bow.origin + axis(bow.basis) * half;
    const auto run = (to - from).slide(up);
    // Existing rig has a common stock queue. When re-routing across a full
    // bow, take the upper bypass above the parked pin's actual envelope.
    // A loose pin or anything entering the passage later remains a hard stop.
    double clear_y = std::max(from.y, to.y);
    if (run.length_squared() > .0001) {
        // Clip the whole run against the combined plan-view envelope.
        // On a diagonal the ends can meet well before the two centres
        // reach their nearest point. Actual hulls still gate each step.
        const Vector3 extent(diameter + .009, 1, 2 * half + .004);
        for (const Vector3 &parked : stock) {
            const auto offset = (parked - from).slide(up);
            if (AABB(offset - extent, extent * 2).intersects_segment(Vector3(), run))
                clear_y = std::max(clear_y, parked.y + diameter + .012);
        }
    }
    if (clear_y > std::max(from.y, to.y)) {
        segment(Vector3(from.x, clear_y, from.z), bow.basis, false);
        segment(Vector3(to.x, clear_y, to.z), bow.basis, false);
    }
    segment(to, bow.basis, false);
    if (holder) segment(receiver.origin + axis(receiver.basis) * half, receiver.basis, true);
    if (!count) segment(to, bow.basis, true);
}

// At the first supporting contact the upper run absorbs the normal
// approach. Keep any motion across the channel and the measured spin.
void GsTransfer::arrive(Vector3 incoming, Vector3 rotation) {
    if (index >= count) return;
    const auto tangent = runs[index].tangent;
    const auto unit = axis(pose.basis);
    speed = std::max(0., double(incoming.dot(tangent)));
    velocity = tangent * speed;
    drift = incoming.slide(up).slide(tangent);
    spin = rotation.slide(unit);
    axial_speed = rotation.dot(unit);
}

// Translational impulse and moment about the pin centre from live Jolt
// contacts. A finite retaining edge absorbs only m*g*h of transverse work.
void GsTransfer::impact(Vector3 impulse, Vector3 angular) {
    if (index >= count || missed) return;
    const auto &r = runs[index];
    const Vector3 tangent = r.tangent;
    const auto dv = impulse / mass;
    speed = std::max(0., speed + dv.dot(tangent));
    drift += dv.slide(tangent);
    const auto kick = angular.slide(axis(pose.basis)) / inertia;
    spin += kick;
    if (axial_inertia > 0) axial_speed += angular.dot(axis(pose.basis)) / axial_inertia;
    const double energy = mass * drift.length_squared() + inertia * kick.length_squared();
    if (energy > 2 * mass * g * lip) {
        velocity = tangent * speed;
        missed = true;
    }
}

// Slip work is dissipated at a Coulomb-limited contact. The shaft sees
// traction even when the body is pinned against a foreign object.
double GsTransfer::traction(double dt, double belt, double mu) {
    const double old = speed;
    const double limit = g * std::clamp(mu, 0., 1.5);
    speed += std::clamp(belt - speed, -limit * dt, limit * dt);
    slip = std::abs(belt - speed);
    force = mass * std::abs(speed - old) / dt;
    return .5 * (old + speed) * dt;
}

double GsTransfer::convey(double dt, double belt, double friction) {
    double distance = 0;
    caught = false;
    while (dt > 1.e-9) {
        double h = std::min(dt, max_step);
        distance += traction(h, std::max(0., belt), friction);
        dt -= h;
    }
    return distance;
}

// Opposing reactions at the two ends turn the pin in the guide. Limit
// acceleration by the available contact couple and brake within the
// remaining angle. An angular impulse survives across guide boundaries.
Vector3 GsTransfer::steer(const Run &run, double dt, double belt, double mu) const {
    const auto unit = axis(pose.basis);
    const auto turning = spin.slide(unit);
    const double angle = unit.angle_to(run.heading);
    auto normal = unit.cross(run.heading);
    if (normal.length_squared() < 1e-10 && angle > 1.) {
        // A reversed pin has no unique shortest turn. The belt supports
        // both ends, so turn across it, away from the inside of the bend.
        normal = (std::abs(unit.y) < .9 ? up : Vector3(1, 0, 0)).slide(unit);
        if (normal.cross(unit).dot(run.tangent) < 0.) normal = -normal;
    }
    normal.normalize();
    // On the incline, weight loads the guide. On the powered crossover
    // the difference in traction at the ends supplies the couple.
    const double load = run.chute ? std::abs(run.tangent.y) : std::clamp(mu, 0., 1.5);
    const double acceleration = load * mass * g * half / inertia;
    const double rim_speed = run.chute ? speed : std::max(0., belt);
    // Near alignment, the same compliant contact that centres the body
    // damps the ends. Keep the slip velocity continuous at zero error.
    const double response = std::sqrt(guide_stiffness * mass * half * half / inertia);
    const double target = std::min({rim_speed / half, std::sqrt(2. * acceleration * angle),
                                    response * angle});
    return turning + (normal * target - turning).limit_length(acceleration * dt);
}

void GsTransfer::stop(double belt, double friction) {
    caught = true;
    speed = axial_speed = 0;
    velocity = spin = drift = Vector3();
    slip = std::abs(belt);
    force = slip > 0 ? mass * g * std::clamp(friction, 0., 1.5) : 0.;
}

Transform3D GsTransfer::advance(Transform3D actual, double dt, double belt, double mu, const Callable &contact) {
    if (index >= count || dt <= 0 || missed) return actual;
    // Recoil is signed on the upper belts. The station guide starts at a backstop.
    speed = std::max(0., speed);
    const auto delta = actual.origin - pose.origin + (axis(actual.basis) - axis(pose.basis)) * half;
    if (delta.length_squared() > .04 * .04 || axis(actual.basis).dot(axis(pose.basis)) < .96) {
        missed = true;
        return actual;
    }
    offset += delta;
    pose = actual;
    caught = false;
    while (dt > 1.e-9 && index < count) {
        const auto &r = runs[index];
        const double h = std::min(max_step, dt);
        dt -= h;
        double step;
        if (r.chute) {
            // Gravity projected on a fixed inclined guide, with sliding
            // resistance on its normal. A stationary obstruction stores
            // no hidden progress or velocity to release after clearance.
            const auto tangent = r.tangent;
            const double normal = std::sqrt(std::max(0., 1. - tangent.y * tangent.y));
            const double acceleration = g * (-tangent.y - normal * std::clamp(mu, 0., 1.));
            const double old = speed;
            speed = std::max(0., old + acceleration * h);
            step = (old + speed) * .5 * h;
            force = slip = 0;
        } else {
            step = traction(h, std::max(0., belt), mu);
        }
        // A transverse shock compresses the guides. Integrate the contact
        // reactions separately from translation along the straight channel.
        const auto next_drift = drift - (offset * guide_stiffness + drift * 54) * h;
        const auto next_offset = offset + next_drift * h;
        const double proposed = std::min(r.length, travel + step);
        const auto point = r.from + r.tangent * proposed + next_offset;
        const auto next_spin = steer(r, h, belt, mu);
        const auto turn = (spin + next_spin) * (.5 * h);
        auto b = pose.basis;
        if (turn.length_squared() > 1e-14)
            b = (Basis(turn.normalized(), turn.length()) * b).orthonormalized();
        Transform3D candidate(b, point - axis(b) * half);
        Vector2 trial(axial_speed * h, axial_speed);
        if (axial_inertia > 0 && !r.chute) {
            const Vector3 surface(0, 0, std::copysign(belt, r.to.z - r.from.z));
            trial = roll_step(pose, candidate, surface, belly, axial_speed, axial_inertia,
                              mass * g * std::clamp(mu, 0., 1.5), h);
        }
        candidate.basis = (b * Basis(up, trial.x)).orthonormalized();
        Variant sensed = contact.call(candidate);
        if (sensed.get_type() == Variant::CALLABLE) {
            // A body on the outgoing cords can hit another conveyor pin
            // on the way to a bow. Use this substep's last clear pose and
            // retain the solved impulse on both sides of the contact.
            sensed = Callable(sensed).call(pose, h);
            if (sensed.get_type() == Variant::BOOL && bool(sensed)) break;
        }
        if (sensed.get_type() != Variant::TRANSFORM3D) {
            stop(r.chute ? 0 : belt, mu);
            break;
        }
        candidate = sensed;
        auto moved = candidate.origin - pose.origin + (axis(candidate.basis) - axis(pose.basis)) * half;
        // A round belt or its rail can catch the belly as a transverse
        // pin turns. Climb at the contact speed before spending travel
        // on the blocked turn. Check the intermediate hull as well.
        double rise = h * std::min(2.5, speed);
        // The narrow neck can touch a cord before the enclosing guide
        // hull fits. Use the stored spring energy of that compression
        // to bound the separation speed. Still check every increment.
        if (on_belts && index == 0 && travel == 0. && moved.y > rise + .002) {
            const double unload = std::sqrt(guide_stiffness) * moved.y;
            rise = std::max(rise, h * std::min({unload, belt, 2.5}));
        }
        // As a sideways pin clears a rail the support can drop by more
        // than one step. Lowering the old heading would catch the rail
        // again. Test the advancing, turning hull at the limited descent.
        if (!r.chute && moved.y < -rise - .002) {
            auto descending = candidate;
            descending.origin.y -= moved.y + rise;
            Variant supported = contact.call(descending);
            if (supported.get_type() == Variant::TRANSFORM3D) {
                candidate = supported;
                moved = candidate.origin - pose.origin + (axis(candidate.basis) - axis(pose.basis)) * half;
            }
        }
        if (!r.chute && std::abs(moved.y) > rise + .002) {
            auto climb = pose;
            climb.origin.y += std::copysign(rise, moved.y);
            Variant clear = contact.call(climb);
            if (clear.get_type() != Variant::TRANSFORM3D ||
                ((moved.y < 0 || travel > 0.) && Transform3D(clear).origin.distance_to(climb.origin) > .00001)) {
                stop(belt, mu);
                break;
            }
            pose = climb;
            velocity = up * std::copysign(speed, moved.y);
            spin = Vector3();
            axial_speed = 0;
            continue;
        }
        if (moved.length() > .008) {
            stop(r.chute ? 0 : belt, mu);
            break;
        }
        drift = next_drift;
        velocity = moved / h - drift;
        spin = next_spin;
        axial_speed = trial.y;
        pose = candidate;
        travel = proposed;
        offset = next_offset;
        if (travel >= r.length) {
            // The jaws only receive a body which physically fits the slot.
            // A pin can reach the end stop before its other end has turned.
            if (axis(pose.basis).angle_to(r.heading) > .001 || spin.length() > .1) continue;
            if ((pose.origin + axis(pose.basis) * half).distance_to(r.to) > .003) {
                if (offset.length() < .001 && moved.length_squared() < 1e-12) stop(belt, mu);
                break;
            }
            ++index;
            travel = 0;
            if (index == count || runs[index].chute) speed = 0;
        }
    }
    return pose;
}
