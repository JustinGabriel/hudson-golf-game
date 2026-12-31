import Foundation

enum RivalTests {
    static func run() {
        checkTurnsAndRecovery()
        for length in Round.lengths { checkMatch(length: length) }

        let levels = Difficulty.allCases
        precondition(levels == [.easy, .medium, .hard])
        precondition(Set(levels.map(\.rivalName)).count == levels.count)

        var totals = [Int]()
        for level in levels {
            var total = 0
            var varied = false
            for world in World.allCases {
                for i in world.holes.indices {
                    let hole = Hole(world: world, index: i)
                    let wind = Wind(mph: 4 + world.rawValue * 2, heading: Double(hole.code) * 2.4)
                    let seed: UInt64 = 0x1234_ABCD
                    var ball = hole.tee
                    var strokes = 0
                    while true {
                        let shot = level.shot(from: ball, hole: hole, wind: wind, strokes: strokes, seed: seed)
                        precondition(shot.club.available(at: ball, hole: hole))
                        precondition((Swing.cancelBelow...1).contains(shot.power))
                        precondition(shot.points.first!.distance(to: ball) < 1e-8)
                        precondition(shot.result.rest.toCup.isFinite)
                        if strokes == 0 {
                            if !varied {
                                let other = level.shot(from: ball, hole: hole, wind: wind, strokes: 0, seed: seed + 11)
                                varied = shot.error != other.error || shot.power != other.power
                            }
                            precondition(shot.club == (hole.par == 3 ? .iron : .driver))
                            let resumed = level.shot(from: ball, hole: hole, wind: wind, strokes: 0, seed: seed)
                            precondition(shot.angle == resumed.angle && shot.power == resumed.power)
                            precondition(shot.error == resumed.error && shot.result.rest.distance(to: resumed.result.rest) == 0)
                        }
                        strokes += shot.water ? 2 : 1
                        precondition(strokes <= 12, "Stalled \(level) on \(hole) at \(ball)")
                        ball = shot.result.rest
                        if shot.holed { break }
                    }
                    precondition(ball.toCup == 0)
                    total += strokes
                    // Recover even after a late penalty or a tricky greenside lie.
                    let trap = golf_hazard(hole.code, 0)
                    let lie = GolfPoint(x: trap.x, y: 0, z: trap.z)
                    let out = level.shot(from: lie, hole: hole, wind: wind, strokes: 7, seed: seed)
                    precondition(out.club == .wedge && !out.water && out.result.rest.toCup < lie.toCup)
                }
            }
            precondition(varied)
            totals.append(total)
        }
        precondition(totals[0] > totals[1] && totals[1] > totals[2])
        print("Rivals passed: 36 holes per difficulty, seeded replays, easy/medium/hard scores \(totals)")
    }

    private static func checkTurnsAndRecovery() {
        var round = Round(difficulty: .medium)
        let hole = round.hole
        let wind = round.wind
        let seed = round.opponent!.seed
        // Play a fixed ace and a two-shot finish in both orders. A finished
        // player never gets a redundant turn while the other is putting out.
        func drive(_ distance: Double) -> Shot {
            let limit = Aim().fullRange(from: hole.tee, hole: hole)
            return Shot(start: hole.tee, aim: Aim(), pull: pow(distance / limit, 1 / 1.15), needle: 0)
        }
        let ace = drive(91)
        let approach = drive(87)
        let putt = Shot(start: approach.result.rest, aim: Aim(), pull: 1, needle: 0, guide: true)
        precondition(ace.holed && !approach.holed && putt.holed)
        round.record(approach)
        precondition(round.computerTurn && round.activeBall.distance(to: hole.tee) == 0)
        round.record(ace)
        precondition(round.opponent!.finished && !round.holeComplete && round.computerShot() == nil)
        precondition(round.isPlayableSave && round.activeBall.distance(to: approach.result.rest) == 0)
        round.restart()
        precondition(round.strokes == 0 && round.opponent!.strokes == 0 && !round.computerTurn)
        precondition(round.ball.distance(to: hole.tee) == 0 && round.opponent!.ball(on: hole).distance(to: hole.tee) == 0)
        precondition(round.opponent!.scores.isEmpty && round.wind == wind && round.opponent!.seed == seed)

        var other = round
        round.record(approach)
        round.record(ace)
        round.record(putt)
        precondition(round.holeComplete && round.scores == [2] && round.opponent!.scores == [1])
        other.record(ace)
        other.record(approach)
        precondition(other.finished && other.computerTurn && !other.holeComplete && other.isPlayableSave)
        precondition(other.activeBall.distance(to: approach.result.rest) == 0)
        other.record(putt)
        other.record(putt)
        precondition(other.holeComplete && other.scores == [1] && other.opponent!.scores == [2])
        other.advance()
        other.record(Shot(start: other.ball, aim: Aim(), pull: 0.3, needle: 0, hole: other.hole, wind: other.wind))
        other.restart()
        precondition(other.hole.index == 1 && other.scores == [1] && other.opponent!.scores == [2])
        precondition(!other.computerTurn && other.isPlayableSave)

        // A pre-hazard save can now have a ball resting inside a new pond.
        let pond = golf_hazard(hole.code, 2)
        var old = Round()
        old.resumeBeach(x: pond.x, z: pond.z, strokes: 2)
        precondition(!old.isPlayableSave)
        old.recoverLie()
        precondition(old.isPlayableSave && old.strokes == 2 && old.ball.z == pond.z)
    }

    private static func checkMatch(length: Int) {
        let key = "rival-test-\(UUID())"
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        let level: Difficulty = length == 3 ? .easy : length == 6 ? .medium : .hard
        var tour = Tour()
        precondition(tour.start(.beach, length: length, difficulty: level))
        let seed = tour.round.opponent!.seed
        // Mirror the CPU with identical swings. Both sides should always draw,
        // including after suspending between the two shots of every turn.
        for i in 0..<length {
            let hole = tour.round.hole
            let wind = tour.round.wind
            precondition(hole.index == i && tour.round.strokes == 0 && !tour.round.computerTurn)
            while !tour.round.holeComplete {
                let player = level.shot(from: tour.round.activeBall, hole: hole, wind: wind,
                                        strokes: tour.round.strokes, seed: seed)
                tour.record(player)
                precondition(tour.round.computerTurn && tour.canResume && !tour.round.holeComplete)
                precondition(!tour.canPlay(.forest) && tour.best(.beach, length) == nil)
                tour.advance()
                tour.save(defaults)
                tour = Tour.restore(defaults)
                precondition(tour.round.computerTurn && tour.round.hole == hole && tour.round.wind == wind)
                let reply = tour.round.computerShot()!
                precondition(reply.power == player.power && reply.angle == player.angle && reply.error == player.error)
                tour.record(reply)
                precondition(tour.round.isPlayableSave && !tour.round.computerTurn)
                precondition(tour.round.strokes == tour.round.opponent!.strokes && tour.round.strokes <= 12)
                precondition(tour.round.scores == tour.round.opponent!.scores)
            }
            precondition(tour.round.complete == (i == length - 1))
            tour.advance()
        }
        tour.save(defaults)
        let saved = Tour.restore(defaults)
        precondition(saved.round.complete && !saved.canResume && saved.canPlay(.forest))
        precondition(saved.round.total == saved.round.opponent!.total && saved.round.scores.count == length)
        precondition(saved.best(.beach, length) == saved.round.total)
    }
}
