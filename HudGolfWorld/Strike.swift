import SceneKit
import UIKit
import simd

// All transforms are sampled from shot time. Skipping, replaying, and changing
// the display frame rate never leave actions running on the next ball.
@MainActor
final class Strike {
    private typealias V = SIMD3<Float>
    private let clubRoot = SCNNode()
    private let pivot = SCNNode()
    private let head = SCNNode()
    private let face = SCNNode()
    private let ring = SCNNode()
    private var pieces: [SCNNode] = []
    private var fitted: Club?

    init(scene: SCNScene) {
        scene.rootNode.addChildNode(clubRoot)
        clubRoot.addChildNode(pivot)
        pivot.simdPosition = V(-0.96, 1.58, 0)
        pivot.addChildNode(head)
        head.simdPosition = V(0.96, -1.48, 0.21)
        head.addChildNode(face)
        let neck = head.simdPosition + V(-0.19,0.01,0)
        rod(from: neck, to: .zero, radius: 0.025, color: .lightGray)
        rod(from: neck, to: neck * 0.89, radius: 0.048, color: .darkGray)
        rod(from: neck * 0.28, to: neck * 0.20, radius: 0.04, color: .systemYellow)
        rod(from: neck * 0.20, to: .zero, radius: 0.046, color: .systemTeal)
        ring.geometry = SCNTorus(ringRadius: 1, pipeRadius: 0.021)
        ring.geometry?.firstMaterial = Self.paint(.white, bright: true)
        scene.rootNode.addChildNode(ring)
        ring.isHidden = true
        for _ in 0..<24 {
            let chip = SCNNode(geometry: SCNBox(width: 0.036, height: 0.11, length: 0.036, chamferRadius: 0))
            chip.geometry?.firstMaterial = Self.paint(.white, bright: true)
            scene.rootNode.addChildNode(chip)
            chip.isHidden = true
            pieces.append(chip)
        }
    }

    private static func paint(_ color: UIColor, bright: Bool = false) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = bright ? .constant : .blinn
        material.diffuse.contents = color
        if !bright { material.specular.contents = UIColor.white }
        return material
    }

    private func rod(from a: V, to b: V, radius: CGFloat, color: UIColor) {
        let rod = SCNCylinder(radius: radius, height: CGFloat(simd_length(b - a)))
        rod.radialSegmentCount = 10
        rod.firstMaterial = Self.paint(color)
        let node = SCNNode(geometry: rod)
        node.simdPosition = (a+b) / 2
        node.simdOrientation = simd_quatf(from: V(0,1,0), to: simd_normalize(b-a))
        pivot.addChildNode(node)
    }

    private func fit(_ club: Club) {
        guard fitted != club else { return }
        fitted = club
        let depth: CGFloat = club == .driver ? 0.32 : club == .putter ? 0.13 : 0.08
        let height: CGFloat = club == .putter ? 0.12 : 0.18
        head.geometry = SCNBox(width: 0.5, height: height, length: depth,
                               chamferRadius: club == .driver ? 0.075 : 0.028)
        head.geometry?.firstMaterial = Self.paint(club == .driver ? .systemIndigo : .lightGray)
        head.eulerAngles.x = club == .wedge ? 0.62 : club == .iron ? 0.32 : 0
        face.geometry = SCNBox(width: 0.34, height: 0.04, length: 0.012, chamferRadius: 0.006)
        face.geometry?.firstMaterial = Self.paint(club == .driver ? .systemYellow : .systemTeal, bright: true)
        face.position.z = Float(depth / 2)
    }

    func update(_ state: CourseView, visible: Bool) {
        let shot = state.flight
        let p = state.start
        let time = state.elapsed
        let club = shot?.club ?? state.club
        let power = Float(shot?.power ?? state.pull ?? 0)
        let putt = club == .putter
        let showClub = visible && state.map == nil && (shot == nil || time < 0.26)
        clubRoot.isHidden = !showClub
        if showClub {
            fit(club)
            let heading = shot?.angle ?? (p.bearing + state.aim.turn)
            let scale = Float(Rig.address(p).eye.distance(to: p) / 5.4)
            clubRoot.simdPosition = V(Float(p.x), Float(p.y), Float(p.z))
            clubRoot.simdScale = V(repeating: scale)
            clubRoot.eulerAngles.y = -Float(heading)
            let load: Float = putt ? 0.34 : club == .driver ? 1.42 : 1.07
            let backswing = load * (0.05 + power * 0.95)
            let phase = Float(unit(1 + time / Playback.windUp))
            let release = shot == nil ? 0 : phase * phase * phase
            let follow = shot == nil ? 0 : Float(unit(time / 0.26))
            pivot.eulerAngles.x = state.reduced ? 0 : -backswing * (1 - release) + load * (2 * follow - follow * follow)
            pivot.position.x = -0.96 - 0.29 * (1 - release)
            clubRoot.opacity = CGFloat(1 - follow)
        }
        guard let shot, time >= 0, !state.reduced else { clear(); return }
        let touchdown = Double(shot.result.landing) / Double(GolfHz)
        let landed = !putt && shot.simulationTime(time) >= touchdown
        let splash = shot.water && time >= shot.duration
        let origin = splash ? shot.points.last! : (landed ? shot.landing : p)
        let age = splash ? time - shot.duration : (landed ? (shot.simulationTime(time)-touchdown)/shot.speed : time)
        let duration = putt ? 0.24 : splash ? 0.72 : 0.44
        guard age < duration else { clear(); return }
        let sandy = golf_surface(state.hole.code, origin) == GolfSand
        let color: UIColor
        if splash {
            color = state.hole.world == .crater ? .systemOrange : .systemCyan
        } else if sandy {
            color = .systemYellow
        } else {
            color = landed ? .systemGreen : (shot.error == 0 ? .systemYellow : .white)
        }
        let t = Float(age / duration)
        let scale: Float = putt ? 0.32 : splash ? 1.45 : 1
        let center = V(Float(origin.x), Float(origin.y) + 0.035, Float(origin.z))
        ring.isHidden = false
        ring.simdPosition = center
        ring.simdScale = V(repeating: scale * (0.18 + 1.28 * sqrt(t)))
        ring.opacity = CGFloat(1 - t)
        ring.geometry?.firstMaterial?.diffuse.contents = color
        for (i, node) in pieces.enumerated() {
            let n = Float(i)
            let angle = n * 2.4
            let distance = (0.45 + 0.89 * abs(sin(n * 3.88))) * scale * t
            let height = 4 * t * (1 - t) * scale * (0.16 + 0.65 * abs(cos(n * 2)))
            node.isHidden = putt || (landed && !splash && i > 10)
            node.simdPosition = center + V(distance * sin(angle), height, distance * cos(angle))
            node.eulerAngles = SCNVector3(n + t * 6, angle, n - t * 4)
            node.simdScale = V(repeating: scale * (1.2 - t))
            node.geometry?.firstMaterial?.diffuse.contents = i.isMultiple(of: 3) ? UIColor.white : color
        }
    }

    private func clear() {
        guard !ring.isHidden else { return }
        ring.isHidden = true
        for node in pieces { node.isHidden = true }
    }
}
