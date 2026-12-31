#include "belt.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;

void GsBelt::_bind_methods() {
#define BELT(method, ...) ClassDB::bind_method(D_METHOD(#method __VA_OPT__(,) __VA_ARGS__), &GsBelt::method)
    BELT(configure, "center", "lip", "back", "front", "middle", "rear", "idler", "inner", "outer");
    BELT(route, "points", "widths", "rear");
    BELT(reset);
    BELT(fork_load, "slip", "left");
    BELT(deposit, "point", "pit", "weight", "drag");
    BELT(deposit_sliding, "point", "mass", "gravity", "friction", "belt", "speed");
    BELT(step, "dt", "band", "feed", "tension", "wear", "gravity");
    BELT(reading, "point", "pit");
    BELT(band_support, "profile", "center", "axis");
    BELT(maximum, "pit");
    BELT(scroll_speed);
    BELT(redraw_due, "pit");
    BELT(collision_faces, "run", "origin", "top");
    BELT(grip, "point", "pit");
    BELT(deform, "rest", "origin", "pit");
#undef BELT
}

void GsBelt::Run::mount(Vector3 a, Vector3 b, bool broad, bool short_run) {
    *this = {};
    start = a;
    tangent = a.direction_to(b);
    across = tangent.cross(Vector3(0, 1, 0));
    length = a.distance_to(b);
    // Width and cord centre spacing follow the imported rig. Surface
    // density of the band and linear density of the cords are estimates.
    width = broad ? 1.44 : .05;
    strips = broad ? columns : 2;
    steps = short_run ? 4 : intervals;
    dx = length / steps;
    kg = dx * (broad ? 4.2 * width / strips : .135);
    clearance = broad ? .002 : (short_run ? .008 : .001);
}

void GsBelt::configure(double center, double lip, double back, double front, double middle, double rear, double idler,
                       Vector3 inner, Vector3 outer) {
    runs[0].mount({real_t(center), 0, real_t(lip)}, {real_t(center), 0, real_t(back)}, true, false);
    for (int i = 0; i < 2; ++i) {
        const int side = i ? 1 : -1;
        const real_t in_x = center + side * .14, out_x = center + side * .41;
        // One continuous drive from the shark idler to the middle shaft.
        // The rear roller supports the cord in between. Pin both ends of
        // the mesh cell over its tangent so neither face cuts into the wheel.
        auto &lane = runs[i + 1];
        lane.mount({in_x, 0, real_t(idler)}, {in_x, 0, real_t(middle)}, false, false);
        if (idler < rear && rear < middle)
            lane.roller_cell = int((rear - idler) / lane.dx);
        runs[i + 3].mount({out_x, 0, real_t(front)}, {out_x, 0, real_t(rear)}, false, false);
        runs[i + 5].mount({real_t(center + side * inner.x), 0, inner.z},
                          {real_t(center + side * outer.x), 0, outer.z}, false, true);
    }
    ready = std::all_of(runs.begin(), runs.end(), [](const Run &r){ return r.dx >= .02; });
}

// Six cord pairs on any plan. Two points per run in its direction of
// travel, and the spacing of its two cords. A run that passes over the
// rear shaft rests on a roller there. Every pair lies on its own rail.
void GsBelt::route(const PackedVector3Array &points, const PackedFloat32Array &widths, double rear) {
    ready = false;
    const int cords = int(runs.size()) - 1;
    ERR_FAIL_COND(points.size() != 2 * cords || widths.size() != cords);
    for (int i = 0; i < cords; ++i) {
        Vector3 a = points[2 * i], b = points[2 * i + 1];
        a.y = b.y = 0;
        auto &r = runs[i + 1];
        r.mount(a, b, false, a.distance_to(b) < .6);
        r.width = widths[i];
        r.clearance = .001;
        if (a.z < rear && rear < b.z)
            r.roller_cell = int((rear - a.z) / r.dx);
    }
    ready = std::all_of(runs.begin(), runs.end(), [](const Run &r){ return r.dx >= .02; });
}

void GsBelt::reset() {
    tracking = {};
    for (auto &r : runs) {
        r.speed = r.drive = r.drag = r.capacity = 0;
        r.grid = {};
        r.tension = {};
    }
}

double GsBelt::Run::distance2(Vector3 p) const {
    const auto d = p - start;
    const double axial = d.dot(tangent);
    const double residual = axial - std::clamp(axial, 0., length);
    const double lateral = d.dot(across);
    return residual * residual + lateral * lateral;
}

