import Foundation

extension GolfPoint {
    static let tee = GolfPoint(x: 0, y: 0, z: 0)
    static let pin = GolfPoint(x: 0, y: 0, z: -90)

    var toCup: Double { distance(to: .pin) }
    var bearing: Double { atan2(-x, z - Self.pin.z) }
    var putt: Bool { golf_club(self) == GolfPutter }
    var club: String { ["Iron", "Wedge", "Putter"][Int(golf_club(self))] }

    func distance(to p: GolfPoint) -> Double { hypot(p.x - x, p.z - z) }

    func between(_ p: GolfPoint, _ t: Double) -> GolfPoint {
        GolfPoint(x: x + (p.x - x) * t, y: y + (p.y - y) * t, z: z + (p.z - z) * t)
    }
}

func unit(_ value: Double) -> Double { min(1, max(0, value)) }

private func smooth(_ t: Double) -> Double {
    let x = unit(t)
    return x * x * (3 - 2 * x)
}

struct Aim: Equatable {
    var turn = 0.0
    var adjustment = 0.0

    func target(from p: GolfPoint) -> Double {
        // The tee suggestion leaves a short birdie putt. A deliberate longer pull
        // or an upward aim adjustment can still set up an ace.
        let suggestion = p.putt ? p.toCup + 0.14 : p.toCup * (p.toCup > 48 ? 87/90 : 0.96)
        return min(golf_max_distance(p), suggestion * (1 + adjustment))
    }

    func moved(horizontal: Double, vertical: Double) -> Aim {
        let yaw = min(0.40, max(-0.40, turn + horizontal * 0.8))
        let amount = min(0.40, max(-0.65, adjustment - vertical * 1.25))
        return Aim(turn: abs(yaw) < 0.009 ? 0 : yaw,
                   adjustment: abs(amount) < 0.025 ? 0 : amount)
    }
}

enum Swing {
    static let sweetSpot = 0.26
    static let targetPull = 0.68
    static let cancelBelow = 0.12

    static func pull(distance: Double, startY: Double, height: Double) -> Double {
        // Leave enough room to reach full power from the bottom prompt.
        let travel = min(155, height * 0.21, max(24, (height - startY - 8) * 0.95))
        return unit(distance / travel)
    }

    // Time comes from a monotonic clock, independent of the UI refresh rate.
    static func needle(elapsed: Double) -> Double {
        -cos(max(0, elapsed) * .pi / 1.42)
    }

    static func error(needle: Double) -> Double {
        let miss = unit((abs(needle) - sweetSpot) / (1 - sweetSpot))
        return needle < 0 ? -miss : miss
    }

    static func distance(from p: GolfPoint, aim: Aim, pull: Double) -> Double {
        let target = aim.target(from: p)
        let limit = min(golf_max_distance(p), max(target * 1.35, target + 0.5))
        // A tactile plateau lets small hands hold the recommended power.
        let low = targetPull - 0.10
        let high = targetPull + 0.10
        if pull <= low { return target * unit(pull / low) }
        return target + (limit - target) * unit((pull - high) / (1 - high))
    }
}

struct Shot {
    let points: [GolfPoint]
    let result: ShotResult
    let angle: Double
    let error: Double
    let speed: Double

    init(start: GolfPoint, aim: Aim, pull: Double, needle: Double) {
        let range = Swing.distance(from: start, aim: aim, pull: pull)
        angle = start.bearing + aim.turn
        error = Swing.error(needle: needle)
        var path = Array(repeating: GolfPoint.tee, count: Int(GolfCapacity))
        result = golf_shoot(start, angle, range, error, &path, Int32(GolfCapacity))
        path.removeLast(path.count - Int(result.count))
        points = path
        speed = start.putt ? 1 : 1.5
    }

    var holed: Bool { result.holed != 0 }
    var water: Bool { result.water != 0 }
    var duration: Double { Double(points.count - 1) / Double(GolfHz) / speed }
    var endTime: Double { duration + (holed ? 0.55 : 1.0) }

    func position(_ seconds: Double) -> GolfPoint {
        let f = min(Double(points.count - 1), max(0, seconds * speed * Double(GolfHz)))
        let i = Int(f)
        return points[i].between(points[min(i+1, points.count-1)], f - Double(i))
    }
}

// Commit a shot exactly once at release. Presentation can be interrupted or
// skipped without advancing the score a second time or losing the ball.
struct Round: Codable {
    private(set) var x = 0.0
    private(set) var z = 0.0
    private(set) var strokes = 0
    private(set) var best: Int?
    private(set) var finished = false

