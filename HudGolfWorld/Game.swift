import Foundation

extension UserDefaults {
    // UI tests exercise real save/continue without touching a player's round.
    static let golfProfile: UserDefaults = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-testGolfMenu") {
            let domain = "HudGolfWorld.MenuTests"
            let isolated = UserDefaults(suiteName: domain)!
            isolated.removePersistentDomain(forName: domain)
            return isolated
        }
        #endif
        return .standard
    }()
}

func yards(_ meters: Double) -> String {
    let yd = meters / 0.9144
    return String(format: yd < 10 ? "%.1f yd" : "%.0f yd", yd)
}

enum World: Int, Codable, CaseIterable {
    case beach, forest, crater, village

    var name: String { ["Hawaii", "Rainforest", "Volcano", "Christmas"][rawValue] }
    var course: String { ["Skipper’s Cove", "Fern Falls", "Crater Crown", "Lantern Village"][rawValue] }
    var symbol: String { ["sun.horizon.fill", "leaf.fill", "flame.fill", "snowflake"][rawValue] }
    var hazard: String { self == .crater ? "Lava" : self == .village ? "Ice water" : "Water" }
    var holes: [String] {
        switch self {
        case .beach: return ["Calm Beach", "Lighthouse", "Whale Watch", "Coral Way", "Twin Bays", "Tide Pool", "Palm Run", "Sea Spray", "Sunset Key"]
        case .forest: return ["River Bend", "Canopy", "Fern Falls", "Vine Valley", "Blue Pool", "Orchid Trail", "The Lagoon", "Toucan Turn", "Cloud Forest"]
        case .crater: return ["Terraces", "Warm Air", "Crater Rim", "Cinder Cone", "Basalt Bend", "Ember Way", "Red Ridge", "Molten Mile", "Summit"]
        case .village: return ["First Light", "Toy Train", "Town Square", "Sleigh Ride", "Snowy Pines", "The Bakery", "Bell Lane", "Starlight", "North Pole"]
        }
    }
}

struct Hole: Equatable {
    var world: World = .beach
    var index = 0
    var code: Int32 { Int32(4 * index + world.rawValue) }
    var name: String { world.holes[index] }
    var tee: GolfPoint { GolfPoint(x: 0, y: 0, z: golf_tee_z(code)) }
    var par: Int { Int(golf_par(code)) }
}

struct Wind: Codable, Equatable {
    let mph: Int
    let heading: Double
    static let calm = Wind(mph: 0, heading: 0)
    static func roll(_ world: World) -> Wind {
        Wind(mph: Int.random(in: 1...(4 + world.rawValue * 2)), heading: Double.random(in: 0..<(2 * .pi)))
    }
    var x: Double { Double(mph) * 0.44704 * sin(heading) }
    var z: Double { -Double(mph) * 0.44704 * cos(heading) }
}

extension GolfPoint {
    static let tee = GolfPoint(x: 0, y: 0, z: 0)
    static let pin = GolfPoint(x: 0, y: 0, z: -90)

    var toCup: Double { distance(to: .pin) }
    var bearing: Double { atan2(-x, z - Self.pin.z) }
    var putt: Bool { toCup <= 13 }
    func club(_ hole: Hole) -> String {
        ["Iron", "Wedge", "Putter"][Int(golf_club(hole.code, self))]
    }
    func distance(to p: GolfPoint) -> Double { hypot(p.x - x, p.z - z) }
    func between(_ p: GolfPoint, _ t: Double) -> GolfPoint {
        GolfPoint(x: x + (p.x-x)*t, y: y + (p.y-y)*t, z: z + (p.z-z)*t)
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

    func moved(horizontal: Double, vertical: Double) -> Aim {
        let yaw = min(0.55, max(-0.55, turn + horizontal * 0.76))
        let amount = min(0.25, max(-0.65, adjustment - vertical * 1.25))
        return Aim(turn: abs(yaw) < 0.006 ? 0 : yaw, adjustment: abs(amount) < 0.02 ? 0 : amount)
    }

    // Aerial scout assumes a full swing. Changing the aim adjusts the
    // reference, but pulling never reveals or moves the landing marker.
    func fullRange(from p: GolfPoint, hole: Hole) -> Double {
        let limit = golf_max_distance(hole.code, p)
        if p.putt { return min(limit, p.toCup < 1 ? 1.8 : p.toCup < 3 ? 5 : p.toCup < 7 ? 11 : 21) }
        let stock = p.toCup < 24 ? 31.0 : 0.9 * limit
        return min(limit, stock * (1 + adjustment))
    }
}

// Accumulate phase at the previous speed before changing power. Multiplying
// total elapsed time by the new speed would make the needle jump on a drag.
struct Swing {
    static let sweetSpot = 0.26
    static let cancelBelow = 0.12
    private var phase = 0.0
    private var changed: Double
    private(set) var amount = 0.0

    init(at time: Double) { changed = time }

    static func pull(distance: Double, startY: Double, height: Double) -> Double {
        let travel = min(155, height * 0.21, max(24, (height - startY - 8) * 0.95))
        return unit(distance / travel)
    }