int GsBelt::nearest(Vector3 p, bool pit) const {
    if (pit) return 0;
    int closest = 1;
    double distance = runs[1].distance2(p);
    for (int i = 2; i < int(runs.size()); ++i) {
        const double distance2 = runs[i].distance2(p);
        if (distance2 < distance) {
            closest = i;
            distance = distance2;
        }
    }
    return closest;
}

Vector2 GsBelt::Run::coordinate(Vector3 p) const {
    const auto d = p - start;
    return {real_t(std::clamp(d.dot(across) / width + .5, 0., 1.) * (strips - 1)),
            real_t(std::clamp(d.dot(tangent) / dx, 0., double(steps)))};
}

void GsBelt::Run::deposit(Vector3 p, double normal, double pull) {
    const auto point = coordinate(p);
    // Conserve total load when the centre moves across a node boundary.
    const int x = std::min(int(point.x), strips - 2), s = std::min(int(point.y), steps - 1);
    const double u = point.x - x, v = point.y - s;
    grid[x][s].normal += normal * (1 - u) * (1 - v);
    grid[x][s + 1].normal += normal * (1 - u) * v;
    grid[x + 1][s].normal += normal * u * (1 - v);
    grid[x + 1][s + 1].normal += normal * u * v;
    drag += pull;
}

void GsBelt::deposit(Vector3 point, bool pit, double weight, double drag) {
    if (!ready) return;
    auto &r = runs[nearest(point, pit)];
    if (!pit && r.distance2(point) > .09 * .09) return;
    r.deposit(point, std::max(0., weight), std::max(0., drag));
}

// A loose or turning load uses the measured forward slip. Guided loads
// supply the contact impulse from the rolling solver directly.
void GsBelt::deposit_sliding(Vector3 point, double mass, double gravity, double friction, double belt, double speed) {
    const double weight = mass * gravity;
    deposit(point, true, weight, weight * friction * std::clamp((belt - speed) * 3., 0., 1.));
}

void GsBelt::Run::advance(double dt, double motor, double preload, double gravity) {
    // Engineering estimates. Each strip inherits drive pretension and
    // gains tension from its added arc length, with no compressive force.
    const double initial = (band() ? 80. : 30.) * preload;
    const double stiffness = band() ? 35000. : 4900.;  // axial rigidity EA in N
    const double foundation = band() ? 17500. : 11000.;  // N/m after rail contact
    drive = motor;
    for (double left = dt; left > 1.e-9;) {
        const double h = std::min(left, 1. / 960.);
        left -= h;
        double total = 0;
        for (int i = 0; i < strips; ++i) {
            auto &row = grid[i];
            double extra = 0;
            for (int j = 1; j <= steps; ++j) {
                const double gap = row[j].sag - row[j - 1].sag;
                extra += std::sqrt(dx * dx + gap * gap) - dx;
            }
            tension[i] = initial + stiffness * extra / length;
            total += tension[i];
            for (int j = 1; j < steps; ++j) {
                auto &p = row[j];
                if (j == roller_cell || j == roller_cell + 1) continue;
                const double k = tension[i] / dx;
                double f = p.normal + kg * gravity;
                f += k * (row[j - 1].sag + row[j + 1].sag - 2 * p.sag);
                if (band()) {
                    // A fabric sheet spreads load across its width.
                    if (i > 0) f += 760 * (grid[i - 1][j].sag - p.sag);
                    if (i + 1 < strips) f += 760 * (grid[i + 1][j].sag - p.sag);
                }
                f -= foundation * std::max(0., p.sag - clearance);
                const double mass = kg + .04 * p.normal / gravity;
                const double damping = 1.2 * std::sqrt(mass * (2 * k + (p.sag > clearance ? foundation : 0.)));
                p.rate = (mass * p.rate + f * h) / (mass + h * damping);
            }
        }
        for (int i = 0; i < strips; ++i) {
            for (int j = 1; j < steps; ++j) {
                auto &p = grid[i][j];
                p.sag += p.rate * h;
                // A finite backing stop bounds the soft layer under shock.
                if (p.sag > clearance + .003) {
                    p.sag = clearance + .003;
                    p.rate = std::min(0., p.rate);
                }
            }
        }
        // Capstan limit for a half turn of wrap. The tight/slack tension
        // difference accelerates the belt against the measured cargo drag.
        const double friction = band() ? .22 : .28;
        capacity = 2 * total * std::tanh(.5 * friction * 3.14159265);
        const double loop_mass = kg * steps * strips * 2;
        const double need = (drive - speed) * loop_mass / h + drag;
        const double pull = std::clamp(need, -capacity, capacity);
        speed = drive > 0 ? std::clamp(speed + (pull - drag) * h / loop_mass, 0., drive) : 0.;
    }
    for (int i = 0; i < strips; ++i)
        for (int j = 0; j <= steps; ++j) grid[i][j].normal = 0;
    drag = 0;
}

