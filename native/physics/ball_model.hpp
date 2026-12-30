// The bowling ball on the boards: a weight block that is not a sphere, one
// contact patch, and the oil that changes sides under it. Plain C++ so that
// ball_test.cpp can check it without the engine. Metres, kilograms, seconds.
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>
#include <vector>

namespace gs {

struct Vec {
    double x = 0, y = 0, z = 0;
    Vec operator+(Vec b) const { return {x + b.x, y + b.y, z + b.z}; }
    Vec operator-(Vec b) const { return {x - b.x, y - b.y, z - b.z}; }
    Vec operator*(double s) const { return {x * s, y * s, z * s}; }
    double dot(Vec b) const { return x * b.x + y * b.y + z * b.z; }
    Vec cross(Vec b) const { return {y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x}; }
    double length() const { return std::sqrt(dot(*this)); }
    Vec unit() const { const double n = length(); return n > 0 ? *this * (1 / n) : Vec{}; }
};

// Columns are the ball's own axes in world coordinates.
struct Turn {
    Vec x{1, 0, 0}, y{0, 1, 0}, z{0, 0, 1};
    Vec out(Vec b) const { return x * b.x + y * b.y + z * b.z; }
    Vec in(Vec w) const { return {x.dot(w), y.dot(w), z.dot(w)}; }
    Turn turned(Vec angle) const {
        const double a = angle.length();
        if (a < 1e-15) return *this;
        const Vec n = angle * (1 / a);
        const double c = std::cos(a), s = std::sin(a);
        const auto spin = [&](Vec v) { return v * c + n.cross(v) * s + n * (n.dot(v) * (1 - c)); };
        return {spin(x), spin(y), spin(z)};
    }
};

inline double smooth(double low, double high, double value) {
    const double t = std::clamp((value - low) / (high - low), 0., 1.);
    return t * t * (3 - 2 * t);
}

constexpr double ball_gravity = 9.81;
constexpr double oil_mu = .04;
constexpr double dry_mu = .20;

// The film of one lane. A cell holds the share of the dressed film that is
// gone (0 to 1). Below zero it holds oil that a ball brought there.
struct Lane {
    static constexpr int boards = 39, rows = 32;
    static constexpr double row = .5;
    double half_width = 0, length = 0;

    int cell(double x, double distance) const {
        const int board = int(std::clamp((x / half_width + 1) * .5 * boards, 0., double(boards - 1)));
        return int(std::clamp(distance / row, 0., double(rows - 1))) * boards + board;
    }
    bool covers(double distance) const { return half_width > 0 && distance >= 0 && distance < rows * row; }
    double dressed(double x, double distance) const {
        const double outer = smooth(.35, .97, std::abs(x) / half_width);
        return (1 - smooth(length - 1.25, length + 1.25, distance)) * (1 - .36 * outer);
    }
    static double film(double dressed, double worn) {
        return std::min(1., dressed * (1 - std::max(worn, 0.)) + std::max(-worn, 0.));
    }
    // Take `amount` (film times area, m²) off a cell, or leave it there if negative.
    void take(float &worn, double dressed, double amount) const {
        const double part = amount / (2 * half_width / boards * row);
        double w = worn;
        if (part > 0) {
            const double brought = std::min(std::max(-w, 0.), part);
            w += brought;
            if (part > brought && dressed > 1e-6) w += (part - brought) / dressed;
        } else {
            const double worn_part = dressed > 1e-6 ? std::min(std::max(w, 0.), -part / dressed) : 0;
            w -= worn_part;
            w += part + worn_part * dressed;
        }
        worn = float(std::clamp(w, -1., 1.));
    }
};

// Oil on the ball's surface, by latitude and longitude about the ball's X axis.
// The track of a delivery runs well clear of that axis.
struct Skin {
    static constexpr int columns = 256, lines = 128;
    static constexpr double patch = .005; // radius of the contact, m
    std::vector<float> oil = std::vector<float>(columns * lines);

