// Standalone checks of the ball on the boards: conservation laws first, then
// what a bowler would see (hook, track flare, oil carried down the lane).
#include "ball_model.hpp"

#include <cassert>
#include <chrono>
#include <cstdio>

using namespace gs;

namespace {
constexpr double dt = 1. / 120.;
constexpr double inch = .0254;

Ball make(double differential, double grip = 1, double uptake = 1) {
    Ball ball{6.3502932, .1085215, {}, grip, uptake};
    ball.core(ball.mass * ball.radius * ball.radius * .382, differential * inch);
    return ball;
}

struct Path {
    double x = 0, flare = 0, end_film = 0, rolled = 0, speed = 0;
};

Path roll(const Ball &ball, std::vector<float> &worn, double rpm = 300, double side = -45) {
    const Lane lane{.52705, 12.19};
    Skin skin;
    Vec at{side < 0 ? .1 : -.1, ball.radius, 0}, v{0, 0, -8};
    const double turn = side * std::numbers::pi / 180;
    Vec w = Vec{-std::cos(turn), 0, -std::sin(turn)} * (rpm * 2 * std::numbers::pi / 60);
    Turn t = grip(w, v);
    const Vec axis = t.in(w.unit());
    Path path;
    while (at.z > -18.288) {
        ball.step(t, v, w, at.x, -at.z, lane, worn.data(), skin, .1, dt);
        at = at + v * dt;
        t = t.turned(w * dt);
        path.flare = std::max(path.flare, std::acos(std::clamp(axis.dot(t.in(w.unit())), -1., 1.)) * ball.radius);
        Vec slip = v + w.cross({0, -ball.radius, 0});
        if (!path.rolled && std::hypot(slip.x, slip.z) < .05) path.rolled = -at.z;
    }
    path.x = at.x;
    path.speed = v.length();
    path.end_film = skin.total(ball.radius);
    return path;
}
} // namespace

