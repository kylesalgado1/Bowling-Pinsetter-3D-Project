#include "jaws.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;
namespace {
// Shaft spacing and steel arm length come from pinsetter/table.py.
// Effective moving mass, spring, damping, solenoid pull, soft facing and
// stops are estimates. Distances in m, angles in rad, forces in N.
constexpr double shaft = .052, steel = .021, pad = .0065;
constexpr double inner = shaft - steel - pad, outer = .044;
constexpr double preload = 24., spring = 650., damper = 24.;
constexpr double arm_mass = .19, solenoid = 51.;
constexpr double step = 1. / 480.;
double closing_force(double gap) { return preload + spring * (gap - inner); }
}

void GsJaws::_bind_methods() {
#define JAW(method, ...) ClassDB::bind_method(D_METHOD(#method __VA_OPT__(,) __VA_ARGS__), &GsJaws::method)
    JAW(reset, "radius", "offset");
    JAW(advance, "dt", "energized", "radius", "offset", "fits");
    JAW(opening, "side");
    JAW(rotation, "side");
    JAW(force_n, "side");
    JAW(blocked, "side");
    JAW(clear);
    JAW(gripped);
    JAW(retention, "rated");
    JAW(slide, "dt", "mass", "gravity", "vertical", "friction");
    JAW(slip_m_s);
#undef JAW
}

double GsJaws::angle(double gap) {
    return std::acos(std::clamp((shaft - gap) / (steel + pad), 0., 1.));
}

double GsJaws::stop(int side, double radius, double offset) {
    return radius > 0. ? radius + (side ? offset : -offset) : 0.;
}

void GsJaws::reset(double radius, double offset) {
    for (int i = 0; i < 2; ++i) {
        const double edge = stop(i, radius, offset);
        auto &arm = arms[i];
        arm = {};
        arm.gap = std::clamp(edge, inner, outer);
        if (edge >= inner && edge <= outer) arm.force = closing_force(arm.gap);
    }
    slip = slip_speed = 0.;
}

bool GsJaws::advance(double dt, bool energized, double radius, double offset, const Callable &fits) {
    bool moved = false;
    for (int i = 0; i < 2; ++i) {
        const double edge = stop(i, radius, offset);
        const double limit = std::clamp(edge, inner, outer);
        const double pull = energized ? solenoid : 0.;
        auto &arm = arms[i];
        arm.blocked = false;
        for (double left = std::clamp(dt, 0., .04); left > 1e-10; left -= step) {
            const double h = std::min(left, step);
            // Semi-implicit damping, inelastic unilateral stops. A blocked
            // arm stores spring deflection but no hidden actuator travel.
            const double force = pull - closing_force(arm.gap);
            const double speed = (arm.speed + h * force / arm_mass) / (1. + h * damper / arm_mass);
            const double next = std::clamp(arm.gap + speed * h, limit, outer);
            if (next != arm.gap && fits.is_valid() && !bool(fits.call(i, (i ? 1 : -1) * angle(next)))) {
                arm.speed = arm.force = 0.;
                arm.blocked = true;
                break;
            }
            moved |= next != arm.gap;
            arm.gap = next;
            arm.speed = next == limit || next == outer ? 0. : speed;
            arm.force = next == edge ? std::max(0., -force) : 0.;
            if (arm.speed == 0.) break;
        }
    }
    if (radius <= 0.) slip = slip_speed = 0.;
    return moved;
}

double GsJaws::opening(int side) const { return arms[side == 1].gap; }
double GsJaws::rotation(int side) const { return (side == 1 ? 1 : -1) * angle(opening(side)); }
double GsJaws::force_n(int side) const { return arms[side == 1].force; }
bool GsJaws::blocked(int side) const { return arms[side == 1].blocked; }
bool GsJaws::clear() const { return std::min(arms[0].gap, arms[1].gap) >= .039; }
bool GsJaws::gripped() const { return std::min(arms[0].force, arms[1].force) > 0.; }

double GsJaws::retention(double rated) const {
    // The trough supports a little lateral load even with the pads open.
    const double normal = arms[0].force + arms[1].force;
    return rated * std::clamp(normal / (2 * preload), .08, 1.);
}

double GsJaws::slide(double dt, double mass, double gravity, double vertical, double friction) {
    // Resolve weight along the pin and into the trough. Its contact
    // contributes friction until the holder swings fully plumb.
    const double axis = std::clamp(vertical, 0., 1.);
    const double bed = gravity * std::sqrt(1. - axis * axis);
    const double grip = (arms[0].force + arms[1].force) / std::max(.01, mass);
    const double accel = gravity * axis - std::max(0., friction) * (bed + grip);
    const double h = std::clamp(dt, 0., .04);
    const double speed = std::max(0., slip_speed + accel * h);
    slip += .5 * h * (slip_speed + speed);
    slip_speed = speed;
    return slip;
}