    private var rate: Double { .pi * (0.43 + 1.02 * amount * amount) }
    mutating func update(_ power: Double, at time: Double) {
        phase += max(0, time - changed) * rate
        changed = time
        amount = unit(power)
    }

    func needle(at time: Double) -> Double {
        -cos(phase + max(0, time - changed) * rate)
    }

    static func error(needle: Double) -> Double {
        let miss = unit((abs(needle) - sweetSpot) / (1 - sweetSpot))
        return needle < 0 ? -miss : miss
    }
}

struct Shot {
    let points: [GolfPoint]
    let result: ShotResult
    let angle: Double
    let error: Double
    let speed: Double
    let slowWindow: Range<Double>?
    let closest: Double

    // For the glowing putt line, compensate for the height difference, then
    // refine the initial heading using the lateral drift of two trial rolls.
    static func greenRead(from p: GolfPoint, hole: Hole) -> (angle: Double, range: Double) {
        let range = max(0.1, p.toCup - p.y * 7 / 0.95 + 0.12)
        var angle = p.bearing
        for _ in 0..<2 {
            let trial = golf_shoot(hole.code, p, angle, range, 0, 0, 0, nil, 0)
            if trial.holed != 0 { break }
            let drift = trial.rest.x * cos(p.bearing) + (trial.rest.z + 90) * sin(p.bearing)
            angle -= atan2(drift, max(0.5, p.toCup))
        }
        return (angle, range)
    }

    init(start: GolfPoint, aim: Aim, pull: Double, needle: Double,
         hole: Hole = Hole(), wind: Wind = .calm, guide: Bool = false) {
        let read = start.putt ? Self.greenRead(from: start, hole: hole) : nil
        var range = aim.fullRange(from: start, hole: hole) * pow(unit(pull), start.putt ? 1.65 : 1.15)
        if guide, let read { range = read.range }
        angle = (read?.angle ?? start.bearing) + aim.turn
        error = Swing.error(needle: needle)
        var path = Array(repeating: GolfPoint.tee, count: Int(GolfCapacity))
        result = golf_shoot(hole.code, start, angle, range, error, wind.x, wind.z, &path, Int32(GolfCapacity))
        path.removeLast(path.count - Int(result.count))
        points = path
        speed = start.putt ? 1 : 1.5
        var near = 0
        for i in path.indices where path[i].toCup < path[near].toCup && path[i].y < 0.5 { near = i }
        closest = path[near].toCup
        if !start.putt && closest <= 0.85 && !guide {
            let t = Double(near) / Double(GolfHz)
            let end = Double(path.count - 1) / Double(GolfHz)
            slowWindow = max(0, t - 0.48)..<min(end, t + 0.38)
        } else {
            slowWindow = nil
        }
    }

    var landing: GolfPoint { points[max(0, min(points.count - 1, Int(result.landing)))] }
    var holed: Bool { result.holed != 0 }
    var water: Bool { result.water != 0 }
    var lipOut: Bool { result.lip != 0 && !holed }
    var highlight: Bool {
        !water && (holed || slowWindow != nil || (error == 0 && points[0].toCup - result.rest.toCup > 12)
                   || (!points[0].putt && result.rest.toCup < 6))
    }
    var duration: Double {
        let normal = Double(points.count - 1) / Double(GolfHz) / speed
        guard let window = slowWindow else { return normal }
        return normal + (window.upperBound-window.lowerBound) * (1 / 0.30 - 1 / speed)
    }
    var endTime: Double { duration + (holed ? 0.7 : 1.0) }

    // Replay and the live camera share this exact time mapping. Simulation
    // stays at 120 Hz regardless of how long the close-up lasts.
    func simulationTime(_ elapsed: Double) -> Double {
        guard let window = slowWindow else { return elapsed * speed }
        let before = window.lowerBound / speed
        let slow = (window.upperBound - window.lowerBound) / 0.30
        if elapsed < before { return elapsed * speed }
        return window.lowerBound + min(elapsed - before, slow) * 0.30 + max(0, elapsed - before - slow) * speed
    }

    func position(_ seconds: Double) -> GolfPoint {
        let f = min(Double(points.count - 1), max(0, simulationTime(seconds) * Double(GolfHz)))
        let i = Int(f)
        return points[i].between(points[min(i+1, points.count-1)], f - Double(i))
    }
}

struct Round: Codable {
    static let lengths = [3, 6, 9]
    let world: World
    let length: Int
    private(set) var scores: [Int] = []
    private(set) var x = 0.0
    private(set) var z: Double
    private(set) var strokes = 0
    private(set) var finished = false
    private(set) var wind: Wind

    init(world: World = .beach, length: Int = 3) {
        self.world = world
        self.length = length
        z = Hole(world: world).tee.z
        wind = .roll(world)
    }