    static const std::vector<Vec> &points() {
        static const std::vector<Vec> all = [] {
            std::vector<Vec> p(columns * lines);
            for (int j = 0; j < lines; ++j)
                for (int i = 0; i < columns; ++i) {
                    const double lat = ((j + .5) / lines - .5) * std::numbers::pi;
                    const double lon = ((i + .5) / columns - .5) * 2 * std::numbers::pi;
                    p[j * columns + i] = {std::sin(lat), std::cos(lat) * std::cos(lon), std::cos(lat) * std::sin(lon)};
                }
            return p;
        }();
        return all;
    }
    static double area(int cell, double radius) {
        const double lat = ((cell / columns + .5) / lines - .5) * std::numbers::pi;
        return radius * radius * std::cos(lat) * std::numbers::pi / lines * 2 * std::numbers::pi / columns;
    }
    // Visit the cells within the contact patch around a unit direction. The
    // weight falls from 1 in the middle to 0 at the edge, like the pressure.
    template <class F> static void around(Vec at, double radius, F &&visit) {
        constexpr double pi = std::numbers::pi;
        const double reach = patch / radius, near = std::cos(reach);
        const double lat = std::asin(std::clamp(at.x, -1., 1.)), lon = std::atan2(at.z, at.y);
        const int low = std::max(0, int(((lat - reach) / pi + .5) * lines));
        const int high = std::min(lines - 1, int(((lat + reach) / pi + .5) * lines));
        const double ring = std::max(1e-3, std::cos(lat) - reach);
        const int side = std::min(columns / 2, int(reach / ring / (2 * pi) * columns) + 1);
        const int middle = int((lon / (2 * pi) + .5) * columns);
        const auto &p = points();
        for (int j = low; j <= high; ++j)
            for (int k = -side; k < side + (side < columns / 2); ++k) {
                const int cell = j * columns + (middle + k + 2 * columns) % columns;
                const double inside = (p[cell].dot(at) - near) / (1 - near);
                if (inside > 0) visit(cell, inside);
            }
    }
    double film(Vec at, double radius) const {
        double sum = 0, all = 0;
        around(at, radius, [&](int cell, double weight) {
            sum += weight * oil[cell];
            all += weight;
        });
        return all > 0 ? sum / all : 0;
    }
    double total(double radius) const {
        double sum = 0;
        for (int i = 0; i < int(oil.size()); ++i) sum += oil[i] * area(i, radius);
        return sum;
    }
};

struct Ball {
    double mass = 0, radius = 0;
    // Moments about the ball's own axes. Y runs through the pin of the weight block.
    Vec moment;
    double grip = 1;    // friction of the cover against the house cover
    double uptake = 1;  // how readily the cover takes oil, against the house cover

    // `mean` stays what it was for the uniform ball. `differential` is the
    // difference between the largest and the smallest radius of gyration.
    void core(double mean, double differential) {
        const double gyration = std::sqrt(mean / mass);
        const double side = std::pow(gyration + differential / 3, 2);
        const double pin = std::pow(gyration - differential * 2 / 3, 2);
        const double scale = 3 * mean / (2 * side + pin);
        moment = {side * scale, pin * scale, side * scale};
    }
    Vec momentum(const Turn &t, Vec spin) const {
        const Vec b = t.in(spin);
        return t.out({b.x * moment.x, b.y * moment.y, b.z * moment.z});
    }
    Vec spin_of(const Turn &t, Vec momentum) const {
        const Vec b = t.in(momentum);
        return t.out({b.x / moment.x, b.y / moment.y, b.z / moment.z});
    }
    double energy(const Turn &t, Vec velocity, Vec spin) const {
        return .5 * mass * velocity.dot(velocity) + .5 * spin.dot(momentum(t, spin));
    }

    // Coulomb friction against the slip, never more than what ends the slip.
    Vec impulse(const Turn &t, Vec velocity, Vec spin, double mu, double dt) const {
        const Vec arm{0, -radius, 0};
        Vec slip = velocity + spin.cross(arm);
        slip.y = 0;
        const double speed = slip.length();
        if (speed < 1e-6 || mu <= 0 || dt <= 0) return {};
        // Response of the contact point to a unit impulse along X and along Z.
        const auto answer = [&](Vec j) { return j * (1 / mass) + spin_of(t, arm.cross(j)).cross(arm); };
        const Vec ax = answer({1, 0, 0}), az = answer({0, 0, 1});
        const double det = ax.x * az.z - az.x * ax.z;
        const Vec stop{-(slip.x * az.z - az.x * slip.z) / det, 0, -(ax.x * slip.z - slip.x * ax.z) / det};
        const double most = mu * mass * ball_gravity * dt;
        return stop.length() <= most ? stop : slip * (-most / speed);
    }

