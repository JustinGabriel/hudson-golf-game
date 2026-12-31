#include "Golf.h"
#include <math.h>
#include <stddef.h>

static const GolfPoint cup = {0, 0, -90};
static const double degree = 0.017453292519943295;

static double cup_distance_squared(GolfPoint p) {
    double dz = p.z - cup.z;
    return p.x * p.x + dz * dz;
}

// Rows are destinations. Each group of three has one of each par.
// Distance, curvature, shoreline and break all depend on the hole ID.
typedef struct { int par; double length, bend, wave, pinch, slope; } Layout;
static const Layout layouts[4][9] = {
    [Hawaii] = {
        {3,90,0,0,0,.009}, {4,162,-9,0,5,-.013}, {5,252,7,8,6,.014},
        {4,176,12,4,6,.018}, {5,274,-13,-7,7,-.020}, {3,81,-5,1,3,.015},
        {5,287,4,15,8,-.021}, {3,99,8,1,6,.024}, {4,195,-14,4,9,-.023}
    },
    [Rainforest] = {
        {4,183,15,0,10,-.027}, {3,78,-5,1,5,.016}, {5,260,-6,11,7,.018},
        {5,281,12,-9,9,-.022}, {3,94,7,0,6,.024}, {4,189,-15,-2,9,-.023},
        {3,102,-8,1,8,.02}, {4,172,3,13,10,.027}, {5,292,-9,-14,11,-.03}
    },
    [Volcano] = {
        {5,288,0,-14,11,.032}, {3,85,6,0,7,-.021}, {4,178,-13,3,8,.025},
        {3,100,-7,0,7,.024}, {4,193,14,-4,10,-.023}, {5,279,-15,7,9,.022},
        {4,202,-8,11,10,.03}, {5,305,5,16,11,-.033}, {3,96,8,0,9,.029}
    },
    [Christmas] = {
        {3,103,-7,0,8,-.020}, {4,177,14,0,8,.024}, {5,261,-9,-8,7,.023},
        {5,285,8,10,10,-.028}, {4,192,-11,7,9,.026}, {3,87,6,0,9,-.028},
        {4,198,7,-11,10,.029}, {3,98,-9,0,9,.031}, {5,298,-11,14,11,-.033}
    }
};

static int course_index(int course) {
    return course < 0 || course >= 36 ? 0 : course;
}

static const Layout *layout(int course) {
    course = course_index(course);
    return &layouts[course % 4][course / 4];
}

int golf_par(int course) { return layout(course)->par; }
double golf_tee_z(int course) { return layout(course)->length - 90; }

// Leave room for the entire green and for a recovery beyond either end.
static double progress(int course, double z) {
    return fmin(1, fmax(0, (z + 74) / (golf_tee_z(course) + 74)));
}

double golf_axis(int course, double z) {
    double a = 180 * degree * progress(course, z);
    const Layout *hole = layout(course);
    return hole->bend * sin(a) * sin(a) + hole->wave * sin(2*a) * sin(a);
}

double golf_width(int course, double z) {
    const Layout *hole = layout(course);
    double a = 180 * degree * progress(course, z);
    double pinch = sin(hole->par == 5 ? 2*a : a);
    return 24 - hole->pinch * pinch * pinch;
}

// Smooth two-way break. Both height and gradient fade to zero at the fringe.
// Slopes are gentle near the pin and vary by location and course.
double golf_height(int course, double x, double z) {
    double v = z - cup.z;
    double edge = 1 - (x*x + v*v) / 169;
    if (edge <= 0) return 0;
    double tilt = layout(course)->slope;
    return edge * edge * (tilt * x + 0.011 * v + 0.002 * x * v);
}

enum { MaxHazards = 6 };

int golf_hazard_count(int course) {
    int par = golf_par(course);
    return par == 3 ? 3 : par == 4 ? 4 : MaxHazards;
}

GolfHazard golf_hazard(int course, int index) {
    course = course_index(course);
    if (index < 0 || index >= golf_hazard_count(course)) return (GolfHazard){0};
    const Layout *hole = layout(course);
    double side = (course + course / 4) % 2 ? -1 : 1;
    double variation = 0.2 * ((course * 7) % 11 - 5);

    // Two greenside traps outside the putting surface. The others flank
    // typical carry and lay-up zones and move with the bends in the fairway.
    if (index == 0) return (GolfHazard){side * 17.9, -86.5 + 2*variation, 3.6, 5.1, GolfSand};
    if (index == 1) return (GolfHazard){-side * 14.5, -101, 3.4, 4.5, GolfSand};

    const double locations[] = {0.46, 0.78, 0.63, 0.28};
    double z = golf_tee_z(course) - hole->length * (locations[index-2] + 0.04*variation);
    double center = golf_axis(course, z), width = golf_width(course, z);
    if (index % 2) side = -side;
    if (side * center < 0 && side * center + 0.47 * width < 6) side = -side;
    double x = center + side * 0.67 * width;
    if (index % 2) return (GolfHazard){x, z, 0.18*width, 5.5 + variation, GolfSand};
    return (GolfHazard){x, z, 0.20*width, fmin(7.5 + variation, 0.38*width), GolfWater};
}

