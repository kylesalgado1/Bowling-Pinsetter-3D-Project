#pragma once

#include <godot_cpp/classes/ref.hpp>
#include "transfer.hpp"

namespace godot {

// A moving pin constrained by the two distributor cords. Distance follows
// the driven direction. Side displacement and yaw are independent degrees
// of freedom about the support, with separate velocity for every load.
class GsUpperBelt : public RefCounted {
    GDCLASS(GsUpperBelt, RefCounted)

    Vector3 velocity, rotation;
    bool moving = false;
    double side_load = 0.;
    Vector3 rear_start, front_start;
    double held = 0., side_speed = 0.;

protected:
    static void _bind_methods();

public:
    void arrive(Vector3 linear, Vector3 angular);
    void set_side_load(double load) { side_load = load; }
    enum Result { BLOCKED, MOVING, ARRIVED, IMPACT };
    // path = distance, dt, length, switch position
    // drive = belt speed, friction, angular speed, gravity
    // body = mass, axial inertia, centre height, half length
    // fork = lane centre, cord offset. Rings use the same contour as Jolt.
    // support = cord tangent plus radius, fin Z, transverse inertia, signed run offset
    int advance(const Ref<GsTransfer> &motor, Transform3D actual, Vector4 path,
                Vector4 drive, Vector4 body, const PackedVector2Array &rings,
                Vector2 fork, Vector4 support,
                const Callable &seat, const Callable &blade, const Callable &contact,
                const Callable &commit);
    Vector3 linear(double speed) const;
    Vector3 angular(Vector3 axis, double spin) const;
    Vector2 react(Vector3 axis, Vector3 before, Vector3 after, Vector3 w_before,
                  Vector3 w_after, double speed);
    void clear_pressure();
    Vector2 pressure(Vector3 rear, Vector3 front, Vector3 normal, Vector4 drive,
                     double settle, bool exposed);
    void stop();
};

} // namespace godot
