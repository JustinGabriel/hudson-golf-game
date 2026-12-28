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
    var aiming: Bool
    var pulling: Bool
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
    private let marker = SCNNode()
    private let teeMarkers = SCNNode()
    private var guide: [SCNNode] = []
    private var streak: [SCNNode] = []
    private var lastGuide: [Double] = []

    private var line: [SCNNode] = []
    private var landing = GolfPoint.tee

    init(beach: SCNScene, hole: Hole) {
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
        camera.fieldOfView = 56
        camera.zNear = 0.025
        camera.zFar = 750
        lens.camera = camera
        for node in [lens, stick, ball, shade, marker, teeMarkers] {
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
        marker.geometry = SCNTorus(ringRadius: 1, pipeRadius: 0.07)
        marker.geometry?.firstMaterial = Self.flat(.white)
        guide = dots(count: 36, color: .white, scene: beach)
        streak = dots(count: 18, color: UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 1), scene: beach)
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
        let cup = SCNNode(geometry: SCNCylinder(radius: 0.16, height: 0.006))
        cup.geometry?.firstMaterial = Self.flat(UIColor(white: 0.085, alpha: 1))
        cup.position = GolfPoint.pin.vector(lift: 0.005)
        beach.rootNode.addChildNode(cup)
        let rim = SCNNode(geometry: SCNTorus(ringRadius: 0.16, pipeRadius: 0.012))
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
        marker.isHidden = true
    }

    private func updateGuide(_ state: CourseView, rig: inout Rig) {
        let p = state.start
        let key = [p.x, p.z, state.aim.turn, state.aim.adjustment, state.wind.heading,
                   Double(state.wind.mph), state.aiming ? 1.0 : 0.0, state.pulling ? 1.0 : 0.0]
        if key == lastGuide {
            if state.aiming { rig = .aerial(landing, heading: p.bearing) }
            return
        }
        hideGuide()
        lastGuide = key
        guard p.putt || !state.pulling else { return }
        let preview = Shot(start: p, aim: state.aim, pull: 1, needle: 0,
                           hole: state.hole, wind: state.wind, guide: true)
        if p.putt {
            tracePutt(preview, hole: state.hole)
            return
        }
        landing = preview.landing
        landing.y = golf_height(state.hole.code, landing.x, landing.z)
        if state.aiming {
            rig = .aerial(landing, heading: p.bearing)
            marker.position = landing.vector(lift: 0.09)
            marker.scale = SCNVector3(1.45, 1.45, 1.45)
            marker.geometry?.firstMaterial?.diffuse.contents = preview.water ? UIColor.systemOrange : UIColor.white
            marker.isHidden = false
        }
        // Show only the launch direction at address. Overhead dots trace
        // the approach to first contact and the run-out of the reference shot.
        let end = state.aiming ? preview.points.count - 1 : max(1, Int(preview.result.landing) / 6)
        let count = state.aiming ? guide.count : 10
        for (i, dot) in guide.prefix(count).enumerated() {
            let point = preview.points[(i+1) * end / count]
            dot.position = point.vector(lift: 0.06)
            let size = state.aiming ? Float(i == count-1 ? 0.44 : 0.18)
                                    : Float(max(0.018, rig.eye.distance(to: point) * 0.004))
            dot.scale = SCNVector3(size,size,size)
            dot.opacity = 0.9
            dot.isHidden = false
        }
    }

    func renderFrame(_ state: CourseView) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        var rig: Rig
        var p: GolfPoint
        var visible = true
        var sink = 0.0
        if let shot = state.flight {
            let time = state.elapsed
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
            for (i, dot) in streak.enumerated() {
                let t = time - 0.012 * Double(i+1)
                dot.isHidden = state.reduced || p.y < 0.33 || t < 0
                if !dot.isHidden {
                    let size = Float(streak.count - i) * 0.0045
                    dot.position = shot.position(t).vector(lift: 0.12)
                    dot.scale = SCNVector3(size, size, size)
                    dot.opacity = CGFloat(streak.count-i) / CGFloat(streak.count) * 0.85
                }
            }
            let axis = SIMD3<Float>(-Float(cos(shot.angle)), 0, -Float(sin(shot.angle)))
            ball.simdOrientation = simd_quatf(angle: Float(shot.points[0].distance(to: p) * 10), axis: axis)
        } else {
            p = state.start
            rig = Rig.address(p, yaw: state.aim.turn * 0.7)
            streak.forEach { $0.isHidden = true }
            if p.toCup == 0 {
                visible = false
                hideGuide()
            } else {
                updateGuide(state, rig: &rig)
            }
        }
        teeMarkers.isHidden = p.distance(to: state.hole.tee) > 7
        lens.position = rig.eye.vector()
        let yaw = simd_quatf(angle: -Float(rig.heading), axis: SIMD3(0, 1, 0))
        let tilt = simd_quatf(angle: -Float(rig.pitch), axis: SIMD3(1, 0, 0))
        lens.simdOrientation = yaw * tilt

        let radius = Float(min(0.155, max(0.035, rig.eye.distance(to: p) * 0.027)))
        ball.isHidden = !visible
        ball.scale = SCNVector3(radius, radius, radius)
        ball.position = p.vector(lift: Double(radius) * (1 - 2 * sink * sink))
        shade.isHidden = !visible || sink > 0
        shade.scale = SCNVector3(radius * 1.15, 1, radius)
        let ground = golf_height(state.hole.code, p.x, p.z)
        shade.position = SCNVector3(Float(p.x) + radius * 0.42, Float(ground) + 0.008, Float(p.z) - radius * 0.22)
        shade.opacity = CGFloat(0.48 / (1 + max(0, p.y - ground) * 0.4))
        stick.isHidden = p.toCup < 2.3 || state.start.putt
        let scale = Float(max(1, rig.eye.toCup / 32))
        stick.scale = SCNVector3(scale,scale,scale)
        stick.eulerAngles.y = -Float(rig.heading)
    }
}
