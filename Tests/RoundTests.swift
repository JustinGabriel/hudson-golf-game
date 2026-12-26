import Foundation

@main
enum RoundTests {
    static func main() throws {
        precondition(Swing.error(needle: Swing.needle(elapsed: 0.71)) == 0)
        precondition(Swing.error(needle: Swing.needle(elapsed: 0)) == -1)
        precondition(Swing.error(needle: Swing.needle(elapsed: 1.42)) == 1)
        for height in [560.0, 750.0, 1024.0] {
            for start in [height * 0.56, height - 65] {
                precondition(Swing.pull(distance: height - start - 8, startY: start, height: height) == 1)
                precondition(Swing.pull(distance: 0, startY: start, height: height) < Swing.cancelBelow)
            }
        }
        let tee = GolfPoint.tee
        let aim = Aim()
        precondition(aim.moved(horizontal: 1, vertical: -1) == Aim(turn: 0.4, adjustment: 0.4))
        precondition(aim.moved(horizontal: -0.01, vertical: 0.018) == aim)
        for pull in [0.59, 0.69, 0.77] {
            precondition(Swing.distance(from: tee, aim: aim, pull: pull) == 87)
        }
        let drive = Shot(start: tee, aim: aim, pull: 0.68, needle: 0.15)
        var round = Round()
        round.record(drive)
        precondition(round.ball.putt && round.strokes == 1 && !round.finished)
        precondition(abs(round.ball.toCup - 3) < 0.02)
        let recovered = try JSONDecoder().decode(Round.self, from: JSONEncoder().encode(round))
        precondition(recovered.strokes == 1 && recovered.ball.toCup == round.ball.toCup)
        let putt = Shot(start: recovered.ball, aim: aim, pull: 0.61, needle: 0)
        round.record(putt)
        round.record(putt)
        precondition(round.title == "Birdie!" && round.finished && round.best == 2 && round.strokes == 2)
        round.restart()
        precondition(round.strokes == 0 && !round.finished && round.best == 2)
        let ace = Shot(start: tee, aim: Aim(adjustment: 3/87), pull: 0.67, needle: 0)
        round.record(ace)
        precondition(round.title == "Hole in one!" && round.best == 1 && round.finished)
        round.restart()
        let splash = Shot(start: tee, aim: Aim(turn: 0.4), pull: 1, needle: 1)
        round.record(splash)
        precondition(splash.water && round.strokes == 2 && round.ball.toCup == 90 && round.best == 1)
        // Read position at different display cadences. Never integrate physics in a display callback.
        for hz in [30, 60, 120] {
            for shot in [drive, putt, ace, splash] {
                var hits = 0
                for frame in 0...Int(shot.duration * Double(hz)) {
                    let t = Double(frame) / Double(hz)
                    if frame % (hz / 30) == 0 {
                        let sample = shot.points[frame * Int(GolfHz) * Int(shot.speed * 2) / (hz * 2)]
                        let observed = shot.position(t)
                        precondition(observed.distance(to: sample) < 1e-6 && abs(sample.y - observed.y) < 1e-6)
                        hits += 1
                    }
                }
                precondition(hits > 1)
                precondition(shot.position(shot.endTime).distance(to: shot.points.last!) < 1e-8)
            }
        }
        print("Round passed: timing, power, aim, resume, birdie, ace, water and restart")
        var frames = 0
        for start in [tee, recovered.ball, GolfPoint(x: 0, y: 0, z: -77),
                      GolfPoint(x: 8, y: 0, z: -106), GolfPoint(x: -26, y: 0, z: -78)] {
            for turn in [-0.4, 0.0, 0.4] {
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