static int surface_at(int course, GolfPoint p, const GolfHazard *hazards, int count) {
    if (cup_distance_squared(p) <= 13 * 13) return GolfGreen;
    for (int i = 0; i < count; i++) {
        GolfHazard h = hazards[i];
        if (fabs(p.z - h.z) > h.rz) continue;
        double u = (p.x - h.x) / h.rx, v = (p.z - h.z) / h.rz;
        if (u*u + v*v <= 1) return h.surface;
    }
    double dx = p.x - golf_axis(course, p.z);
    double dz = p.z - fmin(golf_tee_z(course), fmax(cup.z, p.z));
    double width = golf_width(course, p.z);
    double r2 = dx * dx + dz * dz;
    if (r2 <= width * width) return GolfFairway;
    if (r2 <= (width+5) * (width+5)) return GolfSand;
    return GolfWater;
}

static int load_hazards(int course, GolfHazard *hazards) {
    int count = golf_hazard_count(course);
    for (int i = 0; i < count; i++) hazards[i] = golf_hazard(course, i);
    return count;
}

int golf_surface(int course, GolfPoint p) {
    GolfHazard hazards[MaxHazards];
    int count = load_hazards(course, hazards);
    return surface_at(course, p, hazards, count);
}

static int driver_tee(int course, GolfPoint p) {
    return golf_par(course) > 3 && fabs(p.x) < 0.001 && fabs(p.z - golf_tee_z(course)) < 0.001;
}

int golf_club(int course, GolfPoint p) {
    if (driver_tee(course, p)) return GolfDriver;
    int surface = golf_surface(course, p);
    if (surface == GolfGreen) return GolfPutter;
    if (surface == GolfSand || cup_distance_squared(p) <= 48 * 48) return GolfWedge;
    return GolfIron;
}

int golf_can_use(int course, GolfPoint p, int club) {
    switch (golf_surface(course, p)) {
        case GolfGreen: return club == GolfPutter;
        case GolfSand: return club == GolfWedge;
        case GolfFairway:
            return club == GolfIron || club == GolfWedge ||
                   (club == GolfDriver && driver_tee(course, p));
        default: return 0;
    }
}

double golf_club_range(int course, GolfPoint p, int club) {
    if (!golf_can_use(course, p, club)) club = golf_club(course, p);
    if (golf_surface(course, p) == GolfSand) return 43;
    const double limits[] = {116, 60, 21, 174};
    return limits[club];
}

double golf_max_distance(int course, GolfPoint p) {
    return golf_club_range(course, p, golf_club(course, p));
}

static void record(ShotResult *result, GolfPoint p, GolfPoint *samples, int capacity) {
    if (samples && result->count < capacity) samples[result->count++] = p;
}

