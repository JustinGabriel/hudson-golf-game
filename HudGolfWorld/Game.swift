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
    func distance(to p: GolfPoint) -> Double { hypot(p.x - x, p.z - z) }
    func between(_ p: GolfPoint, _ t: Double) -> GolfPoint {
        GolfPoint(x: x + (p.x-x)*t, y: y + (p.y-y)*t, z: z + (p.z-z)*t)
    }
}

enum Club: Int, CaseIterable {
    case iron, wedge, putter, driver
    var name: String { ["Iron", "Wedge", "Putter", "Driver"][rawValue] }
    var description: String {
        switch self {
        case .driver: return "Big drive • Long tees"
        case .iron: return "Steady flight"
        case .wedge: return "High and soft"
        case .putter: return "Roll on the green"
        }
    }

    static func recommended(at p: GolfPoint, hole: Hole) -> Club {
        Club(rawValue: Int(golf_club(hole.code, p))) ?? .iron
    }
    func available(at p: GolfPoint, hole: Hole) -> Bool {
        golf_can_use(hole.code, p, Int32(rawValue)) != 0
    }
    func reach(from p: GolfPoint, hole: Hole) -> Double {
        golf_club_range(hole.code, p, Int32(rawValue))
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
    func fullRange(from p: GolfPoint, hole: Hole, club: Club? = nil) -> Double {
        let selected = club ?? .recommended(at: p, hole: hole)
        let limit = selected.reach(from: p, hole: hole)
        if p.putt { return min(limit, p.toCup < 1 ? 1.8 : p.toCup < 3 ? 5 : p.toCup < 7 ? 11 : 21) }
        let stock = selected == .wedge && p.toCup < 24 ? 31.0 : 0.9 * limit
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
    let club: Club
    let power: Double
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
         hole: Hole = Hole(), wind: Wind = .calm, guide: Bool = false, club: Club? = nil) {
        if let club, club.available(at: start, hole: hole) {
            self.club = club
        } else {
            self.club = .recommended(at: start, hole: hole)
        }
        power = unit(pull)
        let read = start.putt ? Self.greenRead(from: start, hole: hole) : nil
        var range = aim.fullRange(from: start, hole: hole, club: self.club) * pow(power, start.putt ? 1.65 : 1.15)
        if guide, let read { range = read.range }
        angle = (read?.angle ?? start.bearing) + aim.turn
        error = Swing.error(needle: needle)
        var path = Array(repeating: GolfPoint.tee, count: Int(GolfCapacity))
        result = golf_shoot_club(hole.code, start, Int32(self.club.rawValue), angle, range,
                                 error, wind.x, wind.z, &path, Int32(GolfCapacity))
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

enum Finish: Int, CaseIterable {
    case complete, par, birdie, eagle, albatross, ace
    init(strokes: Int, par: Int) {
        if strokes == 1 { self = .ace; return }
        switch strokes - par {
        case -3: self = .albatross
        case -2: self = .eagle
        case -1: self = .birdie
        case 0: self = .par
        default: self = .complete
        }
    }
    var title: String {
        ["Hole complete!", "Par!", "Birdie!", "Eagle!", "Albatross!", "Hole in one!"][rawValue]
    }
}

struct ComputerPlayer: Codable {
    let level: Difficulty
    let seed: UInt64
    var x = 0.0
    var z: Double
    var strokes = 0
    var scores: [Int] = []
    var finished = false
    var turn = false

    var total: Int { scores.reduce(0, +) }

    func ball(on hole: Hole) -> GolfPoint {
        GolfPoint(x: x, y: golf_height(hole.code, x, z), z: z)
    }

    mutating func reset(on hole: Hole) {
        x = 0
        z = hole.tee.z
        strokes = 0
        finished = false
        turn = false
        scores = Array(scores.prefix(hole.index))
    }

    mutating func record(_ shot: Shot, playerDone: Bool) {
        x = shot.result.rest.x
        z = shot.result.rest.z
        strokes += shot.water ? 2 : 1
        finished = shot.holed
        if finished { scores.append(strokes) }
        turn = playerDone && !finished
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
    // Optional so pre-match saves remain solo rounds.
    private(set) var opponent: ComputerPlayer?

    init(world: World = .beach, length: Int = 3, difficulty: Difficulty? = nil) {
        self.world = world
        self.length = length
        z = Hole(world: world).tee.z
        wind = .roll(world)
        if let difficulty {
            opponent = ComputerPlayer(level: difficulty, seed: .random(in: 0...UInt64(UInt32.max)), z: z)
        }
    }

    var hole: Hole { Hole(world: world, index: finished ? scores.count - 1 : scores.count) }
    var computerTurn: Bool { opponent?.turn == true }
    var holeComplete: Bool { finished && (opponent?.finished ?? true) }
    var complete: Bool { holeComplete && scores.count == length }
    var activeBall: GolfPoint {
        if computerTurn, let opponent { return opponent.ball(on: hole) }
        return ball
    }
    func computerShot() -> Shot? {
        guard computerTurn, let opponent, !opponent.finished else { return nil }
        return opponent.level.shot(from: activeBall, hole: hole, wind: wind, strokes: opponent.strokes, seed: opponent.seed)
    }
    var total: Int { scores.reduce(0,+) }
    // A save may decode but still point outside the course's list of holes.
    var isPlayableSave: Bool {
        guard Self.lengths.contains(length), scores.count <= length,
              finished ? (!scores.isEmpty && scores.last == strokes) : scores.count < length,
              scores.allSatisfy({ $0 > 0 && $0 < Int.max / 10 }),
              strokes >= 0, strokes < Int.max / 10, (0...10).contains(wind.mph),
              wind.heading.isFinite, x.isFinite, z.isFinite else { return false }
        if let opponent {
            guard opponent.scores.count == hole.index + (opponent.finished ? 1 : 0),
                  opponent.scores.allSatisfy({ $0 > 0 && $0 < Int.max / 10 }),
                  opponent.strokes >= 0, opponent.strokes < Int.max / 10,
                  opponent.finished ? (opponent.scores.last == opponent.strokes && !computerTurn) : (!finished || computerTurn),
                  golf_surface(hole.code, opponent.ball(on: hole)) != GolfWater else { return false }
        }
        return golf_surface(hole.code, ball) != GolfWater
    }
    var ball: GolfPoint { GolfPoint(x: x, y: golf_height(hole.code,x,z), z: z) }
    var finish: Finish { Finish(strokes: strokes, par: hole.par) }
    var title: String { finish.title }

    // A new pool may cover a resting lie from an older release.
    mutating func recoverLie() {
        guard !finished, (0..<9).contains(scores.count), z >= -90, z <= hole.tee.z,
              golf_surface(hole.code, ball) == GolfWater else { return }
        let axis = golf_axis(hole.code, z)
        guard abs(x - axis) <= golf_width(hole.code, z) else { return }
        x = axis
    }

    mutating func record(_ shot: Shot) {
        guard !holeComplete else { return }
        if computerTurn {
            opponent?.record(shot, playerDone: finished)
            return
        }
        guard !finished else { return }
        x = shot.result.rest.x
        z = shot.result.rest.z
        strokes += shot.water ? 2 : 1
        finished = shot.holed
        if finished { scores.append(strokes) }
        if opponent?.finished == false { opponent?.turn = true }
    }

    mutating func advance() {
        guard holeComplete, !complete else { return }
        finished = false
        wind = .roll(world)
        restart()
    }

    mutating func restart() {
        guard !finished else { return }
        strokes = 0
        x = 0
        let current = hole
        z = current.tee.z
        opponent?.reset(on: current)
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
            tour.round.recoverLie()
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
                tour.round.recoverLie()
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
    mutating func start(_ world: World, length: Int, difficulty: Difficulty? = nil) -> Bool {
        guard canPlay(world), Round.lengths.contains(length) else { return false }
        round = Round(world: world, length: length, difficulty: difficulty)
        started = true
        return true
    }

    mutating func record(_ shot: Shot) {
        guard started, !round.holeComplete else { return }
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

// Fit the playable boundaries and the complete reference shot into the space
// between the HUD and the club panel. A wide iPad presents the tee on the left.
struct CourseMap {
    let size: CGSize
    let shot: Shot
    let rig: Rig
    let pointsPerMeter: Double
    let window: CGRect

    init(hole: Hole, shot: Shot, size: CGSize) {
        self.shot = shot
        self.size = size
        let w = Double(max(1, size.width)), h = Double(max(1, size.height))
        let across = w > h
        let top = min(136, h * 0.23)
        let bottom = min(h < 670 ? 140.0 : 171.0, h * 0.255)
        let region = CGRect(x: 24, y: top, width: max(1, w - 94), height: max(1, h - top - bottom))
        window = region
        var minX = -29.0, maxX = 29.0
        var minZ = GolfPoint.pin.z - 29, maxZ = hole.tee.z + 29
        for z in stride(from: GolfPoint.pin.z, through: hole.tee.z, by: 1) {
            let x = golf_axis(hole.code, z), r = golf_width(hole.code, z) + 5
            minX = min(minX, x - r)
            maxX = max(maxX, x + r)
        }
        for p in shot.points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minZ = min(minZ, p.z)
            maxZ = max(maxZ, p.z)
        }
        let spanX = maxX - minX, spanZ = maxZ - minZ
        let scale = min(Double(region.width) / (across ? spanZ : spanX),
                        Double(region.height) / (across ? spanX : spanZ))
        pointsPerMeter = scale
        let dx = (w/2 - Double(region.midX)) / scale
        let dy = (h/2 - Double(region.midY)) / scale
        let eye = GolfPoint(x: (minX + maxX)/2 + (across ? dy : dx),
                            y: h / (2 * scale * tan(Rig.halfFOV)),
                            z: (minZ + maxZ)/2 + (across ? -dx : dy))
        rig = Rig(eye: eye, heading: across ? -.pi/2 : 0, pitch: .pi/2)
    }

    func point(_ p: GolfPoint) -> CGPoint {
        let x = (p.x - rig.eye.x) * pointsPerMeter
        let z = (p.z - rig.eye.z) * pointsPerMeter
        return CGPoint(x: Double(size.width)/2 + (rig.heading == 0 ? x : -z),
                       y: Double(size.height)/2 + (rig.heading == 0 ? z : x))
    }
}

// Camera uses world meters. Track a point on screen by its downward angle
// from the lens. This keeps flight composition consistent on iPhone and iPad.
struct Rig {
    static let halfFOV = 28 * Double.pi / 180
    static let cupRadius = 0.16
    static let cupToBall = 2.53
    var eye: GolfPoint
    var heading: Double
    var pitch: Double    // radians down from horizontal

    static func address(_ p: GolfPoint, yaw: Double = 0) -> Rig {
        if p.putt {
            return puttView(p, heading: p.bearing + yaw)
        }
        let distance = min(5.4, 0.95 + p.toCup * 0.17)
        return follow(p, angle: p.bearing + yaw, back: distance, up: distance * 0.235, offset: 0.095)
    }

    private static func puttView(_ p: GolfPoint, heading: Double) -> Rig {
        let distance = 1.85 + min(1.35, p.toCup * 0.125)
        return follow(p, angle: heading, back: distance, up: distance * 0.74, offset: 0.19)
    }

    func depth(_ p: GolfPoint) -> Double {
        let forward = (p.x-eye.x)*sin(heading) - (p.z-eye.z)*cos(heading)
        return forward*cos(pitch) + (eye.y-p.y)*sin(pitch)
    }

    // Correct perspective at the ball center. Keep the cup's actual rim and
    // capture radius fixed, even as the follow camera approaches a tap-in.
    func ballRadius(_ p: GolfPoint, putting: Bool) -> Double {
        let large = min(0.155, max(0.035, eye.distance(to: p) * 0.027))
        let ratio = Self.cupRadius / Self.cupToBall
        let corrected = ratio * depth(p) / max(0.5, depth(.pin) + ratio * sin(pitch))
        let small = min(0.10, max(0.008, corrected))
        if putting { return small }
        let amount = max(smooth((p.toCup - 13) / 4), smooth((p.y - 0.2) / 1.4))
        return small + amount * (large-small)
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
            let carry = max(0.1, Double(shot.result.landing) / Double(GolfHz))
            let progress = unit(shot.simulationTime(elapsed) / carry)
            let sweep = sin(.pi * progress)
            let side = shot.error < 0 ? -1.0 : 1.0
            let chase = follow(focus, angle: heading + side * sweep * 0.23,
                               back: (9 + 3 * sweep) * scale,
                               up: 4 * scale + focus.y * 0.22 + 2 * sin(progress * .pi/2) * scale,
                               offset: 0.035)
            // Move up with the ball at takeoff, then ease into the wider follow shot.
            let launch = follow(ball, angle: initial.heading,
                                back: start.distance(to: initial.eye), up: initial.eye.y - start.y, offset: 0.095)
            let takeoff = initial.blend(to: launch, amount: smooth(elapsed / 0.24))
            pose = takeoff.blend(to: chase, amount: smooth(elapsed / 0.86))
            if let window = shot.slowWindow {
                let t = shot.simulationTime(min(elapsed, shot.duration))
                let zoom = smooth((t - window.lowerBound + 0.45) / 0.58)
                let close = follow(ball, angle: heading, back: 1.95, up: 1.32, offset: 0.04)
                pose = pose.blend(to: close, amount: zoom)
            }
        } else if start.putt && !reduced {
            let track = puttView(ball, heading: shot.angle)
            pose = initial.blend(to: track, amount: smooth(elapsed / 0.48))
        } else {
            // Keep the camera planted with Reduce Motion. Ease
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
        let endOffset = shot.result.rest.putt ? 0.19 : 0.095
        var orbit = follow(ball, angle: angle, back: back + (ball.distance(to: end.eye)-back)*after,
                           up: up + (end.eye.y-ball.y-up)*after, offset: offset + (endOffset - offset) * after)
        let yaw = pose.heading - heading
        orbit.heading += atan2(sin(yaw), cos(yaw)) * (1 - after)
        return orbit
    }
}