    var hole: Hole { Hole(world: world, index: finished ? scores.count - 1 : scores.count) }
    var complete: Bool { finished && scores.count == length }
    var total: Int { scores.reduce(0,+) }
    // A save may decode but still point outside the course's list of holes.
    var isPlayableSave: Bool {
        guard Self.lengths.contains(length), scores.count <= length,
              finished ? (!scores.isEmpty && scores.last == strokes) : scores.count < length,
              scores.allSatisfy({ $0 > 0 && $0 < Int.max / 10 }),
              strokes >= 0, strokes < Int.max / 10, (0...10).contains(wind.mph),
              wind.heading.isFinite, x.isFinite, z.isFinite else { return false }
        return golf_surface(hole.code, ball) != GolfWater
    }
    var ball: GolfPoint { GolfPoint(x: x, y: golf_height(hole.code,x,z), z: z) }
    var title: String {
        if strokes == 1 { return "Hole in one!" }
        switch strokes - hole.par {
        case -3: return "Albatross!"
        case -2: return "Eagle!"
        case -1: return "Birdie!"
        case 0: return "Par!"
        default: return "Hole complete!"
        }
    }

    mutating func record(_ shot: Shot) {
        guard !finished else { return }
        x = shot.result.rest.x
        z = shot.result.rest.z
        strokes += shot.water ? 2 : 1
        finished = shot.holed
        if finished { scores.append(strokes) }
    }

    mutating func advance() {
        guard finished, !complete else { return }
        finished = false
        wind = .roll(world)
        restart()
    }

    mutating func restart() {
        guard !finished else { return }
        strokes = 0
        x = 0
        z = hole.tee.z
    }

    mutating func resumeBeach(x: Double, z: Double, strokes: Int) {
        self.x = x
        self.z = z
        self.strokes = strokes
    }
}

struct Tour: Codable {
    private(set) var round = Round()
    private(set) var started = false
    private(set) var unlocked = 1
    private(set) var records: [String:Int] = [:]
    private(set) var beachBest: Int?
    var canResume: Bool { started && !round.complete }
    var next: World? { World(rawValue: round.world.rawValue + 1) }
    func canPlay(_ world: World) -> Bool { world.rawValue < unlocked }

    static func restore(_ defaults: UserDefaults = .golfProfile) -> Tour {
        if let data = defaults.data(forKey: "tour.v1"), var tour = try? JSONDecoder().decode(Self.self, from: data) {
            tour.unlocked = min(World.allCases.count, max(1, tour.unlocked))
            if !tour.round.isPlayableSave || !tour.canPlay(tour.round.world) {
                // Discard only the invalid round. Keep unlocks and personal bests.
                tour.round = Round()
                tour.started = false
            }
            return tour
        }
        struct Legacy: Decodable { let x,z: Double; let strokes: Int; let best: Int?; let finished: Bool }
        var tour = Tour()
        if let data = defaults.data(forKey: "calmBeach.v1"), let old = try? JSONDecoder().decode(Legacy.self, from: data) {
            tour.beachBest = old.best
            if !old.finished && old.strokes > 0 {
                tour.round.resumeBeach(x: old.x, z: old.z, strokes: old.strokes)
                tour.started = tour.round.isPlayableSave
                if !tour.started { tour.round = Round() }
            }
        }
        return tour
    }

    func save(_ defaults: UserDefaults = .golfProfile) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "tour.v1") }
    }

    func best(_ world: World, _ length: Int) -> Int? { records["\(world.rawValue)-\(length)"] }

    @discardableResult
    mutating func start(_ world: World, length: Int) -> Bool {
        guard canPlay(world), Round.lengths.contains(length) else { return false }
        round = Round(world: world, length: length)
        started = true
        return true
    }

    mutating func record(_ shot: Shot) {
        guard started, !round.finished else { return }
        round.record(shot)
        if round.finished && round.hole.code == 0 {
            beachBest = min(beachBest ?? Int.max, round.strokes)
        }
        if round.complete {
            unlocked = min(World.allCases.count, max(unlocked, round.world.rawValue + 2))
            let key = "\(round.world.rawValue)-\(round.length)"
            records[key] = min(records[key] ?? Int.max, round.total)
        }
    }

    mutating func advance() { round.advance() }
    mutating func restart() { round.restart() }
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

    static func aerial(_ landing: GolfPoint, heading: Double) -> Rig {
        follow(landing, angle: heading, back: 9, up: 51, offset: 0)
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
                                back: start.distance(to: initial.eye), up: initial.eye.y - start.y, offset: 0.095)
            pose = launch.blend(to: chase, amount: smooth(elapsed / 0.72))
            if let window = shot.slowWindow {
                let t = shot.simulationTime(min(elapsed, shot.duration))
                let zoom = smooth((t - window.lowerBound + 0.45) / 0.58)
                let close = follow(ball, angle: heading, back: 1.95, up: 1.32, offset: 0.04)
                pose = pose.blend(to: close, amount: zoom)
            }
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
                           up: up + (end.eye.y-ball.y-up)*after, offset: offset + (0.095 - offset) * after)
        let yaw = pose.heading - heading
        orbit.heading += atan2(sin(yaw), cos(yaw)) * (1 - after)
        return orbit
    }
}
