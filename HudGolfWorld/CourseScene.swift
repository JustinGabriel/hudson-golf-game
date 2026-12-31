import MetalKit
import SceneKit
import simd
import SwiftUI
import UIKit

// Keep the scene alive when SwiftUI switches between input and playback.
struct CourseView: UIViewRepresentable {
    var start: GolfPoint
    var aim: Aim
    var hole: Hole
    var wind: Wind
    var club: Club
    var map: CourseMap?
    var pull: Double?
    var isRival: Bool
    var flight: Shot?
    var elapsed: Double
    var reduced: Bool

    func makeUIView(context: Context) -> BeachView { BeachView(beach: SCNScene(), hole: hole) }
    func updateUIView(_ view: BeachView, context: Context) {
        view.renderFrame(self)
    }
}

private extension GolfPoint {
    func vector(lift: Double = 0) -> SCNVector3 {
        SCNVector3(Float(x), Float(y + lift), Float(z))
    }
}

final class BeachView: SCNView {
    private let lens = SCNNode()
    private let ball = SCNNode(geometry: SCNSphere(radius: 1))
    private let shade = SCNNode(geometry: SCNCylinder(radius: 1, height: 0.002))
    private let stick = SCNNode()
    private let strike: Strike
    private let teeMarkers = SCNNode()
    private var guide: [SCNNode] = []
    private var streak: [SCNNode] = []
    private var lastGuide: [Double] = []

    private var line: [SCNNode] = []
    private var reducedMotion: Bool?

    init(beach: SCNScene, hole: Hole) {
        strike = Strike(scene: beach)
        super.init(frame: .zero, options: nil)
        let textures = CourseTextures(device: device)
        Island.populate(beach, textures: textures, hole: hole)
        scene = beach
        backgroundColor = .systemCyan
        isUserInteractionEnabled = false
        antialiasingMode = .multisampling2X
        preferredFramesPerSecond = 60
        let camera = SCNCamera()
        camera.projectionDirection = .vertical
        camera.fieldOfView = CGFloat(Rig.halfFOV * 360 / .pi)
        camera.zNear = 0.025
        camera.zFar = 1800
        lens.camera = camera
        for node in [lens, stick, ball, shade, teeMarkers] {
            beach.rootNode.addChildNode(node)
        }
        pointOfView = lens
        buildPin(in: beach)
        buildTee()
        teeMarkers.position = hole.tee.vector()
        line = puttSegments(in: beach)
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = textures.load(Self.golfSkin(), fallback: .white)
        material.specular.contents = UIColor(white: 0.4, alpha: 1)
        material.shininess = 0.55
        ball.geometry?.firstMaterial = material
        shade.geometry?.firstMaterial = Self.flat(UIColor(red: 0.04, green: 0.18, blue: 0.12, alpha: 1))
        guide = dots(count: 10, color: .white, scene: beach)
        streak = flightTrail(in: beach)
        isPlaying = true
    }

    required init?(coder: NSCoder) { fatalError("Created by CourseView") }

    private static func flat(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.isDoubleSided = true
        return material
    }

