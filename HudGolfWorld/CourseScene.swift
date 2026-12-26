import MetalKit
import SceneKit
import simd
import SwiftUI
import UIKit

// Keep the scene alive when SwiftUI switches between input and playback.
struct CourseView: UIViewRepresentable {
    var start: GolfPoint
    var aim: Aim
    var pull: Double
    var flight: Shot?
    var elapsed: Double
    var reduced: Bool

    func makeUIView(context: Context) -> BeachView { BeachView(beach: SCNScene()) }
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

    init(beach: SCNScene) {
        super.init(frame: .zero, options: nil)
        let textures = CourseTextures(device: device)
        Island.populate(beach, textures: textures)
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
        cup.position = GolfPoint.pin.vector()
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

    private func updateGuide(_ state: CourseView, rig: Rig) {
        let p = state.start
        let key = [p.x, p.z, state.aim.turn, state.aim.adjustment, state.pull]
        guard lastGuide != key else { return }
        lastGuide = key
        let preview = Shot(start: p, aim: state.aim, pull: state.pull, needle: 0)
        let finish = preview.points[preview.points.count - 1]
        let radius = max(0.12, min(1.65, p.distance(to: finish) * 0.025))
        marker.position = finish.vector(lift: 0.03)
        marker.scale = SCNVector3(Float(radius), Float(radius), Float(radius))
        marker.geometry?.firstMaterial?.diffuse.contents = preview.water ? UIColor.systemOrange : UIColor.white
        marker.isHidden = preview.holed
        // Space samples by travel rather than by time to avoid a cluster at rest.
        let length = p.distance(to: finish)
        let count = min(guide.count, max(3, Int(6 + sqrt(length) * 3)))
        var index = 0
        for (i, dot) in guide.enumerated() {
            dot.isHidden = i >= count
            guard i < count else { continue }
            let fraction = Double(i+1) / Double(count+1)
            let target = length * (p.putt ? fraction : pow(fraction, 1.45))
            while index < preview.points.count-1 && p.distance(to: preview.points[index]) < target {
                index += 1
            }
            let point = preview.points[index]
            dot.position = point.vector(lift: 0.035)
            let size = Float(max(0.009, rig.eye.distance(to: point) * 0.0033))
            dot.scale = SCNVector3(size, size, size)
            dot.opacity = 0.88
        }
    }

    func renderFrame(_ state: CourseView) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        let rig: Rig
        var p: GolfPoint
        var visible = true
        if let shot = state.flight {
            let time = state.elapsed
            p = shot.position(time)
            rig = Rig.flight(shot, elapsed: time, reduced: state.reduced)
            if !lastGuide.isEmpty {
                lastGuide.removeAll()
                guide.forEach { $0.isHidden = true }
                marker.isHidden = true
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
                marker.isHidden = true
                guide.forEach { $0.isHidden = true }
                lastGuide.removeAll()
            } else {
                updateGuide(state, rig: rig)
            }
        }
        teeMarkers.isHidden = p.distance(to: .tee) > 7
        lens.position = rig.eye.vector()
        let yaw = simd_quatf(angle: -Float(rig.heading), axis: SIMD3(0, 1, 0))
        let tilt = simd_quatf(angle: -Float(rig.pitch), axis: SIMD3(1, 0, 0))
        lens.simdOrientation = yaw * tilt

        let radius = Float(min(0.155, max(0.035, rig.eye.distance(to: p) * 0.027)))
        ball.isHidden = !visible
        ball.scale = SCNVector3(radius, radius, radius)
        ball.position = p.vector(lift: Double(radius))
        shade.isHidden = !visible
        shade.scale = SCNVector3(radius * 1.15, 1, radius)
        shade.position = SCNVector3(Float(p.x) + radius * 0.42, 0.008, Float(p.z) - radius * 0.22)
        shade.opacity = CGFloat(0.48 / (1 + p.y * 0.4))
        stick.isHidden = p.toCup < 2.3
        let scale = Float(max(1, rig.eye.toCup / 32))
        stick.scale = SCNVector3(scale,scale,scale)
        stick.eulerAngles.y = -Float(rig.heading)
    }
}
