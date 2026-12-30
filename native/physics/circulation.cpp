#include "circulation.hpp"
#include "motor.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>
#include <numbers>

using namespace godot;

namespace {
constexpr double pi = std::numbers::pi;
constexpr Vector3 right(1, 0, 0);
} // namespace

void GsCirculation::_bind_methods() {
#define CIRC(method, ...) ClassDB::bind_method(D_METHOD(#method, __VA_ARGS__), &GsCirculation::method)
    CIRC(configure, "top", "bottom", "gear_radius", "path_length", "spacing", "switch_window", "keys");
    CIRC(add_flight, "rest", "s", "angle_deg");
    CIRC(set_payloads, "advance", "kg", "tension");
    CIRC(link_points, "advance");
    CIRC(link_loads, "advance");
    CIRC(peak_tension, "advance");
    CIRC(link_buffer, "advance");
    CIRC(sprockets, "advance");
    CIRC(path, "s");
    CIRC(attitude, "s");
    CIRC(axle, "index", "advance");
    CIRC(flight_pose, "index", "advance");
    CIRC(seat, "s", "x");
    CIRC(pickup, "advance", "excluded");
    CIRC(crossings, "start", "end");
    CIRC(contact, "advance");
    CIRC(drive, "dt", "powered", "locked", "coupled", "blocked", "carried_kg", "wear", "belt_slip", "drag", "tension");
    CIRC(chain_travel, "dt", "ratio", "tension");
    ClassDB::bind_method(D_METHOD("state"), &GsCirculation::state);
    CIRC(restore, "saved");
    CIRC(swing, "motion", "target", "limit", "hz_rad", "dt");
    CIRC(rod, "lift", "speed", "target", "inertia", "frequency", "low", "high");
    CIRC(reaction, "compression", "velocity");
    CIRC(lift_force, "speed", "mass", "gravity");
    CIRC(station, "positions", "excluded", "midpoint", "approach", "center", "reach");
#undef CIRC
}

void GsCirculation::configure(Vector2 top, Vector2 bottom, double gear_radius, double path_length,
                              double spacing, Vector2 switch_window, const PackedVector2Array &keys) {
    if (gear_radius <= 0 || path_length <= 0 || spacing <= 0 || top.y <= bottom.y) return;
    upper = top;
    lower = bottom;
    length = path_length;
    pitch = spacing;
    chain.mount(upper.y - lower.y, length);
    // The EC window is measured down from the top of the return run.
    // Express its edges in shaft travel once, including polygonal action.
    ec = Vector2(chain.return_phase(switch_window.x - length / 2),
                 chain.return_phase(switch_window.y - length / 2));
    cam = keys;
    flights.clear();
    solved_at.reset();
    payload_kg = 0.;
    chain_tension = 2;
}

double GsCirculation::loop(double s) const {
    return s - length * std::floor(s / length);
}

Vector2 GsCirculation::path(double s) const {
    if (!chain.nominal) return {};
    const auto p = chain.point(s);
    return {real_t(lower.x + p.y), real_t(lower.y + p.z)};
}

double GsCirculation::attitude(double s) const {
    if (cam.is_empty()) return 0;
    s = loop(s);
    for (int i = 1; i < cam.size(); ++i) {
        const auto a = cam[i - 1], b = cam[i];
        if (s <= b.x) return std::lerp(double(a.y), double(b.y), b.x > a.x ? (s - a.x) / (b.x - a.x) : 0.);
    }
    return cam[cam.size() - 1].y;
}

void GsCirculation::add_flight(const Transform3D &rest, double s, double angle_deg) {
    if (!chain.nominal || flights.size() >= 30) return;
    // An absent shovel leaves its pair of long pins empty. Subsequent
    // shovels keep their own material link IDs.
    const double distance = flights.empty() ? 0. : loop(s - flights.front().s);
    const int link = int(std::round(distance / chain.nominal)) % chain.count;
    flights.push_back({rest, s, angle_deg, link});
    chain.attach(link, 0.);
    solved_at.reset();
}

double GsCirculation::phase(double advance) const {
    return (flights.empty() ? 0. : flights.front().s) + advance;
}

void GsCirculation::solve(double advance) const {
    if (solved_at != advance) {
        chain.solve(phase(advance), chain_tension);
        solved_at = advance;
    }
}

void GsCirculation::set_payloads(double advance, const PackedFloat32Array &kg, int tension) {
    if (!chain.nominal) return;
    payload_kg = 0.;
    for (int i = 0; i < int(flights.size()); ++i) {
        const double mass = i < kg.size() ? std::max(0.f, kg[i]) : 0.;
        chain.attach(flights[i].link, mass);
        payload_kg += mass;
    }
    chain_tension = tension;
    solved_at.reset();
    solve(advance);
}

