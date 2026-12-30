#pragma once
#include <algorithm>
#include <cmath>
#include <numbers>

namespace gs {
constexpr double tick = 1.0 / 480.0;
constexpr double tau = 2.0 * std::numbers::pi;
constexpr double reserve = 1.025;
constexpr double hp = 745.7;
constexpr double efficiency = .78;

struct MotorStep {
    double omega, torque, drag, current, radians;
};

inline double current_ratio(double effort, double speed) {
    const double slip = 1.0 - std::clamp(speed, 0.0, 1.0);
    return .42 + std::clamp(effort, 0.0, 1.0) * (.58 + 4.50 * slip * slip);
}

// SI, non-negative speed along the commanded direction. Integrate only
// to the first stop. A resisting load cannot propel a disconnected rotor.
inline MotorStep rotor(double dt, double omega, double target_rad_s, double rated_watts,
                       double inertia, double load_nm, double rated_amps, bool powered,
                       bool locked, double brake_nm = 0.0) {
    if (target_rad_s <= 0 || inertia <= 0 || rated_watts <= 0 || dt <= 0) return {};
    const double capacity = rated_watts / target_rad_s;
    MotorStep out{std::max(0., omega), 0., std::max(0., load_nm) + std::max(0., brake_nm), 0., 0.};
    for (double left = dt; left > 1e-12; left -= tick) {
        const double h = std::min(left, tick);
        const double speed = locked ? 0. : out.omega / target_rad_s;
        const double effort = powered ? std::clamp(.115 + 6. * (1. - speed), 0., 1.) : 0.;
        out.torque = capacity * effort;
        if (locked) {
            out.omega = 0.;
            out.drag = std::max(out.drag, out.torque);
            break;
        }
        const double acceleration = (out.torque - out.drag) / inertia;
        const double moving = acceleration < 0 ? std::min(h, -out.omega / acceleration) : h;
        const double next = std::clamp(out.omega + acceleration * h, 0., target_rad_s);
        out.radians += (out.omega + next) * .5 * moving;
        out.omega = next;
        if (next == 0) break;
    }
    out.current = powered ? rated_amps * current_ratio(out.torque / capacity, out.omega / target_rad_s) : 0.;
    return out;
}

// Persistent state is exchanged with the game's existing per-drive checkpoint.
// All parameters except the table fuse rating and motor hp are estimates.
struct Condition {
    double heat{}, wear{}, contacts{}, amps{}, hours{}, cw{}, ccw{}, belt{}, shift{};
    int tension{2}, airflow{100}, aging{1};
    bool tripped{}, reverse{}, loose{}, removed{}, stuck{}, isolated{}, connected{true};
    bool sweep{}, distributor{};

    bool open(bool back) const {
        return !connected || tripped || contacts >= 1 || (!sweep && !distributor && (back ? ccw : cw) >= 1);
    }
    bool uncoupled() const { return removed || belt >= 1 || tension == 0; }
    bool seized() const { return stuck || wear >= 1; }
    double slip() const { return (tension == 1 ? .30 : 0.) + (loose ? .14 : 0.); }
    double drag() const { return tension == 4 ? .42 : tension == 3 ? .11 : 0.; }

    static double fuse(double prior, double ratio, double dt) {
        if (prior >= 1) return 1.;
        const double decay = std::exp(-dt / 12.);
        const double excess = std::max(0., ratio * ratio - 1.);
        return std::min(1., prior * decay + excess * 12. * (1. - decay) / 1.25);
    }