// Calibrate the standard rollout on level, calm ground. Wind, break, spin
// and interior hazards apply only on the real trajectory.
static double simulate(int course, GolfPoint start, double angle, double loft, double speed,
                       double windX, double windZ, double spin, ShotResult *result,
                       GolfPoint *samples, int capacity) {
    const double drag = 0.13;
    GolfHazard hazards[MaxHazards];
    int count = result ? load_hazards(course, hazards) : 0;
    double vx = speed * cos(loft) * sin(angle);
    double vz = -speed * cos(loft) * cos(angle);
    double up = speed * sin(loft);
    int airborne = loft > 0, impacts = 0;
    GolfPoint p = start;
    if (result) record(result, p, samples, capacity);

    for (int tick = 1; tick < GolfCapacity; tick++) {
        double remaining = 1.0 / (double)GolfHz;
        while (remaining > 0 && airborne) {
            // Off-center contact bends the shot gradually. The lateral lift
            // follows the velocity vector and drops away at first bounce.
            double ax = drag * (windX - vx) - spin * vz;
            double az = drag * (windZ - vz) + spin * vx;
            double ay = -9.81 - drag * up;
            double dt = remaining;
            double surface = result ? golf_height(course, p.x + vx*dt, p.z + vz*dt) : 0;
            double height = p.y + (up + 0.5 * ay * dt) * dt;
            if (height <= surface) {
                double root = sqrt(fmax(0, up*up - 2*ay*(p.y-surface)));
                dt = fmin(dt, fmax(0, (up + root) / -ay));
            }
            p.x += (vx + 0.5*ax*dt)*dt;
            p.z += (vz + 0.5*az*dt)*dt;
            vx += ax * dt;
            vz += az * dt;
            up += ay * dt;
            p.y = height;
            remaining -= dt;
            if (height > surface) break;

            p.y = result ? golf_height(course, p.x, p.z) : 0;
            if (!impacts && result) result->landing = tick;
            spin = 0;
            int lie = surface_at(course, p, hazards, count);
            if (lie == GolfWater && result) {
                result->water = 1;
                record(result, p, samples, capacity);
                return 0;
            }
            if (lie == GolfSand || lie == GolfWater) {
                vx *= 0.16;
                vz *= 0.16;
                airborne = 0;
            } else {
                const double retention[] = {0.45, 0.58, 0.70};
                vx *= retention[impacts];
                vz *= retention[impacts++];
                up *= -0.25;
                airborne = impacts < 3;
            }
        }

        if (!airborne && remaining > 0) {
            int lie = surface_at(course, p, hazards, count);
            if (lie == GolfGreen && result) {
                const double e = 0.02;
                double dx = golf_height(course,p.x+e,p.z) - golf_height(course,p.x-e,p.z);
                double dz = golf_height(course,p.x,p.z+e) - golf_height(course,p.x,p.z-e);
                // Tangential acceleration of a rolling sphere on a shallow grade.
                vx -= 7 * dx * remaining / (2*e);
                vz -= 7 * dz * remaining / (2*e);
            }
            double friction = lie == GolfGreen ? 0.95 : lie == GolfFairway ? 2.1 : 5.5;
            double v = hypot(vx,vz);
            if (v < 0.00001) break;
            double dt = fmin(remaining, v / friction);
            double loss = friction * dt / v;
            p.x += vx * (1 - 0.5 * loss) * dt;
            p.z += vz * (1 - 0.5 * loss) * dt;
            vx *= 1 - loss;
            vz *= 1 - loss;
            if (result) {
                p.y = golf_height(course, p.x, p.z);
                if (surface_at(course, p, hazards, count) == GolfWater) {
                    result->water = 1;
                    record(result, p, samples, capacity);
                    return 0;
                }

                // Resolve the first encounter with the rim. A glancing hit
                // bends around the edge and sheds energy before rolling away.
                double r = sqrt(cup_distance_squared(p));
                double inward = -(p.x*vx + (p.z-cup.z)*vz);
                if (r <= 0.16 && !result->lip && inward >= 0) {
                    double offset = fabs(p.x*vz - (p.z-cup.z)*vx) / v;
                    if (v <= 1.8 && (offset < 0.125 || v < 0.85)) {
                        result->holed = 1;
                        for (int i = 1; i <= GolfCaptureTicks; ++i) {
                            double t = i / (double)GolfCaptureTicks;
                            GolfPoint center = {p.x*(1-t), p.y*(1-t), p.z+(cup.z-p.z)*t};
                            record(result, center, samples, capacity);
                        }
                        result->rest = cup;
                        return 0;
                    }
                    if (offset >= 0.055 && v < 3.8 && r > 0) {
                        result->lip = 1;
                        double kick = 1.35 * inward / (r*r);
                        vx = 0.66 * (vx + p.x * kick);
                        vz = 0.66 * (vz + (p.z-cup.z) * kick);
                    }
                }
            }
            if (loss >= 1 - 1e-9) {
                if (result) record(result,p,samples,capacity);
                break;
            }
        }
        if (result) record(result, p, samples, capacity);
    }
    if (result) result->rest = p;
    return hypot(p.x-start.x,p.z-start.z);
}

ShotResult golf_shoot_club(int course, GolfPoint start, int club, double angle, double distance,
                           double timing, double windX, double windZ, GolfPoint *samples, int capacity) {
    start.y = golf_height(course, start.x, start.z);
    ShotResult shot = {.landing = -1, .rest = start};
    if (!isfinite(angle) || !isfinite(distance) || !isfinite(timing) || distance <= 0) {
        record(&shot, start, samples, capacity);
        return shot;
    }

    if (!golf_can_use(course, start, club)) club = golf_club(course, start);
    const double lofts[] = {30, 43, 0, 23};
    const double dispersion[] = {8, 7, 7, 8};
    const double spinRates[] = {2.6, 1.9, 0, 3.0};
    double loft = lofts[club] * degree;
    distance = fmin(distance, golf_club_range(course, start, club));
    timing = fmax(-1, fmin(timing, 1));

    double lo = 0, hi = club == GolfPutter ? 16 : 64;
    for (int i = 0; i < 18; ++i) {
        double v = 0.5 * (lo + hi);
        if (simulate(course, start, angle, loft, v, 0, 0, 0, NULL, NULL, 0) < distance) lo = v;
        else hi = v;
    }
    double speed = 0.5 * (lo + hi) * (1 - 0.07 * fabs(timing));
    angle += degree * dispersion[club] * timing;
    double spin = degree * spinRates[club] * timing;
    simulate(course, start, angle, loft, speed, windX, windZ, spin, &shot, samples, capacity);
    return shot;
}

ShotResult golf_shoot(int course, GolfPoint start, double angle, double distance, double timing,
                      double windX, double windZ, GolfPoint *samples, int capacity) {
    return golf_shoot_club(course, start, golf_club(course, start), angle, distance, timing,
                           windX, windZ, samples, capacity);
}