PackedVector2Array GsCirculation::link_points(double advance) const {
    PackedVector2Array points;
    if (!chain.nominal) return points;
    solve(advance);
    points.resize(chain.count);
    auto *out = points.ptrw();
    for (const auto &a : chain.links) *out++ = Vector2(lower.x + a.y, lower.y + a.z);
    return points;
}

PackedVector2Array GsCirculation::link_loads(double advance) const {
    PackedVector2Array loads;
    if (!chain.nominal) return loads;
    solve(advance);
    loads.resize(chain.count);
    auto *out = loads.ptrw();
    for (const auto &a : chain.links) *out++ = Vector2(a.tension, a.wheel);
    return loads;
}

double GsCirculation::peak_tension(double advance) const {
    if (!chain.nominal) return 0.;
    solve(advance);
    double peak = 0.;
    for (const auto &link : chain.links) peak = std::max(peak, link.tension);
    return peak;
}

PackedFloat32Array GsCirculation::link_buffer(double advance) const {
    PackedFloat32Array buffer;
    if (!chain.nominal) return buffer;
    solve(advance);
    // MultiMesh uses three rows of four floats. Both sides share this
    // buffer, each mounted on its own top bearing. +X is the axle and
    // +Y spans one nominal pitch from this roller to the next.
    buffer.resize(chain.count * 12);
    auto *row = buffer.ptrw();
    const double chord = (upper.y - lower.y) / chain.straight;
    for (int i = 0; i < chain.count; ++i, row += 12) {
        const auto &a = chain.links[i], &b = chain.links[(i + 1) % chain.count];
        const double y = b.z - a.z, z = a.y - b.y;
        row[0] = 1; row[1] = row[2] = row[3] = 0;
        row[4] = 0; row[5] = y / chain.nominal; row[6] = -z / chord; row[7] = a.z + lower.y - upper.y;
        row[8] = 0; row[9] = z / chain.nominal; row[10] = y / chord; row[11] = -a.y;
    }
    return buffer;
}

Vector4 GsCirculation::sprockets(double advance) const {
    if (!chain.nominal) return {};
    // Identical tooth counts and an integer number of links on each
    // straight run lock the two shafts in phase.
    const double angle = chain.angle(phase(advance));
    return {real_t(angle), real_t(angle), real_t(chain.radius), real_t(chain.teeth)};
}

Vector3 GsCirculation::axle(int index, double advance) const {
    if (index < 0 || index >= int(flights.size())) return {};
    const Flight &f = flights[index];
    solve(advance);
    const auto &pin = chain.links[f.link];
    return {f.rest.origin.x, real_t(lower.y + pin.z), real_t(-lower.x - pin.y)};
}

// Unloaded service placement only. A live shovel rotates on a Jolt pin joint.
Transform3D GsCirculation::flight_pose(int index, double advance) const {
    if (index < 0 || index >= int(flights.size())) return {};
    const Flight &f = flights[index];
    const double theta = (attitude(f.s + advance) - f.angle) * (pi / 180);
    return {Basis(right, theta) * f.rest.basis, axle(index, advance)};
}

Vector3 GsCirculation::seat(double s, double x) const {
    const auto p = path(s);
    const double angle = attitude(s) * pi / 180;
    // The inclined tray receives the belly just behind the rolled bead.
    // As it levels, the pin settles into its normal riding position.
    const double tip = loop(s) > length - .12 ? std::clamp(angle / .7, 0., 1.) : 0.;
    const Vector3 offset(0, .068 - .003 * tip, .060 - .014 * tip);
    return Vector3(x, p.y, -p.x) + Basis(right, angle).xform(offset);
}

int GsCirculation::pickup(double advance, int excluded) const {
    for (int i = 0; i < int(flights.size()); ++i) {
        // Allow the guides to centre the pin while the shovel is
        // approaching the lower gear, before its bead dips under the ramp.
        const double s = loop(flights[i].s + advance);
        if (!(excluded & (1 << i)) && (s >= length - .165 || s <= .045)) return i + 1;
    }
    return 0;
}

// Count each actual roller's sweep across the leading edge. The open
// left endpoint prevents double counts on successive boundary samples.
int GsCirculation::crossings(double start, double end) const {
    if (!(end > start)) return 0;
    int entries = 0;
    for (const Flight &f : flights) {
        const double before = std::floor((start + f.s - ec.x) / length);
        const double after = std::floor((end + f.s - ec.x) / length);
        entries += int(after - before);
    }
    return entries;
}

bool GsCirculation::contact(double advance) const {
    for (const Flight &f : flights) {
        const auto s = loop(f.s + advance);
        if (s >= ec.x && s <= ec.y) return true;
    }
    return false;
}

