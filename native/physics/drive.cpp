#include "drive.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>

namespace godot {
void GsDrive::_bind_methods() {
    ClassDB::bind_method(D_METHOD("set_health"), &GsDrive::set_health);
    ClassDB::bind_method(D_METHOD("set_hardware"), &GsDrive::set_hardware);
    ClassDB::bind_method(D_METHOD("health"), &GsDrive::health);
    ClassDB::bind_method(D_METHOD("duty"), &GsDrive::duty);
    ClassDB::bind_method(D_METHOD("travel"), &GsDrive::travel);
}

void GsDrive::set_health(double heat, double wear, double contacts, double amps, double hours,
                         double cw, double ccw, double belt, double shift) {
    auto &c = condition;
    c.heat = heat; c.wear = wear; c.contacts = contacts; c.amps = amps;
    c.hours = hours; c.cw = cw; c.ccw = ccw; c.belt = belt; c.shift = shift;
}

void GsDrive::set_hardware(int tension, int airflow, int aging, bool tripped, bool reverse,
                           bool loose, bool removed, bool stuck, bool isolated, bool connected,
                           bool sweep, bool distributor) {
    auto &c = condition;
    c.tension = tension; c.airflow = airflow; c.aging = aging;
    c.tripped = tripped; c.reverse = reverse; c.loose = loose;
    c.removed = removed; c.stuck = stuck; c.isolated = isolated;
    c.connected = connected; c.sweep = sweep; c.distributor = distributor;
}

PackedFloat64Array GsDrive::health() const {
    const auto &c = condition;
    return {c.heat, c.wear, c.contacts, c.amps, c.hours, c.cw, c.ccw, c.belt, c.shift,
            double(c.tension), double(c.tripped), double(c.reverse)};
}

PackedFloat64Array GsDrive::duty(double dt, bool live, bool reverse, double torque, double speed, double slip) {
    if (dt > 0.) condition.duty(dt, live, reverse, torque, speed, slip);
    return health();
}

PackedFloat64Array GsDrive::travel(double dt, bool sweep, double rated, double omega, double kg,
                                   double wear, bool supply, bool locked, bool reverse, bool duty_model) {
    gs::Shaft axis{omega};
    if (std::isfinite(dt) && rated > 0.)
        axis.step(dt, sweep, rated, kg, wear, supply, locked, reverse, duty_model ? &condition : nullptr);
    return {axis.elapsed, axis.omega, axis.torque, axis.drag, axis.slip, axis.brake, axis.reaction,
            double(axis.powered), double(axis.braking), double(axis.jammed), axis.motor_rpm};
}

void GsLinkage::_bind_methods() {
    ClassDB::bind_method(D_METHOD("carrier"), &GsLinkage::carrier);
    ClassDB::bind_method(D_METHOD("drop"), &GsLinkage::drop);
    ClassDB::bind_method(D_METHOD("travel"), &GsLinkage::travel);
    ClassDB::bind_method(D_METHOD("phase"), &GsLinkage::phase);
    ClassDB::bind_method(D_METHOD("contact"), &GsLinkage::contact);
    ClassDB::bind_method(D_METHOD("worn_level"), &GsLinkage::worn_level);
}

double GsLinkage::carrier(double at, double end, bool off_spot) const {
    // The short stroke can bottom on a displaced pin while the cam rotates.
    if (!off_spot) return at;
    return at <= end * .5 ? std::min(at, .52) : std::max(at, end - .52);
}

Vector2 GsLinkage::drop(double dt, double time, double span, double omega) const {
    // Effective pendulum and viscous attenuator. The clip's angle is linear
    // in its coordinate. A rigid contact cancels omega in the scene adapter.
    constexpr double max_angle = gs::tau * 75. / 360.;
    if (span <= 0. || !std::isfinite(dt)) return {real_t(time), 0};
    double angle = time * max_angle / span;
    for (double left = dt; left > 1e-12 && angle < max_angle; left -= gs::tick) {
        const double h = std::min(left, gs::tick);
        const double acceleration = 9.81 / .295 * std::cos(angle - .36) - 6. * omega;
        const double next = std::max(0., omega + acceleration * h);
        angle += (omega + next) * .5 * h;
        omega = next;
    }
    if (angle >= max_angle) return {real_t(span), 0};
    return {real_t(angle / max_angle * span), real_t(omega)};
}

int GsLinkage::travel(double displacement, double range) const {
    return range > 0. ? int(std::round(std::clamp(displacement / range, 0., 2.) * 1000.)) : 0;
}
int GsLinkage::phase(double time, double start, double end) const {
    return std::min(1000, travel(time - start, end - start));
}
bool GsLinkage::contact(double displacement, double threshold, double hysteresis, bool prior) const {
    return displacement >= threshold - (prior ? hysteresis : 0.);
}

bool GsLinkage::worn_level(bool target, int64_t elapsed_ms) const {
    // Estimated delayed make/break, one rebound, then settle. No wall clock.
    return (elapsed_ms < 8 || (elapsed_ms >= 12 && elapsed_ms < 18)) ? !target : target;
}
}