    void duty(double dt, bool live, bool back, double effort, double speed, double slip_fraction) {
        speed = std::clamp(speed, 0., 1.);
        effort = std::clamp(effort, 0., 1.);
        double relative = 0.;
        if (live && !open(back)) {
            relative = current_ratio(effort, speed);
            const bool start = amps == 0 || back != reverse;
            reverse = back;
            amps = relative * (sweep ? 1.1 : 2.2);
            hours += dt / 3600.;
            if (!uncoupled()) {
                const double work = speed * (.4 + 2. * effort * effort + 3. * slip_fraction);
                const double exposure = dt * aging * work / 360000.;
                wear = std::min(1., wear + exposure * (1. + 16. * drag()));
                belt = std::min(1., belt + exposure * (.5 + slip() * 20. + 600. * drag() * drag()));
                if (loose) {
                    shift += dt * speed;
                    while (shift >= 1.5 && tension > 0) {
                        shift -= 1.5;
                        --tension;
                    }
                    if (!tension) shift = 0.;
                }
            }
            contacts = std::min(1., contacts + aging * (start + dt * relative * relative / 8.) / 90000.);
        } else {
            speed = amps = 0.;
        }
        const double cooling = (.20 + .008 * airflow) * (.48 + .52 * speed);
        const double decay = std::exp(-dt * cooling / 36.);
        heat = std::min(1., heat * decay + .90 * relative * relative / cooling * (1. - decay));
        if (heat >= 1) tripped = true;
        if (heat <= .60) tripped = false;
        if (!sweep && !distributor) {
            cw = fuse(cw, reverse ? 0. : amps / 8., dt);
            ccw = fuse(ccw, reverse ? amps / 8. : 0., dt);
        }
    }
};

struct Shaft {
    double omega{}, torque{}, drag{}, slip{}, brake{}, reaction{}, elapsed{}, motor_rpm{};
    bool powered{}, braking{}, jammed{};
    void step(double delta, bool sweep, double rated, double mass, double wear,
              bool supply, bool blocked, bool ccw, Condition *condition) {
        const double watts = (sweep ? .25 : .5) * hp * efficiency;
        const double capacity = watts / rated;
        const double arm = sweep ? .16 : .095;
        const double moment = (sweep ? .32 : .65) + mass * arm * arm;
        const double load = 9.81 * mass * arm * (sweep ? .28 : 1.);
        for (double left = delta; left > 1e-12; left -= tick) {
            const double dt = std::min(left, tick);
            if (condition) wear = condition->wear;
            const bool live = supply && (!condition || (!condition->open(ccw) && !condition->isolated));
            const bool coupled = !condition || !condition->uncoupled();
            powered = live && coupled;
            braking = !live && coupled;
            jammed = blocked || (coupled && condition && condition->seized());
            const double loss = .08 + .42 * wear + (condition && coupled ? condition->drag() : 0.);
            const double passive = load + capacity * loss;
            brake = reaction = slip = 0.;
            if (!sweep && !powered && !jammed) {
                omega = torque = 0.;
                brake = coupled ? load : 0.;
                drag = load;
            } else {
                const double resistance = passive + (powered && !jammed ? capacity * .035 * omega / rated : 0.);
                if (sweep && braking && omega > 0 && !jammed) brake = capacity * .8;
                const auto m = rotor(dt, omega, rated, watts, moment, resistance, 0., powered, jammed, brake);
                omega = m.omega;
                torque = m.torque;
                drag = m.drag;
                if (jammed) {
                    reaction = std::max(0., torque - passive);
                    if (condition && condition->stuck) brake = reaction;
                } else if (powered) {
                    slip = std::clamp(wear * (.10 + .12 * drag / capacity), 0., .35)
                         + (condition ? condition->slip() : 0.);
                }
                elapsed += m.radians * reserve / rated * (1. - slip);
            }
            double speed = omega / rated;
            double effort = torque / capacity;
            if (condition) {
                if (live && !coupled) {
                    speed = condition->seized() ? 0. : .99;
                    effort = condition->seized() ? 1. : .05;
                    slip = condition->seized() ? 0. : 1.;
                }
                condition->duty(dt, live, ccw, effort, speed, slip);
            }
            // Estimated 60 Hz four-pole motor and corresponding reduction.
            motor_rpm = coupled || live ? 1800. * speed : 0.;
        }
    }
};
}
