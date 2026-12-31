#ifndef HUD_GOLF_H
#define HUD_GOLF_H

// Internal SI units. Z decreases toward the cup at (0, 0, -90).
typedef struct { double x, y, z; } GolfPoint;
// Axis-aligned ellipse on the fairway. rx and rz are radii in metres.
typedef struct { double x, z, rx, rz; int surface; } GolfHazard;
typedef struct {
    int count, holed, water, lip;
    int landing;      // first touchdown, -1 for a putt
    GolfPoint rest;   // after penalties
} ShotResult;

enum {
    GolfHz = 120, GolfCaptureTicks = 18,
    GolfCapacity = 20 * GolfHz + 1,
    GolfIron = 0, GolfWedge = 1, GolfPutter = 2, GolfDriver = 3,
    GolfFairway = 0, GolfGreen = 1, GolfSand = 2, GolfWater = 3,
    Hawaii = 0, Rainforest = 1, Volcano = 2, Christmas = 3
};

// Course ID = 4 * zero-based hole index + world. Shared by mesh and simulation.
int golf_par(int course);
double golf_tee_z(int course);
double golf_axis(int course, double z);
double golf_width(int course, double z);
double golf_height(int course, double x, double z);
int golf_hazard_count(int course);
GolfHazard golf_hazard(int course, int index);
int golf_surface(int course, GolfPoint position);
int golf_club(int course, GolfPoint start);
double golf_max_distance(int course, GolfPoint start);
int golf_can_use(int course, GolfPoint start, int club);
double golf_club_range(int course, GolfPoint start, int club);

// Angle in radians from -Z toward +X, distance in still air including rollout.
// Timing is a signed error in [-1,1]. Wind is the velocity of the air in m/s.
// Allocate GolfCapacity samples for full playback. Passing NULL or a shorter
// buffer limits output but never changes the outcome. Water ends at contact.
ShotResult golf_shoot(int course, GolfPoint start, double angle, double distance, double timing,
                      double windX, double windZ, GolfPoint *samples, int capacity);
// Unavailable clubs fall back to the automatic choice for the ball's lie.
ShotResult golf_shoot_club(int course, GolfPoint start, int club, double angle, double distance,
                           double timing, double windX, double windZ, GolfPoint *samples, int capacity);

#endif