// Estimated 60 Hz four-pole motor, belt losses and reflected inertia.
// The half-horsepower rating comes from OSM 2-25. Current, heating and
// protective cutouts use the common motor condition model in the scene.
Vector4 GsCirculation::drive(double dt, bool powered, bool locked, bool coupled, bool blocked,
                            double carried_kg, double wear, double belt_slip, double drag, int tension) {
    constexpr double rated = 60 * pi;
    constexpr double watts = .5 * 745.7 * .78;
    constexpr double capacity = watts / rated;
    // Keep the existing empirical feed losses. Replace the nominal lift
    // portion with the actual drive torque reflected by the chain pair.
    const double lever = chain.nominal / chain.step;
    const double lift_kg = lever > 0 ? chain.torque_nm / (lever * chain.gravity) : 0.;
    const double weight_drag = std::clamp((carried_kg - payload_kg + lift_kg) * .01575, 0., .42);
    const double preload = tension > 2 ? .16 : 0;
    const double effort = coupled ?
        (blocked ? .95 : .46 + weight_drag + .24 * wear + drag + preload) : .05;
    const double slip = coupled ? std::clamp((blocked ? .35 : wear * .15) + belt_slip, 0., 1.) : 1.;
    const auto step = gs::rotor(dt, omega, rated, watts, .0018, capacity * effort, 2.2, powered, locked);
    omega = step.omega;
    // No backdrive across the stopped feed clutch. Rotor coast still
    // contributes to the next start. The driven belt can slip under load.
    const double ratio = powered && dt > 0 ? step.radians / (dt * rated) * (1 - slip) : 0;
    return Vector4(std::clamp(step.torque / capacity, 0., 1.), omega / rated, slip, ratio);
}

double GsCirculation::chain_travel(double dt, double ratio, int tension) {
    // A slack chain first takes up play, then skips under load. Zero
    // tension represents a separated chain and transmits no displacement.
    if (tension != 1 || ratio <= 0) slack = tension == 1 ? .018 : 0;
    const double drive = pitch / 2.5 * dt * std::max(0., ratio);
    const double takeup = std::min(drive, slack);
    slack -= takeup;
    if (tension <= 0) return 0;
    return (drive - takeup) * (tension == 1 ? .34 : 1.);
}

Vector2 GsCirculation::state() const { return {real_t(omega), real_t(slack)}; }

void GsCirculation::restore(Vector2 saved) {
    omega = saved.x;
    slack = saved.y;
}

// Semi-implicit rotary spring with hard stops, integrated at <= 1/240 s.
Vector2 GsCirculation::swing(Vector2 motion, double target, double limit, double hz_rad, double dt) const {
    double angle = motion.x, speed = motion.y;
    while (dt > 0) {
        const auto h = std::min(dt, 1. / 240.);
        speed += hz_rad * (hz_rad * (target - angle) - 1.5 * speed) * h;
        angle = std::clamp(angle + speed * h, 0., limit);
        if (angle == target) {
            speed = 0;
            break;
        }
        dt -= h;
    }
    return {real_t(angle), real_t(speed)};
}

Vector3 GsCirculation::rod(double lift, double speed, double target, double inertia, double frequency,
                          double low, double high) const {
    const auto limited = std::clamp(lift, low, high);
    return Vector3(limited, speed * (lift - limited) < 0 ? 0. : speed,
                   inertia * frequency * frequency * (limited - target));
}

Vector3 GsCirculation::reaction(Vector3 compression, Vector3 velocity) const {
    return (compression * 3100 - velocity * 100).limit_length(58);
}

double GsCirculation::lift_force(double speed, double mass, double gravity) const {
    return std::min(26., mass * std::clamp(gravity + (pitch / 2.5 - speed) * 20., 0., 16.));
}

// The guide selects a run. After the crossover only outside flaps remain
// reachable. Occupancy includes the bows and other in-flight reservations.
int GsCirculation::station(const PackedVector3Array &positions, int excluded, Vector3 midpoint,
                          Vector3 approach, double center, double reach) const {
    if (positions.size() != 10) return 0;
    constexpr int left[] = {8, 5, 2, 1, 4, 7};
    constexpr int right_run[] = {9, 6, 3, 10};
    const bool outside = std::abs(midpoint.x - center) >= .31;
    int result = 0;
    double closest = INFINITY;
    auto search = [&](const auto &run) {
        for (const int slot : run) {
            if (excluded & (1 << (slot - 1))) continue;
            const auto p = positions[slot - 1];
            const bool outer = slot == 4 || slot == 7 || slot == 10;
            if (outside && (!outer || p.z > midpoint.z + reach)) continue;
            if (!outside && !outer && p.z < midpoint.z - reach) continue;
            const double distance = approach.distance_squared_to(p);
            if (distance < closest) {
                result = slot;
                closest = distance;
            }
        }
    };
    if (midpoint.x < center) search(left);
    else search(right_run);
    return result;
}