int main() {
    // The mean moment stays, and the radii of gyration stay inside 2.46 to 2.80 in.
    for (double d : {0., .010, .048}) {
        const Ball ball = make(d);
        const double low = std::sqrt(ball.moment.y / ball.mass) / inch, high = std::sqrt(ball.moment.x / ball.mass) / inch;
        assert(std::abs((2 * ball.moment.x + ball.moment.y) / 3 - ball.mass * ball.radius * ball.radius * .382) < 1e-12);
        assert(std::abs(high - low - d) < 1e-4 && low > 2.46 && high < 2.80);
    }

    // In free rotation the angular momentum holds, the energy holds, and the
    // axis circles the pin at (I - I_pin) / I_pin times the spin along the pin.
    {
        const Ball ball = make(.048);
        Turn t;
        Vec w{20, 12, 0};
        const Vec held = ball.momentum(t, w);
        const double energy = ball.energy(t, {}, w), along = w.y;
        const double rate = (ball.moment.x - ball.moment.y) / ball.moment.x * along;
        constexpr int ticks = 360;
        double seen = 0, before = 0;
        for (int i = 0; i < ticks; ++i) {
            if (i) w = ball.settle(t, w, dt);
            w = ball.wander(t, w, dt);
            t = t.turned(w * dt);
            const Vec b = t.in(w);
            const double angle = std::atan2(b.z, b.x);
            seen += std::remainder(angle - before, 2 * std::numbers::pi);
            before = angle;
        }
        w = ball.settle(t, w, dt);
        assert((ball.momentum(t, w) - held).length() < 1e-6 * held.length());
        std::printf("energy after 3 s of free rotation %+.2e\n", ball.energy(t, {}, w) / energy - 1);
        assert(std::abs(ball.energy(t, {}, w) / energy - 1) < 1e-3);
        assert(std::abs(t.x.dot(t.y)) < 1e-9 && std::abs(t.x.length() - 1) < 1e-9);
        std::printf("precession %.4f rad, theory %.4f rad\n", seen, rate * ticks * dt);
        assert(std::abs(std::abs(seen) / (rate * ticks * dt) - 1) < .03);
    }

    // Friction only takes energy and never turns the slip around.
    {
        const Ball ball = make(.048);
        const Turn t = Turn{}.turned({.3, .8, -.4});
        const Vec v{.23, 0, -7.5}, w{-30, 9, 18}, arm{0, -ball.radius, 0};
        for (double step : {dt, 3.}) {
            const Vec j = ball.impulse(t, v, w, .2, step);
            const Vec v2 = v + j * (1 / ball.mass), w2 = w + ball.spin_of(t, arm.cross(j));
            assert(j.y == 0 && ball.energy(t, v2, w2) < ball.energy(t, v, w));
            Vec left = v2 + w2.cross(arm), slip = v + w.cross(arm);
            left.y = slip.y = 0;
            assert(slip.dot(left) >= -1e-9);
            if (step > 1) assert(left.length() < 1e-9);
        }
    }

    // Oil changes sides without loss.
    {
        const Ball ball = make(.01);
        Skin skin;
        double moved = 0;
        for (int i = 0; i < 60; ++i) moved += ball.share_oil(Turn{}.turned({-.26 * i, 0, 0}), {0, 0, -8}, {-31, 0, 0}, skin, 1, dt);
        assert(moved > 0 && std::abs(skin.total(ball.radius) / moved - 1) < 1e-4);
        const double before = skin.total(ball.radius);
        const double back = ball.share_oil({}, {0, 0, -8}, {-31, 0, 0}, skin, 0, dt);
        assert(back < 0 && std::abs(skin.total(ball.radius) - before - back) < 1e-8);
        const Lane lane{.52705, 12.19};
        float cell = 0;
        lane.take(cell, 1, .5 * lane.half_width * 2 / 39 * .5);
        assert(std::abs(cell - .5) < 1e-6);
        lane.take(cell, 1, -.5 * lane.half_width * 2 / 39 * .5);
        assert(std::abs(cell) < 1e-6);
        lane.take(cell, 0, -.2 * lane.half_width * 2 / 39 * .5);
        assert(std::abs(cell + .2) < 1e-6 && std::abs(Lane::film(0, cell) - .2) < 1e-6);
    }

    // Deliveries.
    std::vector<float> fresh(39 * 32), worn;
    worn = fresh;
    const Path house = roll(make(.010), worn);
    double loss = 0, carried = 0;
    for (int i = 0; i < int(worn.size()); ++i) (i / 39 < 27 ? loss : carried) += worn[i];
    std::printf("film taken %.4f cells, carried past the oil %.4f cells\n", loss, -carried);
    assert(loss > 0 && carried < 0);
    worn = fresh;
    const Path plain = roll(make(0), worn);
    worn = fresh;
    const Path resin = roll(make(.048, 1.25, 2), worn);
    worn = fresh;
    const Path left = roll(make(.010), worn, 300, 45);
    for (const auto &[name, p] : {std::pair{"uniform", plain}, {"house", house}, {"resin", resin}, {"left", left}})
        std::printf("%-8s x %+.3f m, flare %.2f in, rolls at %.1f m, %.2f m/s, oil %.3g m2\n", name, p.x, p.flare / inch, p.rolled, p.speed, p.end_film);
    assert(plain.flare < house.flare && house.flare < resin.flare);
    assert(resin.flare > 1.5 * inch && resin.flare < 6.5 * inch);
    assert(resin.x < house.x && house.x < .1 && left.x > -.1);
    assert(std::abs(left.x + house.x) < 1e-6); // both hands alike

    // After forty deliveries on one line the ball hooks earlier where oil went.
    worn = fresh;
    for (int i = 0; i < 40; ++i) roll(make(.010), worn);
    const Path later = roll(make(.010), worn);
    std::printf("after 40 deliveries x %+.3f m\n", later.x);
    assert(std::isfinite(later.x) && std::abs(later.x - house.x) > .002);

    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < 200; ++i) roll(make(.048), worn);
    const std::chrono::duration<double, std::micro> took = std::chrono::steady_clock::now() - start;
    std::printf("one delivery %.0f us\nball checks passed\n", took.count() / 200);
}