// A pin spinning against its turn walks the two cords towards the
// inside pulley flange. Opposite slip walks them back. The next load
// sees the actual remaining side play on its own run. Estimated 6 mm
// free play and 5 ms effective sticking time during the landing.
double GsBelt::fork_load(double slip, bool left) {
    auto &offset = tracking[left ? 0 : 1];
    const double load = std::clamp(offset / .003, 0., 1.) * std::clamp(slip / 1.25, 0., 1.);
    // When the flange takes the load, the cord slips back into its
    // groove. Do not reuse the same stored deflection on every arrival.
    offset = std::clamp(offset + .005 * slip, -.006, .006) * (1. - load);
    return load;
}

void GsBelt::step(double dt, double band, double feed, int tension, double wear, double gravity) {
    if (!ready || dt <= 0) return;
    // Belt tracking relaxes as the cords run through the other pulleys.
    for (int i = 0; i < 2; ++i)
        tracking[i] *= std::exp(-runs[i + 1].speed * dt / 12.);
    // Effective preload at the drive, shared with the service adjuster.
    constexpr double levels[] = {0., .31, 1., 1.45, 1.95};
    const double preload = levels[std::clamp(tension, 0, 4)] * (1. - .65 * std::clamp(wear, 0., 1.));
    for (auto &r : runs) {
        const double motor = preload > 0 ? std::max(0., r.band() ? band : feed) : 0.;
        r.advance(std::min(dt, .1), motor, preload, std::max(.1, gravity));
    }
}

double GsBelt::Run::height(Vector2 index) const {
    const int i = std::min(int(index.x), strips - 2), j = std::min(int(index.y), steps - 1);
    const double u = index.x - i, v = index.y - j;
    const double a = grid[i][j].sag, b = grid[i][j + 1].sag;
    const double c = grid[i + 1][j].sag, d = grid[i + 1][j + 1].sag;
    // The sheet is split across b-c, as in the display and collision meshes.
    // Between separate cords retain the load-weighted reading for the pair.
    if (!band()) return std::lerp(std::lerp(a, b, v), std::lerp(c, d, v), u);
    if (u + v <= 1) return a + (c - a) * u + (b - a) * v;
    return d + (b - d) * (1 - u) + (c - d) * (1 - v);
}

Vector4 GsBelt::Run::sample(Vector3 p) const {
    const auto pos = coordinate(p);
    const int i = std::min(int(pos.x), strips - 2);
    const auto t = std::lerp(tension[i], tension[i+1], double(pos.x - i));
    return {real_t(height(pos)), real_t(t), real_t(speed), real_t(drive - speed)};
}

Vector4 GsBelt::reading(Vector3 point, bool pit) const {
    return ready ? runs[nearest(point, pit)].sample(point) : Vector4();
}

// Minimum envelope midpoint above the pulley datum. A tilted pin may
// straddle several cells. Test its belly and head at their own stations.
double GsBelt::band_support(const PackedVector2Array &profile, Vector3 center, Vector3 axis) const {
    if (!ready || profile.is_empty()) return 0;
    const auto &sheet = runs[0];
    const auto down = Vector3(0, -1, 0).slide(axis).normalized();
    const auto half = profile[profile.size() - 1].x * .5;
    double level = 0;
    for (const auto ring : profile) {
        const auto foot = axis * real_t(ring.x - half) + down * ring.y;
        if (-foot.y < level - .005) continue;
        const auto sag = sheet.height(sheet.coordinate(center + foot));
        level = std::max(level, -foot.y - sag);
    }
    return level;
}

Vector4 GsBelt::maximum(bool pit) const {
    Vector4 peak;
    if (!ready) return peak;
    for (const auto &r : runs) {
        if (r.band() != pit) continue;
        for (int i = 0; i < r.strips; ++i)
            for (int j = 0; j <= r.steps; ++j)
                if (r.grid[i][j].sag > peak.x)
                    peak = Vector4(r.grid[i][j].sag, r.tension[i], r.speed, r.drive - r.speed);
    }
    return peak;
}

