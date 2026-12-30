#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace gs {

// Extended elevator rig. Both strands use the same solved roller positions
// because the long shovel pins hold them in step. Loads are per strand.
// Each strand carries 14 evenly spaced shovels. Half a circuit runs
// through 115 straight pitches and 11 pockets on the next sprocket.
class ElevatorChain {
public:
    static constexpr int count = 14 * 18, teeth = 22;
    static constexpr int straight = (count - teeth) / 2, half = count / 2;
    static constexpr double step = 2 * std::numbers::pi / teeth;
    static constexpr double gravity = 9.8;
    static constexpr double link_kg = .014, empty_shovel_kg = .70;

    struct Link {
        double y, z;           // roller relative to lower axle (Blender axes)
        double tension;        // span from this roller to its successor, N
        int wheel, tooth;      // +1 drive, -1 idler, 0 free
    };
    std::array<Link, count> links{};
    double radius{}, nominal{}, torque_nm{};

    void mount(double height, double length) {
        // The imported 56 mm circle and axle spacing were rounded for a
        // smooth strip. Fit the polygon to the fixed bearings. On this rig
        // the fitted chord is 15.864 mm versus 15.875 mm nominal (-0.07%).
        nominal = length / count;
        chord = height / straight;
        radius = chord / (2 * std::sin(step * .5));
        mass.fill(link_kg);
        links = {};
        torque_nm = 0.;
    }

    void attach(int link, double kg) {
        mass[link] = link_kg + .5 * (empty_shovel_kg + kg);
    }

    // Both sprockets roll through exactly one pocket per nominal pitch.
    // A full chain turn does not return a marked tooth to its old position.
    double angle(double s) const {
        return -std::fmod(s / nominal, double(teeth)) * step;
    }

    Link point(double s) const {
        const Phase p(s, nominal);
        return roller(p, p.first);
    }

    // Invert the straight run's chordal motion at a fixed switch height.
    // The returned coordinate is in the same nominal metres as the drive.
    double return_phase(double below_top) const {
        const double n = std::round(below_top / chord);
        const double ratio = std::clamp((below_top - n * chord) / radius, -1., 1.);
        return (half + n + std::asin(ratio) / step) * nominal;
    }

    void solve(double s, int tension) {
        const Phase phase(s, nominal);
        int i = (count - phase.first) % count;
        double pull = 0.;
        // Virtual work at the sprocket. One radian of wheel travel lifts
        // a roller by -y metres, including the ripple between successive
        // teeth. Uniform chain weight cancels around the closed loop.
        for (int k = 0; k < count; ++k) {
            auto &a = links[i];
            a = roller(phase, k);
            if (tension <= 0) a.wheel = 0;
            else {
                a.tension = -a.y / radius * mass[i] * gravity;
                pull += a.tension;
            }
            i = (i + 1) % count;
        }
        torque_nm = 2. * radius * pull; // common drive shaft, both strands
        if (tension <= 0) return;
        // Quasi-static tension balance. A roller carries the preceding
        // link force plus its own projected load. Engaged drive teeth
        // share the net pull, the free idler redirects it. Preloads in N
        // are estimates. The lowest span cannot sustain compression.
        double running = 0., lowest = 0.;
        for (int k = 0; k < count; ++k) {
            auto &a = links[i];
            running += a.tension - (a.wheel == 1 ? pull / (teeth / 2) : 0.);
            lowest = std::min(lowest, running);
            a.tension = running;
            i = (i + 1) % count;
        }
        const double preload = tension == 1 ? 12. : (tension == 2 ? 70. : 170.);
        for (auto &a : links) a.tension += std::max(preload, -lowest);
    }

private:
    std::array<double, count> mass{};
    double chord{};

    // While a sprocket turns through half a pitch either way, the
    // tangent runs follow its first and last engaged rollers. Transfer
    // to the next slot at the half-pitch crossing preserves all chords.
    struct Phase {
        int first, pocket;
        double angle, cosine, sine;
        Phase(double s, double pitch) {
            const double f = s / pitch;
            const double n = std::floor(f + .5);
            first = (int(std::fmod(n, double(count))) + count) % count;
            pocket = (int(std::fmod(n, double(teeth))) + teeth) % teeth;
            angle = (f - n) * step;
            cosine = std::cos(angle);
            sine = std::sin(angle);
        }
    };

    Link roller(const Phase &phase, int slot) const {
        const int k = slot % half;
        const bool rising = slot < half;
        const double sign = rising ? 1. : -1.;
        const double base = rising ? 0. : straight * chord;
        if (k < straight)
            return {-sign * radius * phase.cosine,
                    base + sign * (k * chord + radius * phase.sine), 0., 0, -1};
        const int j = k - straight;
        const double a = phase.angle + j * step;
        const int tooth = (phase.pocket - j + (rising ? teeth : teeth / 2)) % teeth;
        return {-sign * radius * std::cos(a),
                base + sign * (straight * chord + radius * std::sin(a)), 0.,
                rising ? 1 : -1, tooth};
    }
};

} // namespace gs
