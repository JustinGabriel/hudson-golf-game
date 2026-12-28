import Foundation

@main
enum RoundTests {
    static func main() throws {
        controls()
        try selectionAndRecovery()
        try playTour()
        try sampling()
        greenGuides()
        camera()
    }

    static func controls() {
        var low = Swing(at: 0)
        var high = Swing(at: 0)
        low.update(0.3, at: 0)
        high.update(1, at: 0)
        precondition(Swing.error(needle: low.needle(at: 0)) == -1)
        precondition(Swing.error(needle: high.needle(at: 0.5/1.45)) == 0)
        precondition(Swing.error(needle: high.needle(at: 1/1.45)) == 1)
        let before = low.needle(at: 0.22)
        precondition(high.needle(at: 0.22) > before)
        low.update(0.9, at: 0.22)
        precondition(abs(low.needle(at: 0.22) - before) < 1e-12)
        for height in [560.0, 750.0, 1024.0] {
            for start in [height * 0.56, height - 65] {
                precondition(Swing.pull(distance: height - start - 8, startY: start, height: height) == 1)
                precondition(Swing.pull(distance: 0, startY: start, height: height) < Swing.cancelBelow)
            }
        }
        let aim = Aim()
        precondition(aim.moved(horizontal: 1, vertical: -1) == Aim(turn: 0.55, adjustment: 0.25))
        precondition(aim.moved(horizontal: -0.005, vertical: 0.01) == aim)
        let lengths = [0.59, 0.69, 0.77].map {
            Shot(start: .tee, aim: aim, pull: $0, needle: 0).result.rest.toCup
        }
        precondition(lengths[0] > lengths[1] && lengths[1] > lengths[2])
        precondition(yards(0.9144) == "1.0 yd" && yards(90) == "98 yd")
        print("Controls passed: continuous needle, power, aim, cancellation and yards")
    }