double GsBelt::scroll_speed() const {
    double distance = 0, length = 0;
    for (const auto &r : runs) {
        if (r.band()) continue;
        distance += r.length * r.speed;
        length += r.length;
    }
    return length > 0 ? distance / length : 0.;
}

bool GsBelt::redraw_due(bool pit) {
    // Skip interpolation and GPU uploads once the surface has settled.
    bool changed = false;
    for (auto &r : runs) {
        if (r.band() != pit) continue;
        for (int i = 0; i < r.strips; ++i) {
            for (int j = 1; j < r.steps; ++j) {
                auto &p = r.grid[i][j];
                if (std::abs(p.sag - p.drawn) > .000002) {
                    p.drawn = p.sag;
                    changed = true;
                }
            }
        }
    }
    return changed;
}

// Local Jolt faces for one upper span. Keep each pair separate so a load
// travelling down one cord never rebuilds the other five pairs or the wraps.
// The 20 micron threshold is relative to the last published surface, so
// small increments accumulate and the display clock is independent.
PackedVector3Array GsBelt::collision_faces(int run, Vector3 origin, double top) {
    PackedVector3Array faces;
    if (!ready || run < 0 || run >= int(runs.size())) return faces;
    auto &r = runs[run];
    bool dirty = false;
    for (int i = 0; i < r.strips; ++i)
        for (int j = 1; j < r.steps; ++j) {
            const auto &p = r.grid[i][j];
            dirty |= std::abs(p.sag - p.collision) > .00002;
        }
    if (!dirty) return faces;

    // The pit has a supporting board under its 5 mm top run. A second
    // inward contact just 5 mm below the face can catch a depressed
    // belly from underneath as the grid deforms. Keep the top and
    // outer edges here. The exposed 12 mm cords need all four faces.
    const int spans = r.band() ? r.strips - 1 : r.strips;
    const int sides = r.band() ? 2 : 2 * spans;
    faces.resize(6 * r.steps * ((r.band() ? 1 : 2) * spans + sides));
    auto *out = faces.ptrw();
    auto quad = [&](Vector3 a, Vector3 b, Vector3 c, Vector3 d) {
        *out++ = a; *out++ = b; *out++ = c;
        *out++ = c; *out++ = b; *out++ = d;
    };
    const Vector3 thickness(0, r.band() ? .005 : .012, 0);
    const auto offset = r.across * real_t(.006);
    auto start = r.start - origin;
    start.y = top - origin.y;
    auto point = [&](int i, int j) {
        auto &p = r.grid[i][j];
        p.collision = p.sag;
        return start + r.tangent * real_t(j * r.dx) +
               r.across * real_t(r.width * (double(i) / (r.strips - 1) - .5)) -
               Vector3(0, p.sag, 0);
    };
    for (int i = 0; i < spans; ++i) {
        for (int j = 0; j < r.steps; ++j) {
            auto a = point(i, j), b = point(i, j + 1);
            auto c = r.band() ? point(i + 1, j) : a + offset;
            auto d = r.band() ? point(i + 1, j + 1) : b + offset;
            if (!r.band()) {
                a -= offset;
                b -= offset;
            }
            quad(a, b, c, d);
            if (!r.band()) quad(a - thickness, c - thickness, b - thickness, d - thickness);
            if (!r.band() || i == 0) quad(a, a - thickness, b, b - thickness);
            if (!r.band() || i == spans - 1) quad(c, d, c - thickness, d - thickness);
        }
    }
    return faces;
}

double GsBelt::grip(Vector3 point, bool pit) const {
    if (!ready) return 1.;
    const auto &r = runs[nearest(point, pit)];
    const double nominal = pit ? 80. : 30.;
    const auto sample = r.sample(point);
    // Effective traction under insufficient preload. Match the reference
    // contact when taut, and lose grip as the span unloads.
    return std::clamp(double(sample.y) / nominal, 0., 1.);
}

PackedVector3Array GsBelt::deform(PackedVector3Array rest, Vector3 origin, bool pit) const {
    if (!ready) return rest;
    auto *vertices = rest.ptrw();
    for (int i = 0; i < rest.size(); ++i) {
        auto p = vertices[i] + origin;
        const auto &r = runs[nearest(p, pit)];
        auto pos = r.coordinate(p);
        // Move a cord's cross-section as one. Only the continuous fabric
        // sheet connects neighbouring strips between their centrelines.
        if (!pit) pos.x = std::round(pos.x);
        vertices[i].y -= r.height(pos);
    }
    return rest;
}
