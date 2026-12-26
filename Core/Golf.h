#ifndef HUD_GOLF_H
#define HUD_GOLF_H

// Meters, with +Y up and -Z down the fairway. Y is clearance above the turf.
typedef struct { double x, y, z; } GolfPoint;
typedef struct {
    int count;        // Number of samples written, including launch at t = 0
    int holed;
    int water;
    GolfPoint rest;   // Next lie (original position on a water penalty)
} ShotResult;

enum {
    GolfHz = 120,
    GolfCapacity = 20 * GolfHz + 1,
    GolfIron = 0, GolfWedge = 1, GolfPutter = 2,
    GolfFairway = 0, GolfGreen = 1, GolfSand = 2, GolfWater = 3
};

int golf_surface(GolfPoint position);
int golf_club(GolfPoint start);
double golf_max_distance(GolfPoint start);

// Angle in radians from -Z toward +X, distance in meters including rollout.
// Timing is a signed error in [-1,1], with 0 a centered release.
// Allocate GolfCapacity samples for full playback. Passing NULL or a shorter
// buffer limits output but never changes the outcome. Water ends at contact.
ShotResult golf_shoot(GolfPoint start, double angle, double distance, double timing,
                      GolfPoint *samples, int capacity);

#endif
