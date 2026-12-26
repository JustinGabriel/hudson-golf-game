#include "Golf.h"
#include <math.h>
#include <stddef.h>

static const GolfPoint cup = {0, 0, -90};
static const double degree = 0.017453292519943295; // radians

static double cup_distance_squared(GolfPoint p) {
    double dz = p.z - cup.z;
    return p.x * p.x + dz * dz;
}

int golf_surface(GolfPoint p) {
    if (cup_distance_squared(p) <= 13 * 13) return GolfGreen;
    double dz = p.z - fmin(0, fmax(cup.z, p.z));
    double r2 = p.x * p.x + dz * dz;
    if (r2 <= 24 * 24) return GolfFairway;
    if (r2 <= 29 * 29) return GolfSand;
    return GolfWater;
}

int golf_club(GolfPoint p) {
    int surface = golf_surface(p);
    if (surface == GolfGreen) return GolfPutter;
    if (surface == GolfSand || cup_distance_squared(p) <= 48 * 48) return GolfWedge;
    return GolfIron;
}

double golf_max_distance(GolfPoint p) {
    if (golf_surface(p) == GolfSand) return 43;
    const double limits[] = {116, 60, 21};
    return limits[golf_club(p)];
}

// Test the closest point on the roll segment, not just either endpoint.
// A generous lip helps young players, but a hard putt can still skip over.
static int captures(GolfPoint a, GolfPoint b, double speed) {
    if (speed > 1.8) return 0;
    double dx = b.x - a.x, dz = b.z - a.z;
    double approach = (cup.x - a.x) * dx + (cup.z - a.z) * dz;
    if (approach < 0) return 0;
    double length2 = dx * dx + dz * dz;
    double t = length2 > 0 ? fmin(1, approach / length2) : 0;
    GolfPoint closest = {a.x + t * dx, 0, a.z + t * dz};
    return cup_distance_squared(closest) <= 0.16 * 0.16;
}

static void record(ShotResult *result, GolfPoint p, GolfPoint *samples, int capacity) {
    if (samples && result->count < capacity) samples[result->count++] = p;
}

// With no result pointer, measure unimpeded travel for the power calibration.
// Keep the same bounce and rolling losses in calibration and in playback.
static double simulate(GolfPoint start, double angle, double loft, double speed,
                       ShotResult *result, GolfPoint *samples, int capacity) {
    const double dx = sin(angle), dz = -cos(angle);
    const double drag = 0.13; // inverse seconds, calm beach air
    double forward = speed * cos(loft), up = speed * sin(loft);
    int airborne = loft > 0;
    int impacts = 0;
    double travel = 0;
    GolfPoint p = start;
    if (result) record(result, p, samples, capacity);

    for (int tick = 1; tick < GolfCapacity && forward > 0; tick++) {
        double remaining = 1.0 / (double)GolfHz;
        while (remaining > 0 && airborne) {
            // Resolve impacts inside a tick, then give any time left to the
            // next bounce or roll. Drag opposes the current velocity.
            double ax = -drag * forward;
            double ay = -9.81 - drag * up;
            double dt = remaining;
            double height = p.y + (up + 0.5 * ay * dt) * dt;
            if (height <= 0) {
                dt = (up + sqrt(up * up - 2 * ay * p.y)) / -ay;
            }
            travel += (forward + 0.5 * ax * dt) * dt;
            forward += ax * dt;
            up += ay * dt;
            p.x = start.x + dx * travel;
            p.z = start.z + dz * travel;
            p.y = fmax(0, height);
            remaining -= dt;
            if (height > 0) break;

            int surface = golf_surface(p);
            if (surface == GolfWater && result) {
                result->water = 1;
                record(result, p, samples, capacity);
                return travel;
            }
            if (surface == GolfSand || surface == GolfWater) {
                forward *= 0.16;
                airborne = 0;
            } else {
                // The first impact bites hardest. Two diminishing hops then roll.
                const double retention[] = {0.45, 0.58, 0.70};
                forward *= retention[impacts++];
                up *= -0.25;
                airborne = impacts < 3;
            }
        }

        if (!airborne && remaining > 0) {
            int surface = golf_surface(p);
            double friction = surface == GolfGreen ? 0.95 : surface == GolfFairway ? 2.1 : 5.5;
            double dt = fmin(remaining, forward / friction);
            GolfPoint previous = p;
            travel += (forward - 0.5 * friction * dt) * dt;
            forward = fmax(0, forward - friction * dt);
            p.x = start.x + dx * travel;
            p.z = start.z + dz * travel;
            if (result && golf_surface(p) == GolfWater) {
                result->water = 1;
                record(result, p, samples, capacity);
                return travel;
            }
            if (result && captures(previous, p, forward)) {
                result->holed = 1;
                // Ease from the capture edge to the cup center for the camera.
                for (int i = 1; i <= 18; ++i) {
                    double t = i / 18.0;
                    GolfPoint center = {p.x * (1 - t), 0, p.z + (cup.z - p.z) * t};
                    record(result, center, samples, capacity);
                }
                result->rest = cup;
                return travel;
            }
        }
        if (result) record(result, p, samples, capacity);
    }
    if (result) result->rest = p;
    return travel;
}

ShotResult golf_shoot(GolfPoint start, double angle, double distance, double timing,
                      GolfPoint *samples, int capacity) {
    start.y = 0;
    ShotResult shot = {0, 0, 0, start};
    if (!isfinite(angle) || !isfinite(distance) || !isfinite(timing) || distance <= 0) {
        record(&shot, start, samples, capacity);
        return shot;
    }

    int club = golf_club(start);
    const double lofts[] = {30, 43, 0};
    const double dispersion[] = {12, 10, 7};
    double loft = lofts[club] * degree;
    distance = fmin(distance, golf_max_distance(start));
    timing = fmax(-1, fmin(timing, 1));

    // Solve for a launch speed that includes the run-out on this particular
    // line. Apply the release error only after the player has committed.
    double lo = 0, hi = club == GolfPutter ? 16 : 64;
    for (int i = 0; i < 18; ++i) {
        double v = 0.5 * (lo + hi);
        if (simulate(start, angle, loft, v, NULL, NULL, 0) < distance) lo = v;
        else hi = v;
    }
    double speed = 0.5 * (lo + hi) * (1 - 0.07 * fabs(timing));
    angle += degree * dispersion[club] * timing;
    simulate(start, angle, loft, speed, &shot, samples, capacity);
    return shot;
}
