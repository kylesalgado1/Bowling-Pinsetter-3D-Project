#pragma once
#include "motor.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>

namespace godot {
class GsDrive : public RefCounted {
    GDCLASS(GsDrive, RefCounted)
    gs::Condition condition;
protected:
    static void _bind_methods();
public:
    void set_health(double heat, double wear, double contacts, double amps, double hours,
                    double cw, double ccw, double belt, double shift);
    void set_hardware(int tension, int airflow, int aging, bool tripped, bool reverse,
                      bool loose, bool removed, bool stuck, bool isolated, bool connected,
                      bool sweep, bool distributor);
    PackedFloat64Array health() const;
    PackedFloat64Array duty(double dt, bool live, bool reverse, double torque, double speed, double slip);
    PackedFloat64Array travel(double dt, bool sweep, double rated, double omega, double kg,
                              double wear, bool supply, bool locked, bool reverse, bool duty_model);
};

class GsLinkage : public RefCounted {
    GDCLASS(GsLinkage, RefCounted)
protected:
    static void _bind_methods();
public:
    double carrier(double at, double end, bool off_spot) const;
    Vector2 drop(double dt, double time, double span, double omega) const;
    int travel(double displacement, double range) const;
    int phase(double time, double start, double end) const;
    bool contact(double displacement, double threshold, double hysteresis, bool prior) const;
    bool worn_level(bool target, int64_t elapsed_ms) const;
};
}