    // Staggered dimples, with a little dark inset above a bright rim.
    private static func golfSkin() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { image in
            let context = image.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 256))
            for row in 0..<16 {
                let count = max(4, Int(32 * sin((Double(row)+0.5) * .pi / 16)))
                let step = 512.0 / CGFloat(count)
                for i in 0..<count {
                    let x = (CGFloat(i) + (row.isMultiple(of: 2) ? 0.5 : 0.2)) * step
                    let rect = CGRect(x: x - step * 0.36, y: CGFloat(row * 16 + 2), width: step * 0.72, height: 11)
                    context.setFillColor(UIColor(red: 0.72, green: 0.79, blue: 0.86, alpha: 1).cgColor)
                    context.fillEllipse(in: rect)
                    context.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
                    context.fillEllipse(in: rect.insetBy(dx: 1, dy: 1).offsetBy(dx: 0, dy: 2))
                }
            }
        }
    }

    // Low, banded markers flank the tee. Hide them once the ball has
    // left so a recovery shot can never put them between ball and lens.
    private func buildTee() {
        for side: Float in [-1, 1] {
            let base = SCNNode()
            base.position = SCNVector3(side * 0.92, 0, -0.20)
            teeMarkers.addChildNode(base)
            let shadow = SCNNode(geometry: SCNCylinder(radius: 0.16, height: 0.003))
            shadow.position = SCNVector3(0.07, 0.003, -0.03)
            shadow.geometry?.firstMaterial = Self.flat(.black)
            shadow.opacity = 0.24
            base.addChildNode(shadow)
            for i in 0..<3 {
                let band = SCNCylinder(radius: 0.12, height: 0.065)
                let enamel = SCNMaterial()
                enamel.diffuse.contents = i == 1 ? UIColor.white : UIColor.systemRed
                band.firstMaterial = enamel
                let piece = SCNNode(geometry: band)
                piece.position.y = 0.0325 + Float(i) * 0.065
                base.addChildNode(piece)
            }
        }
    }

    private func buildPin(in beach: SCNScene) {
        let cup = SCNNode(geometry: SCNCylinder(radius: CGFloat(Rig.cupRadius), height: 0.006))
        cup.geometry?.firstMaterial = Self.flat(UIColor(white: 0.085, alpha: 1))
        cup.position = GolfPoint.pin.vector(lift: 0.005)
        beach.rootNode.addChildNode(cup)
        let rim = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(Rig.cupRadius), pipeRadius: 0.009))
        rim.geometry?.firstMaterial = Self.flat(.white)
        cup.addChildNode(rim)
        stick.position = GolfPoint.pin.vector()
        for i in 0..<5 {
            let section = SCNNode(geometry: SCNCylinder(radius: 0.035, height: 0.51))
            section.position.y = Float(i) * 0.5 + 0.25
            section.geometry?.firstMaterial = Self.flat(i.isMultiple(of: 2) ? .black : .white)
            stick.addChildNode(section)
        }
        let triangle = SCNGeometry(
            sources: [SCNGeometrySource(vertices: [SCNVector3(0, 2.52, 0), SCNVector3(1.21, 2.17, 0), SCNVector3(0, 1.84, 0)])],
            elements: [SCNGeometryElement(indices: [Int32(0), 1, 2], primitiveType: .triangles)]
        )
        triangle.firstMaterial = Self.flat(UIColor(red: 1, green: 0.18, blue: 0.1, alpha: 1))
        stick.addChildNode(SCNNode(geometry: triangle))
    }

    private func dots(count: Int, color: UIColor, scene: SCNScene) -> [SCNNode] {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 8
        sphere.firstMaterial = Self.flat(color)
        return (0..<count).map { _ in
            let node = SCNNode(geometry: sphere)
            scene.rootNode.addChildNode(node)
            node.isHidden = true
            return node
        }
    }

    // Join successive flight samples so a fast drive leaves one continuous,
    // tapered ribbon. The head of the trail sits just inside the moving ball.
    private func flightTrail(in scene: SCNScene) -> [SCNNode] {
        let segments = 18
        return (0..<segments).map { index in
            let tail = CGFloat(index) / CGFloat(segments)
            let tube = SCNCylinder(radius: 1, height: 1)
            tube.radialSegmentCount = 8
            let light = Self.flat(UIColor(red: 1, green: 1 - tail * 0.41, blue: 0.94 - tail * 0.8, alpha: 1))
            light.writesToDepthBuffer = false
            light.blendMode = .add
            tube.firstMaterial = light
            let node = SCNNode(geometry: tube)
            node.opacity = (1 - tail) * 0.88
            node.isHidden = true
            scene.rootNode.addChildNode(node)
            return node
        }
    }

    private func trail(for shot: Shot, at time: Double, hidden: Bool) {
        func sample(_ t: Double) -> SIMD3<Float> {
            let p = shot.position(t)
            return SIMD3(Float(p.x), Float(p.y + 0.11), Float(p.z))
        }
        var previous = sample(time)
        for (i, node) in streak.enumerated() {
            let t = time - 0.014 * Double(i + 1)
            node.isHidden = hidden || t < 0
            guard !node.isHidden else { continue }
            let point = sample(t)
            let vector = point - previous
            let length = simd_length(vector)
            guard length > 0.0001 else { node.isHidden = true; continue }
            let radius = Float(streak.count - i) * 0.0045
            node.simdPosition = (point + previous) / 2
            node.simdOrientation = simd_quatf(from: SIMD3(0,1,0), to: vector / length)
            node.simdScale = SIMD3(radius, length + 0.002, radius)
            previous = point
        }
    }

    // The core and its soft outer glow share the same segment transforms.
    private func puttSegments(in scene: SCNScene) -> [SCNNode] {
        let core = SCNCylinder(radius: 1, height: 1)
        core.radialSegmentCount = 8
        core.firstMaterial = Self.flat(.white)
        let bloom = SCNCylinder(radius: 3.6, height: 1)
        bloom.radialSegmentCount = 8
        let mint = Self.flat(UIColor(red: 0.05, green: 1, blue: 0.95, alpha: 1))
        mint.blendMode = .add
        mint.writesToDepthBuffer = false
        mint.transparency = 0.46
        bloom.firstMaterial = mint
        return (0..<36).map { _ in
            let piece = SCNNode(geometry: core)
            piece.addChildNode(SCNNode(geometry: bloom))
            piece.isHidden = true
            scene.rootNode.addChildNode(piece)
            return piece
        }
    }

    private func tracePutt(_ preview: Shot, hole: Hole) {
        let count = min(line.count, preview.points.count - 1)
        let radius = Float(min(0.018, 0.005 + preview.points[0].toCup * 0.0016))
        func sample(_ n: Int) -> SIMD3<Float> {
            let p = preview.points[n * (preview.points.count - 1) / count]
            let y = Float(golf_height(hole.code, p.x, p.z))
            return SIMD3(Float(p.x), y + radius * 1.55, Float(p.z))
        }
        for (i, piece) in line.enumerated() where i < count {
            let a = sample(i), b = sample(i + 1)
            let length = simd_length(b - a)
            guard length > 0.0001 else { continue }
            piece.simdPosition = (a + b) / 2
            piece.simdScale = SIMD3(radius, length + radius * 0.45, radius)
            piece.simdOrientation = simd_quatf(from: SIMD3(0,1,0), to: (b - a) / length)
            piece.isHidden = false
        }
    }

    private func hideGuide() {
        lastGuide.removeAll()
        guide.forEach { $0.isHidden = true }
        line.forEach { $0.isHidden = true }
    }

    private func updateGuide(_ state: CourseView, rig: Rig) {
        let p = state.start
        let key = [p.x, p.z, state.aim.turn, state.aim.adjustment, state.wind.heading,
                   Double(state.wind.mph), Double(state.club.rawValue), state.pull == nil ? 0.0 : 1.0]
        if key == lastGuide { return }
        hideGuide()
        lastGuide = key
        guard p.putt || state.pull == nil else { return }
        let preview = Shot(start: p, aim: state.aim, pull: 1, needle: 0,
                           hole: state.hole, wind: state.wind, guide: true, club: state.club)
        if p.putt {
            tracePutt(preview, hole: state.hole)
            return
        }
        // Sample only the beginning of the arc at address. The map uses a
        // ground projection of the full shot and never tracks pull strength.
        let end = min(preview.points.count - 1, max(1, Int(preview.result.landing) / 6))
        for (i, dot) in guide.enumerated() {
            let point = preview.points[(i+1) * end / guide.count]
            dot.position = point.vector(lift: 0.06)
            let size = Float(max(0.018, rig.eye.distance(to: point) * 0.004))
            dot.scale = SCNVector3(size,size,size)
            dot.opacity = 0.9
            dot.isHidden = false
        }
    }

    func renderFrame(_ state: CourseView) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        if reducedMotion != state.reduced {
            reducedMotion = state.reduced
            Island.setReducedMotion(state.reduced, in: scene)
        }
        let rig: Rig
        var p: GolfPoint
        var visible = true
        var sink = 0.0
        if let shot = state.flight {
            let time = max(0, state.elapsed)
            p = shot.position(time)
            rig = Rig.flight(shot, elapsed: time, reduced: state.reduced)
            if !lastGuide.isEmpty {
                hideGuide()
            }
            if shot.holed {
                let remaining = Double(shot.points.count - 1) - shot.simulationTime(time) * Double(GolfHz)
                sink = unit(1 - remaining / Double(GolfCaptureTicks))
            }
            visible = time <= shot.duration || (!shot.water && !shot.holed)
            if shot.water && time > shot.duration + 0.82 { p = shot.result.rest; visible = true }
            trail(for: shot, at: time, hidden: state.reduced || p.y < 0.33)
            let axis = SIMD3<Float>(-Float(cos(shot.angle)), 0, -Float(sin(shot.angle)))
            ball.simdOrientation = simd_quatf(angle: Float(shot.points[0].distance(to: p) * 10), axis: axis)
        } else if let map = state.map {
            rig = map.rig
            p = state.start
            visible = false
            if !lastGuide.isEmpty { hideGuide() }
            streak.forEach { $0.isHidden = true }
        } else {
            p = state.start
            rig = Rig.address(p, yaw: state.aim.turn * 0.7)
            streak.forEach { $0.isHidden = true }
            if p.toCup == 0 || state.isRival {
                visible = p.toCup != 0
                hideGuide()
            } else {
                updateGuide(state, rig: rig)
            }
        }
        strike.update(state, visible: visible)
        teeMarkers.isHidden = state.map != nil || p.distance(to: state.hole.tee) > 7
        lens.camera?.zNear = state.map == nil ? 0.025 : 8
        lens.position = rig.eye.vector()
        let yaw = simd_quatf(angle: -Float(rig.heading), axis: SIMD3(0, 1, 0))
        let tilt = simd_quatf(angle: -Float(rig.pitch), axis: SIMD3(1, 0, 0))
        lens.simdOrientation = yaw * tilt

        let radius = Float(rig.ballRadius(p, putting: state.start.putt || (state.flight == nil && p.putt)))
        ball.isHidden = !visible
        ball.scale = SCNVector3(radius, radius, radius)
        ball.position = p.vector(lift: Double(radius) * (1 - 2 * sink * sink))
        shade.isHidden = !visible || sink > 0
        shade.scale = SCNVector3(radius * 1.15, 1, radius)
        let ground = golf_height(state.hole.code, p.x, p.z)
        shade.position = SCNVector3(Float(p.x) + radius * 0.42, Float(ground) + 0.008, Float(p.z) - radius * 0.22)
        shade.opacity = CGFloat(0.48 / (1 + max(0, p.y - ground) * 0.4))
        stick.isHidden = state.map != nil || p.toCup < 2.3 || state.start.putt
        let scale = Float(max(1, rig.eye.toCup / 32))
        stick.scale = SCNVector3(scale,scale,scale)
        stick.eulerAngles.y = -Float(rig.heading)
    }
}
