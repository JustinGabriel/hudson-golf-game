#include "../Core/Golf.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static GolfPoint path[GolfCapacity];
static const GolfPoint tee = {0, 0, 0};
static const GolfPoint pin = {0, 0, -90};

static double distance(GolfPoint a, GolfPoint b) {
    return hypot(a.x - b.x, a.z - b.z);
}

static ShotResult shoot(GolfPoint start, double angle, double meters, double timing) {
    ShotResult r = golf_shoot(start, angle, meters, timing, path, GolfCapacity);
    assert(r.count > 0 && r.count < GolfCapacity);
    assert(distance(start, path[0]) == 0);
    assert(r.rest.y == 0);
    assert(distance(r.water ? start : path[r.count - 1], r.rest) < 1e-9);
    assert(!r.holed || distance(r.rest, pin) == 0);
    for (int i = 0; i < r.count; ++i) {
        assert(isfinite(path[i].y) && path[i].y >= 0);
        if (i > 0) assert(distance(path[i - 1], path[i]) < 0.5);
    }
    return r;
}

static void test_birdie(void) {
    assert(golf_club(tee) == GolfIron);
    ShotResult drive = shoot(tee, 0, 87, 0);
    assert(!drive.holed && !drive.water);
    assert(fabs(distance(drive.rest, pin) - 3) < 0.02);
    assert(golf_club(drive.rest) == GolfPutter);

    // One flight and two lower hops, followed by a decelerating roll.
    int peaks = 0;
    double last_peak = 20;
    for (int i = 1; i < drive.count - 1; ++i) {
        if (path[i-1].y < path[i].y && path[i].y >= path[i+1].y) {
            assert(path[i].y < last_peak);
            if (peaks == 0) assert(path[i].y > 10);
            last_peak = path[i].y;
            peaks++;
        }
    }
    assert(peaks == 3);
    int n = drive.count - 1;
    assert(path[n-GolfHz].y == 0);
    assert(distance(path[n-GolfHz], drive.rest) > 0.3);
    assert(distance(path[n-1], drive.rest) < 0.001);

    ShotResult putt = shoot(drive.rest, 0, 3, 0);
    assert(putt.holed);
    for (int i = 0; i < putt.count; ++i) assert(path[i].y == 0);
}

static void test_aim_and_timing(void) {
    assert(shoot(tee, 0, 90, 0).holed);
    ShotResult early = shoot(tee, 0, 87, -1);
    ShotResult late = shoot(tee, 0, 87, 1);
    assert(early.rest.x < -10 && late.rest.x > 10);
    assert(fabs(early.rest.x + late.rest.x) < 1e-9);
    assert(distance(tee, early.rest) < 87);
    assert(golf_club(late.rest) == GolfWedge);

    // A mishit is recoverable from either side, even beyond the pin.
    GolfPoint lies[] = {early.rest, late.rest, {-3,0,-92}, {0,0,-90.1},
                        {14,0,-90}, {27,0,-90}, {0,0,-48}, {0,0,-100}};
    for (size_t i = 0; i < sizeof(lies) / sizeof(lies[0]); ++i) {
        GolfPoint p = lies[i];
        double aim = atan2(pin.x - p.x, p.z - pin.z);
        assert(shoot(p, aim, distance(p, pin), 0).holed);
    }

    GolfPoint green = {0, 0, -87};
    assert(shoot(green, 0, 3, 0.2).holed);
    assert(!shoot(green, 0, 3, 1).holed);
    assert(!shoot(green, 0, 2, 0).holed);
    ShotResult too_fast = shoot(green, 0, 7, 0);
    assert(!too_fast.holed && too_fast.rest.z < -93);
}

static void test_beach(void) {
    assert(golf_surface((GolfPoint){0,0,-77}) == GolfGreen);
    assert(golf_surface((GolfPoint){24,0,-45}) == GolfFairway);
    assert(golf_surface((GolfPoint){0,0,25}) == GolfSand);
    assert(golf_surface((GolfPoint){0,0,-120}) == GolfWater);

    double right = acos(0.0);
    ShotResult bunker = shoot(tee, right, 28, 0);
    assert(golf_surface(bunker.rest) == GolfSand);
    assert(golf_club(bunker.rest) == GolfWedge);
    assert(golf_max_distance(bunker.rest) == 43);
    ShotResult splash = shoot(bunker.rest, right, 20, 0);
    assert(splash.water && !splash.holed);
    assert(golf_surface(path[splash.count - 1]) == GolfWater);
    assert(path[splash.count - 1].y == 0);
    assert(distance(splash.rest, bunker.rest) == 0);
    ShotResult recovery = shoot(splash.rest, -right, 28, 0);
    assert(!recovery.water && distance(recovery.rest, tee) < 0.02);
}

static void test_replay_and_bounds(void) {
    ShotResult drive = shoot(tee, 0, 1000, 0);
    assert(fabs(distance(drive.rest, tee) - golf_max_distance(tee)) < 0.02);
    GolfPoint prefix[5] = {0};
    ShotResult short_copy = golf_shoot(tee, 0, 116, 0, prefix, 4);
    assert(short_copy.count == 4 && distance(short_copy.rest, drive.rest) == 0);
    for (int i = 0; i < 4; ++i) {
        assert(distance(prefix[i], path[i]) == 0 && prefix[i].y == path[i].y);
    }
    assert(prefix[4].y == 0 && prefix[4].z == 0);
    ShotResult silent = golf_shoot(tee, 0, 90, 0, NULL, 0);
    assert(silent.count == 0 && silent.holed);
    assert(shoot(tee, 0, 0, 0).count == 1);
}

int main(void) {
    test_birdie();
    test_aim_and_timing();
    test_beach();
    test_replay_and_bounds();
    puts("Physics passed: birdie, aim and timing, beach, replay and bounds");
    return 0;
}