    // Without friction the angular momentum stays and the axis wanders around
    // the pin. The spin between two steps is the one for the ball's position
    // halfway, so the scheme runs the same forwards and backwards and loses
    // no energy. settle() is the spin at the step itself, wander() the next one.
    Vec settle(const Turn &t, Vec spin, double dt) const {
        return spin_of(t, momentum(t.turned(spin * (-.5 * dt)), spin));
    }
    Vec wander(const Turn &t, Vec spin, double dt) const {
        const Vec held = momentum(t, spin);
        for (int i = 0; i < 3; ++i) spin = spin_of(t.turned(spin * (.5 * dt)), held);
        return spin;
    }

    static double rolling_scale(Vec velocity, Vec spin, double radius, double drag, double dt) {
        const double speed = std::max(std::hypot(velocity.x, velocity.z), spin.length() * radius);
        return speed > 0 ? std::clamp(1 - drag * dt / speed, 0., 1.) : 0;
    }

    // The film splits where the ball touches: the wetter side gives. What the
    // ball gains is exactly what the lane loses. The share leaves about one
    // percent of a cell's film on a clean house ball that skids through it.
    double share_oil(const Turn &t, Vec velocity, Vec spin, Skin &skin, double film, double dt) const {
        const double lane_run = std::hypot(velocity.x, velocity.z) * dt;
        const double ball_run = std::hypot(spin.x, spin.z) * radius * dt;
        if (lane_run <= 0 && ball_run <= 0) return 0;
        constexpr double stride = Skin::patch * .6;
        constexpr double split = .054;
        const int steps = std::clamp(int(std::ceil(ball_run / stride)), 1, 48);
        // A cell stays under the patch for several strides. A ball that slides
        // meets more lane than it offers surface, so its surface takes more.
        const double stay = std::max(1., 2 * Skin::patch * steps / std::max(ball_run, 1e-9));
        const double under = steps == 1 ? 1 : stay;
        const double meets = std::max(lane_run, ball_run) / std::max(ball_run, 2 * Skin::patch);
        const double part = std::min(.5, split * uptake * meets / under);
        double gained = 0;
        for (int i = 0; i < steps; ++i) {
            const Vec at = t.turned(spin * (dt * (i + .5) / steps)).in({0, -1, 0});
            Skin::around(at, radius, [&](int cell, double weight) {
                const double change = (film - skin.oil[cell]) * part * weight;
                skin.oil[cell] += float(change);
                gained += change * Skin::area(cell, radius);
            });
        }
        return gained;
    }

    double friction(double lane_film, double ball_film) const {
        return (dry_mu + (oil_mu - dry_mu) * std::min(1., lane_film + ball_film)) * grip;
    }

    // One step on the boards. The guide and the live ball both use it.
    void step(const Turn &t, Vec &velocity, Vec &spin, double x, double distance,
              const Lane &lane, float *worn, Skin &skin, double drag, double dt) const {
        spin = settle(t, spin, dt);
        double film = 0, dressed = 0;
        float *cell = nullptr;
        if (lane.covers(distance)) {
            dressed = lane.dressed(x, distance);
            cell = worn + lane.cell(x, distance);
            film = Lane::film(dressed, *cell);
        }
        const double mu = friction(film, skin.film(t.in({0, -1, 0}), radius));
        const Vec j = impulse(t, velocity, spin, mu, dt);
        velocity = velocity + j * (1 / mass);
        spin = spin + spin_of(t, Vec{0, -radius, 0}.cross(j));
        const double gained = share_oil(t, velocity, spin, skin, film, dt);
        if (cell) lane.take(*cell, dressed, gained);
        const double scale = rolling_scale(velocity, spin, radius, drag, dt);
        velocity.x *= scale;
        velocity.z *= scale;
        spin = wander(t, spin * scale, dt);
    }
};

// The hand on the ball at the release. The thumb and finger holes lie around
// the pin (the ball's +Y, fingers toward -Z). The axis the ball turns about
// comes out 67 degrees beside them, on the side of the bowling hand.
inline Turn grip(Vec spin, Vec direction) {
    constexpr double lean = 67 * std::numbers::pi / 180;
    const Vec forward = direction.unit();
    const bool left = spin.dot(forward) > 1e-9;
    if (spin.length() < 1e-6) spin = Vec{0, 1, 0}.cross(forward);
    const Vec axis = spin.unit() * (left ? 1. : -1.);
    Vec back = forward * -1 + Vec{0, .3, 0};
    back = (back - axis * back.dot(axis)).unit();
    const Vec pin = axis * std::cos(lean) + back * std::sin(lean);
    const Vec beside = (axis * std::sin(lean) - back * std::cos(lean)) * (left ? -1. : 1.);
    return {beside, pin, beside.cross(pin)};
}

} // namespace gs
