// Standalone numerical checks, including an accelerated hour of four-lane duty.
#include "motor.hpp"
#include <array>
#include <cassert>
#include <chrono>
#include <cstdio>

int main() {
    using namespace gs;
    constexpr double dt = 1. / 120.;
    auto spinning = rotor(.15, 0., 30., 180., .025, .8, 1.1, true, false);
    auto starting = rotor(tick, 0., 30., 180., .025, .8, 1.1, true, false);
    auto loaded = rotor(tick, 0., 30., 180., .025, 3., 1.1, true, false);
    auto bound = rotor(tick, 10., 30., 180., .025, 3., 1.1, true, true);
    assert(loaded.omega < starting.omega && starting.omega < spinning.omega);
    assert(bound.omega == 0 && bound.radians == 0 && bound.current > starting.current);
    assert(starting.current > spinning.current);
    // Constant torque over one substep. Work = delta kinetic energy.
    assert(std::abs(.5 * .025 * loaded.omega * loaded.omega -
                    (loaded.torque - loaded.drag) * loaded.radians) < 1e-12);
    const auto coast = rotor(2., 20., 30., 180., .025, .5, 1.1, false, false);
    const auto brake = rotor(2., 20., 30., 180., .025, .5, 1.1, false, false, 1.);
    assert(coast.radians > brake.radians && brake.radians > 0);
    assert(brake.omega == 0 && brake.current == 0);
    assert(std::abs(coast.radians * .5 - .5 * .025 * 400.) < 1e-10);

    std::array<Condition, 4> health{};
    std::array<double, 4> omega{};
    std::array<double, 4> distance{};
    health[1].sweep = true;
    health[2].airflow = 0;
    health[3].loose = true;
    constexpr int steps = 3600 * 120;
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < steps; ++i) {
        for (int lane = 0; lane < 4; ++lane) {
            auto &c = health[lane];
            Shaft shaft{omega[lane]};
            const bool blocked = lane == 2 && i < 240;
            shaft.step(dt, c.sweep, tau / 2.5, 15., c.wear, i % 900 < 600, blocked, false, &c);
            omega[lane] = shaft.omega;
            distance[lane] += shaft.elapsed;
            assert(std::isfinite(shaft.elapsed) && shaft.elapsed >= 0.);
            assert(c.heat >= 0. && c.heat <= 1. && c.wear >= 0. && c.wear <= 1.);
        }
    }
    const double elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    assert(distance[0] > 2000. && distance[1] > 2000. && distance[2] == 0.);
    assert(health[2].cw == 1 && health[2].ccw < 1);
    assert(distance[3] < 8. && health[3].tension == 0);
    std::printf("%d four-drive ticks, %.3f s, %.0f ns/tick. Travel %.3f %.3f %.3f %.3f s\n",
                steps, elapsed, elapsed * 1e9 / steps, distance[0], distance[1], distance[2], distance[3]);
}
