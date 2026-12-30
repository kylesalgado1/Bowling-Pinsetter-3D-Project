#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <array>

namespace godot {

// One holder, two preloaded return springs. Integrate in the projected
// pad coordinate. Arms pivot independently about the two imported posts.
class GsJaws : public RefCounted {
    GDCLASS(GsJaws, RefCounted)
    struct Arm {
        double gap = .0245, speed = 0., force = 0.;
        bool blocked = false;
    };
    std::array<Arm, 2> arms;
    double slip = 0., slip_speed = 0.;
    static double angle(double gap);
    static double stop(int side, double radius, double offset);
protected:
    static void _bind_methods();
public:
    void reset(double radius, double offset);
    bool advance(double dt, bool energized, double radius, double offset, const Callable &fits);
    double opening(int side) const;
    double rotation(int side) const;
    double force_n(int side) const;
    bool blocked(int side) const;
    bool clear() const;
    bool gripped() const;
    double retention(double rated) const;
    double slide(double dt, double mass, double gravity, double vertical, double friction);
    double slip_m_s() const { return slip_speed; }
};
} // namespace godot