    var ball: GolfPoint { GolfPoint(x: x, y: 0, z: z) }
    var title: String {
        switch strokes {
        case 1: return "Hole in one!"
        case 2: return "Birdie!"
        case 3: return "Par!"
        default: return "Hole complete!"
        }
    }

    mutating func record(_ shot: Shot) {
        guard !finished else { return }
        x = shot.result.rest.x
        z = shot.result.rest.z
        strokes += shot.water ? 2 : 1
        finished = shot.holed
        if finished { best = min(strokes, best ?? strokes) }
    }

    mutating func restart() {
        self = Round(best: best)
    }
}

// Camera uses world meters. Track a point on screen by its downward angle
// from the lens. This keeps flight composition consistent on iPhone and iPad.
struct Rig {
    var eye: GolfPoint
    var heading: Double
    var pitch: Double    // radians down from horizontal

    static func address(_ p: GolfPoint, yaw: Double = 0) -> Rig {
        let distance = min(5.4, 0.95 + p.toCup * 0.17)
        let height = distance * (p.putt ? 0.65 : 0.35)
        return follow(p, angle: p.bearing + yaw, back: distance, up: height, offset: 0.095)
    }

    private static func follow(_ p: GolfPoint, angle: Double, back: Double,
                               up: Double, offset: Double) -> Rig {
        let eye = GolfPoint(x: p.x - back * sin(angle), y: p.y + up, z: p.z + back * cos(angle))
        return Rig(eye: eye, heading: angle, pitch: atan2(up, back) - offset)
    }

    func blend(to other: Rig, amount: Double) -> Rig {
        let delta = other.heading - heading
        return Rig(eye: eye.between(other.eye, amount),
                   heading: heading + atan2(sin(delta), cos(delta)) * amount,
                   pitch: pitch + (other.pitch - pitch) * amount)
    }

    static func flight(_ shot: Shot, elapsed: Double, reduced: Bool) -> Rig {
        let start = shot.points[0]
        let ball = shot.position(elapsed)
        let initial = address(start, yaw: (shot.angle - start.bearing) * 0.7)
        let after = smooth((elapsed - shot.duration - 0.12) / 0.88)
        var pose = initial
        if !start.putt && !reduced {
            let last = shot.points[shot.points.count-1]
            let heading = atan2(last.x - start.x, start.z - last.z)
            let scale = min(1, max(0.35, start.distance(to: last) / 48))
            // Track the flight envelope, not each hop. A small delay leaves
            // headroom on the way up and reveals the landing area on descent.
            let previous = shot.position(elapsed - 0.23)
            let next = shot.position(elapsed + 0.13)
            let focus = previous.between(next, 0.5).between(ball, 0.35)
            let chase = follow(focus, angle: heading, back: 9 * scale,
                               up: 4 * scale + focus.y * 0.22, offset: 0.035)
            // Move up with the ball at takeoff, then ease into the wider follow shot.
            let launch = follow(ball, angle: initial.heading,
                                back: start.distance(to: initial.eye), up: initial.eye.y, offset: 0.095)
            pose = launch.blend(to: chase, amount: smooth(elapsed / 0.72))
        } else {
            // Keep the camera planted on putts and with Reduce Motion. Ease
            // the view around only when a miss would leave a narrow screen.
            let direction = atan2(ball.x - pose.eye.x, pose.eye.z - ball.z)
            let delta = direction - pose.heading
            let offset = atan2(sin(delta), cos(delta))
            pose.heading += offset - min(0.13, max(-0.13, offset))
            let elevation = atan2(ball.y - pose.eye.y, ball.distance(to: pose.eye))
            pose.pitch = min(pose.pitch, 0.31 - elevation)
        }
        if shot.holed || after == 0 { return pose }
        if shot.water || reduced {
            // Cut back to the lie rather than rushing backwards across the course.
            return after < 0.7 ? pose : address(shot.result.rest)
        }
        // Orbit instead of lerping through the ball after an overshoot.
        let end = address(shot.result.rest)
        let heading = atan2(ball.x - pose.eye.x, pose.eye.z - ball.z)
        let turn = end.heading - heading
        let angle = heading + atan2(sin(turn), cos(turn)) * after
        let back = ball.distance(to: pose.eye)
        let up = pose.eye.y - ball.y
        let offset = atan2(up, back) - pose.pitch
        var orbit = follow(ball, angle: angle, back: back + (ball.distance(to: end.eye)-back)*after,
                           up: up + (end.eye.y-up)*after, offset: offset + (0.095 - offset) * after)
        let yaw = pose.heading - heading
        orbit.heading += atan2(sin(yaw), cos(yaw)) * (1 - after)
        return orbit
    }
}
