// A complete turn at 120 Hz plus indexing, tooth handover and payload checks.
#include "chain.hpp"
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <numbers>

int main() {
    constexpr double pitch = .015875;
    constexpr int spacing = 18, count = 14 * spacing;
    static_assert(gs::ElevatorChain::count == count);
    constexpr double height = 1.59225 - (-.23207);
    constexpr double length = pitch * count;
    constexpr double speed = pitch * spacing / 2.5;
    constexpr double chord = height / 115;
    constexpr double tooth = 2 * std::numbers::pi / 22.;
    gs::ElevatorChain chain;
    chain.mount(height, length);
    for (int i = 0; i < 14; ++i) chain.attach(i * spacing, 0.);
    chain.solve(.030, 2);
    const auto start = chain.links;
    auto prior = start;
    double peak = 0.;
    for (int tick = 1; tick <= 4200; ++tick) {
        const double s = .030 + tick * speed / 120.;
        chain.solve(s, 2);
        assert(std::abs(chain.torque_nm) < 1.e-10); // unloaded halves balance
        int upper = 0, lower = 0;
        for (int i = 0; i < count; ++i) {
            const auto &a = chain.links[i];
            const auto &b = chain.links[(i+1) % count];
            assert(std::abs(std::hypot(a.y - b.y, a.z - b.z) - chord) < 1.e-8);
            assert(a.tension > 0 && std::isfinite(a.tension));
            assert(std::hypot(a.y - prior[i].y, a.z - prior[i].z) < 1.01 * speed / 120.);
            if (a.wheel != 0) {
                (a.wheel > 0 ? upper : lower)++;
                const double angle = chain.angle(s) + tooth * a.tooth;
                const double center = a.wheel > 0 ? height : 0.;
                assert(std::abs(a.y + chain.radius * std::cos(angle)) < 1.e-12);
                assert(std::abs(a.z - center + chain.radius * std::sin(angle)) < 1.e-12);
                if (prior[i].wheel == a.wheel) assert(a.tooth == prior[i].tooth);
            }
            if (i % spacing == 0) {
                const auto seat = chain.point(s + i*pitch);
                assert(std::hypot(a.y - seat.y, a.z - seat.z) < 1.e-12);
            }
            peak = std::max(peak, a.tension);
        }
        assert(upper == 11 && lower == 11);
        prior = chain.links;
    }
    for (int i = 0; i < count; ++i) {
        const auto &a = chain.links[i];
        assert(std::hypot(a.y - start[i].y, a.z - start[i].z) < 1.e-12);
    }
    // Reverse hand indexing, including through the end splice.
    chain.solve(.030 - 2*pitch, 2);
    assert(std::hypot(chain.links[0].y - start[count - 2].y, chain.links[0].z - start[count - 2].z) < 1.e-12);
    assert(std::abs(chain.angle(.030) - chain.angle(.030 - 2*pitch) + 2*tooth) < 1.e-12);
    // The mounted contact is 458.625 mm below the drive axis. Test both
    // leaf edges, including the nonlinear roller speed between teeth.
    for (double edge : {.44532, .47193}) {
        const double s = chain.return_phase(edge);
        assert(std::abs(chain.point(s).z - (height - edge)) < 1.e-12);
        assert(chain.point(s - .00001).z > height - edge);
        assert(chain.point(s + .00001).z < height - edge);
    }

    // A two-kg payload puts a 9.8 N step on each rising strand. A descending
    // counterweight on the opposite shovel balances the shaft again.
    chain.solve(0., 2);
    const auto unloaded = chain.links;
    constexpr int loaded = 3 * spacing, opposite = loaded + count / 2;
    chain.attach(loaded, 2.);
    chain.solve(0., 2);
    assert(std::abs(chain.links[loaded].tension - unloaded[loaded].tension - 9.8) < 1.e-10);
    assert(std::abs(chain.links[loaded - 1].tension - unloaded[loaded - 1].tension) < 1.e-10);
    assert(std::abs(chain.torque_nm - 19.6*chain.radius) < 1.e-10);
    chain.solve(pitch * .5, 2);
    assert(chain.torque_nm > 1.07 && chain.torque_nm < 19.6 * chain.radius);
    chain.attach(opposite, 2.);
    chain.solve(.030, 2);
    assert(std::abs(chain.torque_nm) < 1.e-10);
    chain.solve(.030, 3);
    assert(chain.links[loaded].tension > peak);
    chain.solve(.030, 1);
    assert(chain.links[loaded].tension < start[loaded].tension);
    chain.attach(opposite, 0.);
    chain.solve(.030, 2);
    assert(chain.torque_nm > 1.);
    chain.mount(height, length);
    assert(chain.torque_nm == 0.);
    chain.solve(.030, 0);
    for (const auto &link : chain.links) assert(link.tension == 0. && link.wheel == 0);
    assert(chain.torque_nm == 0.);
    std::printf("%d-link 4200-tick revolution: both 22-tooth meshes, closure, index and load passed (peak unloaded %.2f N/side)\n", count, peak);
}
