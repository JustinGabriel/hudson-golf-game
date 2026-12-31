import Foundation

enum Difficulty: Int, Codable, CaseIterable {
    case easy, medium, hard

    var name: String { ["Easy", "Medium", "Hard"][rawValue] }
    var rivalName: String { ["Moss", "Pip", "Bolt"][rawValue] }
    var mascot: String { ["🐻", "🦊", "🤖"][rawValue] }
    var style: String {
        switch self {
        case .easy: return "Short, careful swings"
        case .medium: return "Big drives and bold shortcuts"
        case .hard: return "Reads the wind and green"
        }
    }

    // Each decision is local to the hole and turn. Closing the game, skipping
    // a flight or replaying a highlight cannot reroll the opponent's swing.
    func shot(from p: GolfPoint, hole: Hole, wind: Wind, strokes: Int, seed: UInt64) -> Shot {
        var noise = SwingNoise(seed: seed, hole: hole, strokes: strokes)
        let club = Club.recommended(at: p, hole: hole)
        let adjustment = p.putt ? 0.0 : 0.25
        let reach = Aim(adjustment: adjustment).fullRange(from: p, hole: hole, club: club)
        let recovery = strokes >= hole.par + 1 || (strokes > 0 && p.distance(to: hole.tee) < 0.01)

        // Use legal pull, aim and release inputs for both practice lines and
        // the real shot. Only the real swing gets the rival's execution errors.
        func swing(turn: Double, range: Double, needle: Double = 0) -> Shot {
            let aim = Aim(turn: max(-0.55, min(turn, 0.55)), adjustment: adjustment)
            let pull = max(Swing.cancelBelow, pow(unit(range / reach), 1 / (p.putt ? 1.65 : 1.15)))
            return Shot(start: p, aim: aim, pull: pull, needle: needle, hole: hole, wind: wind, club: club)
        }

        if p.putt {
            let read = Shot.greenRead(from: p, hole: hole)
            let tapIn = p.toCup < 0.75 || strokes >= hole.par + 3
            let power = tapIn ? 1 : 1 + noise.offset() * [0.44, 0.25, 0.12][rawValue]
            let turn = tapIn ? 0 : noise.offset() * [0.13, 0.065, 0.028][rawValue]
            return swing(turn: turn, range: read.range * power)
        }

        let strength = recovery ? 0.92 : [0.62, 0.91, 0.99][rawValue]
        let target = min(p.toCup, reach * strength)
        // Wind acts during flight. Estimate drift from carry and vary how much
        // each opponent compensates. Bolt reads most of it, Moss plays by eye.
        let windRead = recovery ? 1 : [0.05, 0.48, 0.92][rawValue]
        func line(distance: Double, side: Double = 0) -> (turn: Double, range: Double) {
            // On a layup follow the curve of the fairway. On a short approach
            // target the flag, including when playing back from beyond the cup.
            let z = distance >= p.toCup ? GolfPoint.pin.z : max(GolfPoint.pin.z, p.z - distance)
            let x = golf_axis(hole.code, z) + side
            let drift = distance * 0.015 * windRead
            let dx = x - p.x - wind.x * drift
            let forward = p.z - z + wind.z * drift
            let delta = atan2(dx, forward) - p.bearing
            return (atan2(sin(delta), cos(delta)), hypot(dx, forward))
        }

        var plan = line(distance: target)
        if self == .hard || recovery {
            // Compare landing and rollout on the actual terrain. A layup can
            // be worth an extra swing if the direct drive would find water.
            func cost(_ shot: Shot) -> Double {
                if shot.water { return .infinity }
                let rest = shot.result.rest
                let bunker = golf_surface(hole.code, rest) == GolfSand
                return rest.toCup + (bunker ? 24 : 0)
            }
            var best = cost(swing(turn: plan.turn, range: plan.range))
            if best > max(10, p.toCup - target + 5) {
                for (fraction, side) in [(1.0, -8.0), (1.0, 8.0), (0.78, 0.0), (0.55, 0.0)] {
                    let candidate = line(distance: target * fraction, side: side)
                    let score = cost(swing(turn: candidate.turn, range: candidate.range))
                    if score < best {
                        best = score
                        plan = candidate
                    }
                }
            }
        }

        let power = recovery ? 1 : 1 + noise.offset() * [0.27, 0.16, 0.08][rawValue]
        let needle = recovery ? 0 : noise.offset() * [0.87, 0.73, 0.51][rawValue]
        return swing(turn: plan.turn, range: plan.range * power, needle: needle)
    }
}

// A small, repeatable source of variation for opponent shots.
private struct SwingNoise {
    private var state: UInt64

    init(seed: UInt64, hole: Hole, strokes: Int) {
        state = seed ^ (UInt64(hole.code) << 32) ^ UInt64(strokes)
    }

    mutating func offset() -> Double {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        value ^= value >> 31
        return Double(value >> 11) / 4_503_599_627_370_496 - 1
    }
}