    static func selectionAndRecovery() throws {
        let key = "menu-test-\(UUID())"
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        var tour = Tour.restore(defaults)
        precondition(!tour.canResume && tour.canPlay(.beach))
        for length in Round.lengths {
            precondition(tour.start(.beach, length: length))
            tour.record(drive(87))
            let ball = tour.round.ball, wind = tour.round.wind
            for world in World.allCases.dropFirst() {
                precondition(!tour.canPlay(world))
                precondition(!tour.start(world, length: length))
            }
            precondition(!tour.start(.beach, length: 0))
            tour.save(defaults)
            tour = Tour.restore(defaults)
            precondition(tour.round.world == .beach && tour.round.length == length)
            precondition(tour.canResume && tour.round.ball.distance(to: ball) == 0)
            precondition(tour.round.strokes == 1 && tour.round.wind == wind)
        }

        // Bad indices previously reached World.holes[index] on the scorecard.
        let data = try JSONEncoder().encode(tour)
        var saved = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var round = saved["round"] as! [String: Any]
        saved["unlocked"] = 0
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: "tour.v1")
        let corrected = Tour.restore(defaults)
        precondition(corrected.canPlay(.beach) && corrected.canResume)
        saved["unlocked"] = 2
        saved["records"] = ["0-3": 13]
        for finished in [true, false] {
            round["finished"] = finished
            round["scores"] = finished ? [] : Array(repeating: 4, count: 9)
            saved["round"] = round
            defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: "tour.v1")
            var recovered = Tour.restore(defaults)
            precondition(!recovered.canResume && recovered.best(.beach, 3) == 13)
            precondition(recovered.start(.forest, length: 6))
            precondition(!recovered.start(.crater, length: 6))
            precondition(recovered.round.hole.name == "River Bend")
        }
        print("Selection passed: fresh profile, locked worlds, save protection and recovery")
    }

    // Aim at the next fairway bend, then use the green read for putts.
    static func playShot(_ round: Round, wind: Wind) -> Shot {
        let p = round.ball, hole = round.hole
        let reach = Aim().fullRange(from: p, hole: hole)
        var turn = 0.0, target = p.toCup
        if p.putt {
            target = Shot.greenRead(from: p, hole: hole).range
        } else if p.toCup > reach {
            let z = max(-90, p.z - reach * 0.93)
            let x = golf_axis(hole.code, z)
            let delta = atan2(x - p.x, p.z - z) - p.bearing
            turn = min(0.55, max(-0.55, atan2(sin(delta), cos(delta))))
            target = hypot(p.x-x, p.z-z)
        }
        let pull = min(1, max(Swing.cancelBelow, pow(target / reach, 1 / (p.putt ? 1.65 : 1.15))))
        return Shot(start: p, aim: Aim(turn: turn), pull: pull, needle: 0, hole: hole, wind: wind)
    }

    static func playTour() throws {
        let key = "test-\(UUID())"
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set(Data(#"{"x":1,"z":-2,"best":2,"strokes":1,"finished":false}"#.utf8), forKey: "calmBeach.v1")
        let old = Tour.restore(defaults)
        precondition(old.canResume && old.round.ball.z == -2 && old.beachBest == 2)
        var tour = Tour()
        tour.start(.forest, length: 3)
        tour.start(.beach, length: 4)
        precondition(!tour.started)
        var codes = Set<Int32>()
        for world in World.allCases {
            precondition(tour.unlocked == world.rawValue + 1)
            precondition(tour.canPlay(world))
            for length in [3, 6, 9] {
                tour.start(world, length: length)
                precondition(tour.canResume && tour.round.world == world && tour.round.length == length)
                var pars = [Int]()
                for i in 0..<length {
                    let round = tour.round, hole = round.hole
                    codes.insert(hole.code)
                    precondition(hole.index == i && round.strokes == 0 && round.ball.distance(to: hole.tee) == 0)
                    pars.append(hole.par)
                    if pars.count == 3 {
                        precondition(pars.sorted() == [3, 4, 5])
                        pars = []
                    }
                    precondition((1...(4+world.rawValue*2)).contains(round.wind.mph))
                    precondition((0..<(2 * Double.pi)).contains(round.wind.heading))
                    let wind = Wind(mph: 4 + world.rawValue * 2, heading: Double(i * 3 + length) * 1.23)
                    while !tour.round.finished {
                        let shot = playShot(tour.round, wind: wind)
                        precondition(!shot.water && tour.round.strokes < 9, "Unreachable \(hole) \(tour.round.ball)")
                        tour.record(shot)
                        tour.save(defaults)
                        tour = Tour.restore(defaults)
                        precondition(round.wind == tour.round.wind)
                    }
                    precondition(tour.round.scores.count == i + 1 && tour.round.hole == hole)
                    precondition(tour.round.complete == (i == length-1))
                    tour.advance()
                }
                precondition(!tour.canResume && tour.unlocked == min(4, world.rawValue + 2))
                if let next = tour.next { precondition(tour.canPlay(next)) }
                precondition(tour.best(world, length) == tour.round.total)
            }
        }
        precondition(codes.count == 36 && tour.records.count == 12)
        print("Tour passed: 36 layouts, 12 rounds, fixed unlocks, local saves and best scores")
    }

    static func drive(_ range: Double, _ wind: Wind = .calm) -> Shot {
        let pull = pow(range / Aim().fullRange(from: .tee, hole: Hole()), 1/1.15)
        return Shot(start: .tee, aim: Aim(), pull: pull, needle: 0.15, wind: wind)
    }

    static func sampling() throws {
        let drive = drive(87)
        var round = Round()
        round.record(drive)
        precondition(round.ball.putt && round.strokes == 1 && !round.finished)
        precondition(abs(round.ball.toCup - 3) < 0.1)
        let recovered = try JSONDecoder().decode(Round.self, from: JSONEncoder().encode(round))
        precondition(recovered.strokes == 1 && recovered.ball.toCup == round.ball.toCup)
        let putt = playShot(recovered, wind: recovered.wind)
        round.record(putt)
        round.record(putt)
        precondition(round.title == "Birdie!" && round.finished && round.strokes == 2)
        let ace = Self.drive(91)
        var perfect = Round()
        perfect.record(ace)
        precondition(perfect.title == "Hole in one!" && perfect.finished)
        let splash = Shot(start: .tee, aim: Aim(turn: 0.4), pull: 1, needle: 1)
        var hazard = Round()
        let wind = hazard.wind
        hazard.record(splash)
        precondition(splash.water && hazard.strokes == 2 && hazard.ball.toCup == 90 && !splash.highlight)
        hazard.restart()
        precondition(hazard.strokes == 0 && !hazard.finished && wind == hazard.wind)
        let lip = Self.drive(92)
        let miss = Self.drive(90)
        precondition(lip.lipOut && !miss.holed && !miss.lipOut && putt.slowWindow == nil)
        precondition(drive.highlight && drive.slowWindow == nil && putt.highlight)
        for shot in [ace, lip, miss] {
            let t = shot.slowWindow!.lowerBound / shot.speed
            precondition(shot.highlight)
            precondition(abs(shot.simulationTime(t + 0.1) - shot.simulationTime(t) - 0.03) < 1e-8)
        }
        let left = Self.drive(87, Wind(mph: 8, heading: -.pi/2))
        let right = Self.drive(87, Wind(mph: 8, heading: .pi/2))
        precondition(left.landing.x < -1 && right.landing.x > 1)
        precondition(left.result.rest.x < -3 && right.result.rest.x > 3)
        let puttCalm = playShot(recovered, wind: .calm)
        precondition(puttCalm.points.count == putt.points.count && puttCalm.result.rest.distance(to: putt.result.rest) == 0)
        for shot in [drive, putt, ace, splash, lip, miss] {
            let end = Double(shot.points.count-1)/Double(GolfHz)
            precondition(abs(shot.simulationTime(shot.duration) - end) < 1e-8)
            precondition(shot.position(shot.endTime).distance(to: shot.points.last!) < 1e-8)
            for frame in 0...Int(shot.duration*30) {
                let p = shot.position(Double(frame)/30)
                for hz in [60,120] {
                    let time = Double(frame * (hz / 30)) / Double(hz)
                    let observed = shot.position(time)
                    precondition(observed.distance(to: p) < 1e-8 && abs(observed.y-p.y) < 1e-8)
                }
            }
        }
        print("Shots passed: wind, birdie, ace, water, restart, lip-out, near miss and replay timing")
    }

    static func greenGuides() {
        var samples = 0
        for code in 0..<36 {
            let hole = Hole(world: World(rawValue: code % 4)!, index: code / 4)
            for direction in 0..<12 {
                let angle = Double(direction) * .pi / 6
                for r in [0.2, 1, 3, 5, 7, 9, 11, 12.9] {
                    let x = r * sin(angle), z = -90 + r * cos(angle)
                    let p = GolfPoint(x: x, y: golf_height(hole.code, x, z), z: z)
                    let line = Shot(start: p, aim: Aim(), pull: 1, needle: 0, hole: hole, guide: true)
                    precondition(line.holed && line.slowWindow == nil)
                    for point in line.points.dropLast(Int(GolfCaptureTicks)) {
                        precondition(abs(point.y - golf_height(hole.code, point.x, point.z)) < 1e-6)
                    }
                    samples += 1
                }
            }
        }
        print("Green guides passed: \(samples) lies across all 36 greens")
    }

    static func camera() {
        let tee = GolfPoint.tee
        let green = drive(87).result.rest
        for shot in [drive(90), drive(91), drive(92)] {
            checkView(.aerial(shot.landing, heading: 0), shot.landing, reduced: false)
            for tick in 0...Int(shot.endTime * 60) {
                let seconds = Double(tick) / 60
                checkView(.flight(shot, elapsed: seconds, reduced: false), shot.position(seconds), reduced: false)
            }
        }
        var frames = 0
        for start in [tee, green, GolfPoint(x: 0, y: 0, z: -77),
                      GolfPoint(x: 8, y: 0, z: -106), GolfPoint(x: -26, y: 0, z: -78)] {
            for turn in [-0.55, 0.0, 0.55] {
                for pull in [0.12, 0.52, 0.68, 1] {
                    for timing in [-1.0, 0, 1] {
                        let shot = Shot(start: start, aim: Aim(turn: turn), pull: pull, needle: timing)
                        for reduced in [false, true] {
                            for tick in 0...Int((shot.water ? shot.duration : shot.endTime) * 60) {
                                let time = Double(tick) / 60
                                let p = shot.position(time)
                                let rig = Rig.flight(shot, elapsed: time, reduced: reduced)
                                checkView(rig, p, reduced: reduced)
                                frames += 1
                            }
                        }
                    }
                }
            }
        }
        print("Camera passed: \(frames) frames across fairway, green, sand and Reduce Motion")
    }

    // Project the ball into the camera frustum. A narrow portrait phone
    // constrains horizontal visibility more than landscape or iPad.
    static func checkView(_ rig: Rig, _ p: GolfPoint, reduced: Bool) {
        let x = p.x - rig.eye.x
        let y = p.y - rig.eye.y
        let z = p.z - rig.eye.z
        let side = x*cos(rig.heading) + z*sin(rig.heading)
        let forward = x*sin(rig.heading) - z*cos(rig.heading)
        let up = forward*sin(rig.pitch) + y*cos(rig.pitch)
        let depth = forward*cos(rig.pitch) - y*sin(rig.pitch)
        let halfHeight = depth * tan(28 * Double.pi / 180)
        precondition(rig.eye.y > 0 && depth > 0.025 && abs(side) < halfHeight * 0.45 && abs(up) < halfHeight,
                     "Lost ball in view (\(side/halfHeight), \(up/halfHeight)), reduced=\(reduced) position \(p)")
    }
}
