#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <array>

namespace godot {

// A travelling sheet over support boards and six pairs of round belts.
// The first and last transverse rows are bearing constraints. The two
// cords in a pair share pulley speed but have separate tensions and loads.
class GsBelt : public RefCounted {
    GDCLASS(GsBelt, RefCounted)
    static constexpr int columns = 9;
    static constexpr int intervals = 16;
    struct Node {
        double sag = 0, rate = 0, normal = 0, drawn = -1, collision = -1;
    };
    struct Run {
        Vector3 start, tangent, across;
        double length = 0, width = 0, dx = 0, kg = 0;
        double speed = 0, drag = 0, drive = 0, capacity = 0;
        double clearance = .001; // free sag above the rail or boards, m
        int strips = 0, steps = 0;
        int roller_cell = -1;
        std::array<std::array<Node, intervals + 1>, columns> grid = {};
        std::array<double, columns> tension = {};
        void mount(Vector3 a, Vector3 b, bool broad, bool short_run);
        double distance2(Vector3 p) const;
        Vector2 coordinate(Vector3 p) const;
        void deposit(Vector3 p, double normal, double pull);
        void advance(double dt, double motor, double preload, double gravity);
        Vector4 sample(Vector3 p) const;
        double height(Vector2 index) const;
        bool band() const { return strips == columns; }
    };
    std::array<Run, 7> runs = {};
    std::array<double, 2> tracking = {}; // lateral cord displacement at the fork, m
    int nearest(Vector3 p, bool pit) const;
    bool ready = false;

protected:
    static void _bind_methods();

public:
    double fork_load(double slip, bool left);
    void configure(double center, double lip, double back, double front, double middle, double rear, double idler,
                   Vector3 inner, Vector3 outer);
    void route(const PackedVector3Array &points, const PackedFloat32Array &widths, double rear);
    void reset();
    void deposit(Vector3 point, bool pit, double weight, double drag);
    void deposit_sliding(Vector3 point, double mass, double gravity, double friction, double belt, double speed);
    void step(double dt, double band, double feed, int tension, double wear, double gravity);
    Vector4 reading(Vector3 point, bool pit) const;
    double band_support(const PackedVector2Array &profile, Vector3 center, Vector3 axis) const;
    Vector4 maximum(bool pit) const;
    double scroll_speed() const;
    bool redraw_due(bool pit);
    PackedVector3Array collision_faces(int run, Vector3 origin, double top);
    double grip(Vector3 point, bool pit) const;
    PackedVector3Array deform(PackedVector3Array rest, Vector3 origin, bool pit) const;
};

} // namespace godot
