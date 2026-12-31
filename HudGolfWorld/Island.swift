import MetalKit
import SceneKit
import UIKit
import simd

// SceneKit can abort while inferring a Metal pixel format from a UIImage.
// Upload the course images on the view's own device before the first draw.
// A failed upload should cost only the texture, never the whole course.
@MainActor
struct CourseTextures {
    private let loader: MTKTextureLoader?

    init(device: MTLDevice?) {
        loader = device.map { MTKTextureLoader(device: $0) }
    }

    func load(_ image: UIImage, fallback: UIColor) -> Any {
        guard let loader, let bitmap = image.cgImage else { return fallback }
        do {
            return try loader.newTexture(cgImage: bitmap, options: [.SRGB: true, .generateMipmaps: true])
        } catch {
            #if DEBUG
            print("Course texture upload failed:", error)
            #endif
            return fallback
        }
    }
}

/// Shared terrain and original scenery, centered between the tee and flag.
@MainActor
enum Island {
    private typealias V = SIMD3<Float>
    private static let up = V(0, 1, 0)
    private static let sun = V(-0.7, 1, 0.4)

    static func populate(_ scene: SCNScene, textures: CourseTextures, hole: Hole) {
        let root = scene.rootNode
        let centerZ = Float((hole.tee.z - 90) / 2)
        let skyColors: [Int]
        switch hole.world {
        case .beach: skyColors = [0x2166C7, 0x3FBAFF, 0xC1F0FA, 0xFFFFFF]
        case .forest: skyColors = [0x0A7693, 0x39C6CF, 0xECFFD4, 0xE8FFFD]
        case .crater: skyColors = [0x371F64, 0xC5596A, 0xFFBD59, 0xFF9968]
        case .village: skyColors = [0x16194C, 0x3D56A3, 0xFFE1CA, 0xB2C7FA]
        }
        let sky = SCNSphere(radius: 445)
        let skyMaterial = SCNMaterial()
        skyMaterial.lightingModel = .constant
        skyMaterial.cullMode = .front
        skyMaterial.diffuse.contents = textures.load(skyTexture(skyColors), fallback: color(skyColors[1]))
        sky.firstMaterial = skyMaterial
        let dome = SCNNode(geometry: sky)
        dome.position = SCNVector3(0, 0, centerZ)
        root.addChildNode(dome)

        let daylight = SCNNode()
        let key = SCNLight()
        key.type = .directional
        key.intensity = 860
        key.color = color(0xFFF3DF)
        daylight.light = key
        daylight.simdPosition = sun
        daylight.simdLook(at: .zero)
        root.addChildNode(daylight)

        let fill = SCNNode()
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 545
        ambient.color = color(0xD1EDFF)
        fill.light = ambient
        root.addChildNode(fill)

        var shore = Mesh()
        landscape(&shore, hole: hole)
        let turf = textures.load(grassTexture(), fallback: .white)
        root.addChildNode(shore.node(name: hole.name, turf: turf))
        var scenery = Mesh(), shadows = Mesh()
        landmarks(&scenery, shadows: &shadows, hole: hole)
        root.addChildNode(scenery.node(name: "Island scenery"))
        // Projected palm silhouettes avoid a second full-scene shadow pass.
        if !shadows.vertices.isEmpty {
            let shade = shadows.node(name: "Palm shadows", unlit: true)
            shade.geometry?.firstMaterial?.transparency = 0.24
            shade.geometry?.firstMaterial?.writesToDepthBuffer = false
            root.addChildNode(shade)
        }

        let motion = SCNNode()
        motion.name = motionName
        root.addChildNode(motion)
        motion.isPaused = UIAccessibility.isReduceMotionEnabled
        movingLandmarks(motion, hole: hole)
        reflections(motion, hole: hole)

        var clouds = Mesh()
        for i in 0..<19 {
            let t = Float(i) * 2.4
            let center = radial(t) * 240 + V(0, 39 + 17 * sin(5 * t), centerZ)
            let across = radial(t + .pi / 2)
            for j in -3...3 {
                let bump = center + across * Float(j * 7)
                let height = 5 + 8 * cos(Float(j) * 0.45) + 3 * sin(Float(j + i))
                clouds.blob(bump, V(12, height, 11), skyColors[3], sides: 9)
            }
        }
        let cloudBank = clouds.node(name: "Trade winds", unlit: true)
        motion.addChildNode(cloudBank)
        sway(cloudBank, .moveBy(x: 38, y: 0, z: 0, duration: 46))
    }

    // MARK: - Moving scenery

    // Each moving object is a single mesh or a small articulated group. SceneKit
    // runs the actions independently of SwiftUI's shot playback clock.
    private static let motionName = "Island motion"

    static func setReducedMotion(_ reduced: Bool, in scene: SCNScene?) {
        if let group = scene?.rootNode.childNode(withName: motionName, recursively: false),
           group.isPaused != reduced {
            group.isPaused = reduced
        }
    }

    private static func sway(_ node: SCNNode, _ action: SCNAction) {
        action.timingMode = .easeInEaseOut
        node.runAction(.repeatForever(.sequence([action, action.reversed()])))
    }

    private static func movingLandmarks(_ root: SCNNode, hole: Hole) {
        switch hole.world {
        case .beach: harbor(root, hole: hole)
        case .forest: canopy(root, hole: hole)
        case .crater: eruption(root, hole: hole)
        case .village: winter(root, hole: hole)
        }
    }

    private static func harbor(_ root: SCNNode, hole: Hole) {
        let port: Float = hole.index.isMultiple(of: 2) ? -1 : 1
        var boat = Mesh()
        // Curved hull and alternating wind-filled sail panels.
        boat.blob(V(0,0.66,0), V(7.8,1.05,2.5), 0xAD3530, sides: 10)
        boat.blob(V(0,1.53,0), V(7.2,0.34,2.4), 0xFFF2C4, sides: 10)
        boat.column(V(0,1,0), V(0,16,0), 0.17, 0.08, 0x593A40, sides: 5)
        boat.triangle(V(0,16,0), V(4,15.6,0), V(0,14.8,0), 0xFF4A23)
        for side: Float in [-1,1] {
            func seam(_ t: Float) -> V {
                V(side * (0.26 + 6.85 * (1-t)), 2.4 + t * (side < 0 ? 10 : 12), 1.3 * sin(t * .pi))
            }
            for i in 0..<5 {
                let a = seam(Float(i)/5), b = seam(Float(i+1)/5)
                let paint = side < 0 ? 0xFFAE27 : 0xF74E34
                boat.quad(V(side*0.23,a.y,0), a, b, V(side*0.23,b.y,0), i == 1 || i == 4 ? paint : 0xFFFDEF)
            }
        }
        let sail = boat.node(name: "Coral sails", unlit: true)
        sail.simdPosition = V(-port * 23,0,-130)
        root.addChildNode(sail)
        sway(sail, .moveBy(x: CGFloat(port * 35), y: 0, z: -5, duration: 11))
        sway(sail, .rotateBy(x: 0, y: 0, z: CGFloat(port * 0.10), duration: 1.25))

        var ray = Mesh()
        ray.column(.zero, V(34,-3,0), 0.7, 4, 0xFFF1A5, sides: 8)
        let beam = ray.node(name: "Lighthouse beacon", unlit: true)
        beam.opacity = 0.20
        beam.geometry?.firstMaterial?.writesToDepthBuffer = false
        beam.geometry?.firstMaterial?.blendMode = .add
        beam.simdPosition = V(port * 21, 27, -160)
        beam.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 7)))
        root.addChildNode(beam)
    }

    private static func canopy(_ root: SCNNode, hole: Hole) {
        let seed = Float(hole.index) * 2.35
        for side: Float in [-1,1] {
            let z = -152 - 6 * cos(side)
            let h = 39 + 9 * cos(side * 2.1 + seed)
            let base = V(side * 11,0,z + 17)
            // Equally spaced highlights travel exactly one row before looping.
            var streaks = Mesh()
            let step = V(0,h,-7) / 6
            for i in 0..<6 {
                for j in -3...3 {
                    let n = Float(j)
                    let a = step * (Float(i) + 0.14 + 0.33 * sin(n * 6.8))
                    let p = a + V(n * 1.05,0,1.28)
                    let across = V(0.18,0,0)
                    streaks.quad(p - across,p + across,p + step*0.48 + across,p + step*0.48 - across,0xD9FFFF)
                }
            }
            let flow = streaks.node(name: "Cascading water", unlit: true)
            flow.simdPosition = base
            let drop = SCNAction.moveBy(x: 0, y: -CGFloat(step.y), z: -CGFloat(step.z), duration: 0.42)
            let reset = SCNAction.move(to: SCNVector3(base), duration: 0)
            flow.runAction(.repeatForever(.sequence([drop, reset])))
            root.addChildNode(flow)

            var spray = Mesh()
            for i in 0..<10 {
                let p = V(Float(i) * 1.6 - 7, 1.4 + sin(Float(i)*4.2), 3)
                spray.blob(p, V(3,2,3), 0xC8FAF7)
            }
            let mist = spray.node(name: "Mist", unlit: true)
            mist.simdPosition = base
            mist.opacity = 0.62
            mist.geometry?.firstMaterial?.writesToDepthBuffer = false
            sway(mist, .moveBy(x: CGFloat(side * 2), y: 2, z: 1, duration: 1.9))
            root.addChildNode(mist)
        }

        // The flock banks together behind the green. Each pair of wings pivots
        // at the body so that the wingtips trace an arc as the birds fly by.
        let orbit = SCNNode()
        orbit.simdPosition = V(0,13,-135)
        orbit.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 13)))
        root.addChildNode(orbit)
        for i in 0..<3 {
            let n = Float(i)
            var bird = Mesh()
            bird.blob(.zero, V(1.6,0.7,0.65), 0xFB4931)
            bird.blob(V(1.22,0.45,0), V(repeating: 0.72), 0xFFD14D)
            bird.triangle(V(1.7,0.74,0), V(1.7,0.1,0), V(2.5,0.26,0), 0x17354E)
            bird.triangle(V(-1,0,0.56), V(-1,0,-0.56), V(-4,-0.62,0), 0x039ACA)
            let body = bird.node(name: "Macaw", unlit: true)
            body.simdPosition = V(-n*5, n*1.9, 13 - n*3)
            orbit.addChildNode(body)
            for side: Float in [-1,1] {
                var feather = Mesh()
                let tip = V(-0.75,0.8,2.5*side)
                feather.triangle(V(1,0,0), V(-1.2,0,0), tip, 0xFFBA20)
                feather.triangle(V(-1.2,0,0), V(-2.6,0.5,side*4.3), tip, 0x039ACA)
                let wing = feather.node(name: "Flight feathers", unlit: true)
                wing.eulerAngles.x = -side*0.6
                sway(wing, .rotateBy(x: CGFloat(side*1.36), y: 0, z: 0, duration: 0.31 + Double(i)*0.027))
                body.addChildNode(wing)
            }
        }
    }

    private static func summit(_ hole: Hole) -> V {
        let depth: Float = hole.par == 3 ? -264 : -231
        return V(12*sin(Float(hole.index)*2.35), Float(12+11*hole.par), depth)
    }

    private static func volcano(_ m: inout Mesh, hole: Hole) {
        // Adjacent terraces share vertices. Twist each level a little to make
        // the molten seams turn with the shape of the mountain.
        let peak = summit(hole)
        let seed = Float(hole.index) * 2.35
        func point(_ i: Int, _ j: Int) -> V {
            let a = Float(i % 48) * (.pi / 24)
            let slope = Float(j) / 8
            let bend = 0.072 * sin(a * 5 + Float(j) * 2.4 + seed)
            let ridge = 1 + 0.083 * cos(8*a + seed) + 0.055 * sin(13*a + 6*slope)
            let r = (16 + slope * (38 + slope * 27)) * ridge
            let y = (peak.y + sin(a*7 + seed)*2.1) * (1-slope)
            return V(peak.x,y,peak.z) + r * radial(a + bend)
        }
        let rock = [0x63374A, 0x7D4354, 0x592F49, 0x482A47, 0x66314A]
        for i in 0..<48 {
            let molten = i % 7 == 2 || i % 11 == 5
            for j in 0..<8 {
                let lava = (i+j).isMultiple(of: 3) ? 0xFFAC35 : 0xFF6021
                let tint = molten || j == 0 ? lava : rock[(i+j/3) % rock.count]
                m.quad(point(i,j+1),point(i+1,j+1),point(i+1,j),point(i,j),tint)
            }
            m.triangle(peak,point(i,0),point(i+1,0),0xFFF279)
        }
    }

    private static func eruption(_ root: SCNNode, hole: Hole) {
        let vent = summit(hole)
        // Split vertical travel into ease-out ascent and ease-in descent.
        // Horizontal travel stays linear, giving each spray a ballistic arc.
        for i in 0..<6 {
            let n = Float(i)
            var spray = Mesh()
            for j in -2...2 {
                let d = Float(j)
                let p = V(d*2,3*cos(n+d),0)
                let r = Float(1.4) + 0.8*cos(d*2+n)
                spray.blob(p, V(r,r*1.6,r), j == 0 ? 0xFFF9B5 : 0xFFAE32, sides: 5)
            }
            let sparks = spray.node(name: "Volcanic spray", unlit: true)
            let v = radial(n * 2.4)
            let origin = vent + v * 4 - up * 4
            let drift = SCNNode()
            drift.simdPosition = origin
            drift.addChildNode(sparks)
            let height = CGFloat(19 + 8 * sin(n * 1.7))
            let time = Double(sqrt(2*height / 9.81))
            let rise = SCNAction.moveBy(x: 0, y: height, z: 0, duration: time)
            rise.timingMode = .easeOut
            let drop = SCNAction.moveBy(x: 0, y: -height-CGFloat(vent.y*0.87), z: 0, duration: time*1.8)
            drop.timingMode = .easeIn
            let travel = SCNAction.moveBy(x: CGFloat(v.x*56), y: 0, z: CGFloat(v.z*56), duration: time*2.8)
            let delay = Double(i)*0.63
            let arc = SCNAction.sequence([rise,drop,.move(to: SCNVector3(0,0,0), duration: 0)])
            let path = SCNAction.sequence([travel,.move(to: SCNVector3(origin), duration: 0)])
            drift.runAction(.sequence([.wait(duration: delay), .repeatForever(path)]))
            sparks.runAction(.sequence([.wait(duration: delay), .repeatForever(arc)]))
            root.addChildNode(drift)
        }

        // Swells pulse through vents on the nearer basalt ledge as well as
        // the summit, so even short holes have some action below the skyline.
        var vents = Mesh()
        for i in -3...3 {
            let x = Float(i)*13 + 6
            vents.column(V(x,-1,-129),V(x,9+3*sin(x),-129),1.5,0.2,0xFF8A19,sides: 5)
            vents.blob(V(x,10.4+3*sin(x),-129),V(0.54,1,0.54),0xFFED88,sides: 5)
        }
        let fountain = vents.node(name: "Lava fountains", unlit: true)
        fountain.simdPosition = -up * 4
        sway(fountain, .moveBy(x: 0, y: 8, z: 0, duration: 1.6))
        root.addChildNode(fountain)
    }

    private static func winter(_ root: SCNNode, hole: Hole) {
        // Two overlapping curtains of flakes, each batched into one draw.
        // The lowest band sinks below the ground before its cycle repeats.
        let length = Float(hole.tee.toCup)
        for layer in 0...1 {
            var flakes = Mesh()
            for i in 0..<Int(length * 3.4) {
                let n = Float(i + 11_003 * layer)
                let z = -95 + (length + 6) * (0.5 + 0.5 * sin(n*3.13))
                let x = Float(golf_axis(hole.code,Double(z))) + sin(n*2.243) * 27
                let y = 4.2 + 4.1*sin(n*1.311)
                let r = 0.026 + 0.02 * cos(n*3.4)
                let side = V(r,0,0), top = up * r
                for j in 0...3 {
                    let p = V(x,y + Float(j)*8.4,z)
                    flakes.quad(p-side,p+top,p+side,p-top,0xF9FFFF)
                }
            }
            let snow = flakes.node(name: "Soft snow", unlit: true)
            snow.opacity = 0.75
            snow.geometry?.firstMaterial?.writesToDepthBuffer = false
            let fall = SCNAction.moveBy(x: 0, y: -8.4, z: 0, duration: 4.7 + Double(layer))
            snow.runAction(.repeatForever(.sequence([fall, .move(to: SCNVector3(0,0,0), duration: 0)])))
            root.addChildNode(snow)
        }

        var train = Mesh()
        for i in 0..<4 {
            let p = V(-Float(i)*8.6,1.2,0)
            let tint = i.isMultiple(of: 2) ? 0xCD2121 : 0x047563
            train.column(p,p+up*3.8,3.6,3.6,tint,sides: 6)
            train.column(p+up*3.8,p+up*4.4,4,3.6,0xF6F9FF,sides: 6)
            for side: Float in [-1,1] {
                let window = p + V(side*1.43,1.3,3.13)
                train.column(window,window+up*1.85,0.75,0.75,0xFFCE37,sides: 5)
                train.blob(p+V(side*2.2,0,2.25),V(1.2,1.2,0.7),0x292446)
            }
            if i == 0 {
                train.blob(p+V(4.65,1.3,0), V(3.6,1.45,2.4), 0xCD2121)
                train.blob(p+V(5,0,0.45), V(1.25,1.25,2.2), 0x292446)
                train.column(p+V(5,2,0),p+V(5,5,0),0.74,1,0x352848)
                train.blob(p+V(7.9,1.4,0), V(repeating: 0.84), 0xFFDB61)
            }
        }
        let express = train.node(name: "Village express")
        express.simdPosition = V(-5,6,-127)
        sway(express, .moveBy(x: 44, y: 0, z: 0, duration: 9))
        var steam = Mesh()
        for i in 1...4 {
            let n = Float(i)
            steam.blob(V(6-n*1.35,6+n*1.75,0), V(repeating: 0.9+n*0.21), 0xDAEDFB)
        }
        let puffs = steam.node(name: "Winter steam", unlit: true)
        puffs.opacity = 0.68
        puffs.geometry?.firstMaterial?.writesToDepthBuffer = false
        sway(puffs, .moveBy(x: -0.9, y: 0.82, z: 0, duration: 0.74))
        express.addChildNode(puffs)
        root.addChildNode(express)
    }

    private static func reflections(_ root: SCNNode, hole: Hole) {
        var glints = Mesh()
        let flash = hole.world == .crater ? 0xFFF299 : 0xEAFFFF
        let tee = Float(hole.tee.z)
        // The same draw also carries the moving surface glints on the coast.
        for i in 0..<600 {
            let n = Float(i)
            let z = -96 + (tee + 102) * (0.5+0.5*sin(n*1.13))
            let side: Float = i.isMultiple(of: 2) ? 1 : -1
            let r = Float(golf_width(hole.code,Double(z))) + 7 + 19 * pow(sin(n*3.43),2)
            let x = Float(golf_axis(hole.code,Double(z))) + side*r
            let p = V(x,-0.021,z)
            let long = V(0.78 + 0.4*sin(n),0,0.14)
            let wide = V(0,0,0.08)
            glints.quad(p-long, p+wide, p+long, p-wide, flash)
        }
        for i in 0..<golf_hazard_count(hole.code) {
            let pit = Trap(golf_hazard(hole.code,i), world: hole.world)
            guard !pit.sand else { continue }
            for j in 0..<20 {
                let n = Float(j)
                let offset = radial(n*2.4) * (0.64 * sqrt(n/20))
                let p = pit.center + offset * pit.radius + up * 0.026
                let span = V(0.38 + 0.17 * cos(n),0,0.05)
                let rim = V(0,0,0.05)
                glints.quad(p-span,p+rim,p+span,p-rim,flash)
            }
        }
        let ripples = glints.node(name: "Wind ripples", unlit: true)
        sway(ripples, .moveBy(x: 0.29, y: 0, z: -0.37, duration: 1.6))
        root.addChildNode(ripples)
    }

    // MARK: - Terrain

    // Cut directly into the tessellated fairway. An overlay a few millimeters
    // above it can z-fight when surveying a long hole from high overhead.
    @MainActor private struct Trap {
        let center: V
        let radius: V
        let sand: Bool
        let palette: [Int]

        init(_ hazard: GolfHazard, world: World) {
            center = V(Float(hazard.x),0,Float(hazard.z))
            radius = V(Float(hazard.rx),0,Float(hazard.rz))
            sand = hazard.surface == GolfSand
            if sand {
                palette = [0x487831, 0xA16E36, 0xE5B269, 0xFFE6A1, 0xFFF1BD]
            } else {
                switch world {
                case .beach: palette = [0x306B4D, 0xFFF1BC, 0xA8FFF3, 0x24D0D3, 0x147EB6]
                case .forest: palette = [0x33592C, 0x729F4B, 0x99E8CB, 0x1BB3AF, 0x0D667F]
                case .crater: palette = [0x563244, 0x872C28, 0xFA4124, 0xFF7728, 0xFFBC31]
                case .village: palette = [0x5A7698, 0xF6FFFF, 0xA8EEF7, 0x588DCE, 0x304EA7]
                }
            }
        }

        func edge(at z: Float, side: Float, ring: Float = 1) -> Float {
            let v = (z-center.z)/radius.z
            return center.x + side * radius.x * sqrt(max(0, ring*ring - v*v))
        }

        func trim(_ a: V, _ b: V, _ c: V, _ d: V, _ color: Int, in m: inout Mesh) {
            // Pin each end of the turf strip to the left or right shoreline.
            for side: Float in [-1,1] {
                let x = edge(at: a.z, side: side), y = edge(at: c.z, side: side)
                func clip(_ p: V, to boundary: Float) -> V {
                    V(side * max(side*p.x, side*boundary),p.y,p.z)
                }
                m.quad(clip(a,to:x),clip(b,to:x),clip(c,to:y),clip(d,to:y),color)
            }
        }

        func strip(_ z: Float, _ next: Float, in m: inout Mesh) {
            let rings: [Float] = [1, 0.96, 0.91, 0.82, 0.68, 0]
            for side: Float in [-1,1] {
                func point(_ row: Float, _ ring: Float) -> V {
                    V(edge(at: row, side: side, ring: ring), 0, row)
                }
                for i in palette.indices {
                    let a = rings[i], b = rings[i+1]
                    m.quad(point(z,a),point(z,b),point(next,b),point(next,a),palette[i])
                }
            }
        }
    }

    private static let green = 0xAADF59, collar = 0x6FC04B, fairway = 0x82CC42
    private static let rough = 0x50AB43, fringe = 0x69BD3E, beach = 0xFFE29D

    // Every row shares its center line and lie boundaries with the physics.
    // The green gets a finer grid so the ball and glowing guide sit on its slopes.
    private static func landscape(_ mesh: inout Mesh, hole: Hole) {
        let fringeColors: [Int]
        switch hole.world {
        case .beach: fringeColors = [beach, 0xC8FFFA, 0x65E1D8, 0x24C7C7, 0x13AFC7, 0x0C97BE]
        case .forest: fringeColors = [0xD5B97B, 0xAAEDD6, 0x37B7AC, 0x178D89, 0x087576, 0x105965]
        case .crater: fringeColors = [0x665164, 0xFFE27F, 0xFF942F, 0xF74318, 0xAF2223, 0x782732]
        case .village: fringeColors = [0xF5FBFF, 0xCFF7FF, 0x99D4ED, 0x648BC2, 0x405E98, 0x314175]
        }
        let bands = [green, collar, fairway, fringe, rough] + fringeColors
        let traps = (0..<golf_hazard_count(hole.code)).map { Trap(golf_hazard(hole.code,$0), world: hole.world) }
        let tee = Int(hole.tee.z)
        func row(_ z: Float, _ side: Float) -> [V] {
            let beyond = max(0, max(z - Float(tee), -90 - z))
            func width(_ r: Float) -> Float { sqrt(max(0, r*r - beyond*beyond)) }
            let center = Float(golf_axis(hole.code, Double(z)))
            let edge = Float(golf_width(hole.code, Double(z)))
            let putt = sqrt(max(0, 169 - (z+90)*(z+90)))
            let ring = sqrt(max(0, 196 - (z+90)*(z+90)))
            let cut = min(edge - 1, 14 + 2 * cos(z * 0.075) + side * 1.4 * sin(z * 0.11))
            let mow = max(ring, width(cut))
            let foam = edge + 5.6 + 0.3 * sin(1.1 * z)
            let widths: [Float] = [0, putt, ring, mow, max(mow, width(cut+1)),
                                   width(edge), width(edge+5), width(foam), width(edge+11), width(edge+19), width(edge+31)]
            return widths.enumerated().map { index, offset in
                V(center + side * offset, index > 6 ? -0.04 : 0, z)
            }
        }
        func onGreen(_ p: V, _ t: Float) -> V {
            let x = p.x * t
            return V(x, Float(golf_height(hole.code, Double(x), Double(p.z))), p.z)
        }
        for side: Float in [-1, 1] {
            var last = row(Float(tee+55), side)
            for i in (-4*(tee+55)+1)...580 {
                let next = row(-Float(i) / 4, side)
                if last[1].x != last[0].x || next[1].x != next[0].x {
                    for n in 0..<28 {
                        let a = Float(n)/28, b = Float(n+1)/28
                        mesh.quad(onGreen(last[1],a), onGreen(last[1],b), onGreen(next[1],b), onGreen(next[1],a), green)
                    }
                }
                // The layout places traps in distinct, non-overlapping Z intervals.
                let z = last[0].z
                let trap = traps.first { abs($0.center.z - (z - 0.125)) < $0.radius.z + 0.125 }
                if let trap, side > 0 { trap.strip(z, next[0].z, in: &mesh) }
                for k in 1..<10 {
                    if let trap, k <= 5 {
                        trap.trim(last[k], last[k+1], next[k+1], next[k], bands[k], in: &mesh)
                    } else {
                        mesh.quad(last[k], last[k+1], next[k+1], next[k], bands[k])
                    }
                }
                last = next
            }
        }
        // Keep the distant water plane below even the deepest part of a green.
        let sea: Float = -0.35
        mesh.quad(V(-750,sea,800), V(750,sea,800), V(750,sea,-800), V(-750,sea,-800), fringeColors[5])
    }

    private static func skyTexture(_ colors: [Int]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 1024), format: format)
        return renderer.image { context in
            let stops = [0, 1, 2, 1, 0].map { colors[$0] }.map { color($0).cgColor }
            let ramp = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: stops as CFArray, locations: [0, 0.37, 0.5, 0.63, 1])!
            context.cgContext.drawLinearGradient(ramp, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
        }
    }

    // Keep the repeating gray detail in opaque RGBA8. Single-channel gray
    // can require an unsupported sRGB pixel format on Simulator.
    private static func grassTexture() -> UIImage {
        let size = 512
        var seed: UInt32 = 7
        var bytes = [UInt8]()
        let rowBytes = size * 4
        bytes.reserveCapacity(rowBytes * size)
        for y in 0..<size {
            for x in 0..<size {
                seed = seed &* 1664525 &+ 1013904223
                let stripe = (x + y) % size < size/2 ? 23 : 0
                let value = UInt8(212 + stripe + Int(seed >> 28))
                bytes.append(value)
                bytes.append(value)
                bytes.append(value)
                bytes.append(255)
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider,
                            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }

    // MARK: - Scenery

    private static func radial(_ a: Float) -> V { V(cos(a), 0, -sin(a)) }

    private static func landmarks(_ m: inout Mesh, shadows: inout Mesh, hole: Hole) {
        let tee = Float(hole.tee.z)
        let middle = V(0,0,(tee-90)/2)
        let world = hole.world
        let seed = Float(hole.index) * 2.35
        if world == .beach || world == .forest {
            for i in 0..<10 {
                let t = Float(i) * 2 * .pi / 10
                mountains(&m, middle + 235 * radial(t), t)
            }
        }
        for side: Float in [-1,1] {
            for i in 0...Int((tee + 120) / 10) {
                let n = Float(i)
                let z = -106 + n * 10 + side*3
                let axis = Float(golf_axis(hole.code, Double(z)))
                let width = Float(golf_width(hole.code, Double(z)))
                let noise = sin(seed + n*7.74 + side)
                let p = V(axis + (width + 15 + noise*2)*side, 0, z)
                switch world {
                case .beach:
                    palm(&m, &shadows, p, 7 + 2 * noise, n)
                case .forest:
                    grove(&m, p, n + seed)
                    if i.isMultiple(of: 3) {
                        palm(&m,&shadows,p - V(4*side,0,0),10+noise,n)
                    }
                case .crater:
                    basalt(&m,p,noise)
                case .village:
                    pine(&m,p,7+noise*2,lights: i.isMultiple(of: 3))
                    pine(&m,p+V(5*side,0,6),11-noise*3,lights: false)
                    if i.isMultiple(of: 3) { cabin(&m, p+V(-4*side,0,5)) }
                }
            }
        }
        switch world {
        case .beach:
            for side: Float in [-1,1] {
                for i in 0..<4 {
                    let angle = 0.38 + Float(i) * 0.32
                    palm(&m,&shadows,V(side*37*sin(angle),0,-90-37*cos(angle)),6+2*sin(angle*5+side),angle)
                }
                palm(&m,&shadows,V(side*21,0,tee+31),8,side)
            }
            // Basalt sea arch, with a lighthouse perched on the grass above.
            let port: Float = hole.index.isMultiple(of: 2) ? -1 : 1
            let ledge = V(port * 21,9,-160)
            for side: Float in [-1,1] {
                let pier = ledge + V(side*13,-10,0)
                m.column(pier,ledge+V(side*10,3,0),6,4.5,0x466970,sides: 8)
                m.blob(pier+up*3,V(6.5,3,7),0x507D67)
            }
            m.blob(ledge+up*1.2,V(15,3.4,8),0x527279,sides: 11)
            m.blob(ledge+up*3.6,V(15,1.8,8),0x80C548,sides: 11)
            lighthouse(&m, ledge)
        case .forest:
            // Rope footbridge suspended between the cliffs behind the green.
            for i in -14..<14 {
                func plank(_ n: Int) -> V {
                    let x = Float(n) * 2.5
                    return V(x, 9 + x*x * 0.007, -127)
                }
                let a = plank(i), b = plank(i+1), edge = V(0,0,1.35)
                m.quad(a-edge,b-edge,b+edge,a+edge,i.isMultiple(of: 2) ? 0x984E32 : 0xC88042)
                m.quad(a+edge,b+edge,b+edge-up*0.6,a+edge-up*0.6,0x814628)
                m.column(a+up*2,b+up*2,0.13,0.13,0xFFE4A3,sides: 4)
                m.column(a,a+up*2.2,0.11,0.11,0x9C5B30,sides: 4)
            }
            for side: Float in [-1,1] {
                let end = V(side*35,0,-127)
                m.column(end,end+up*18,10,7,0x295C57,sides: 7)
                m.blob(end+up*17,V(9,2.8,8),0x60AA43)
            }
            // Twin cascades framed by jungle canopy, visible down the fairway.
            for i in -5...5 {
                let a = Float(i)
                let p = V(a*11,0,-152-6*cos(a))
                let height = 39 + 9 * cos(a * 2.1 + seed)
                m.column(p,p+up*height,15,9,0x275858,sides: 8)
                m.blob(p+up*height, V(13,6,14),0x478D45)
                if abs(i) == 1 {
                    let base = p + V(0,0,17)
                    let top = p + V(0,height,10)
                    for j in -4...4 {
                        let v = V(Float(j)*0.92,0,0)
                        m.column(base+v,top+v,1.2,0.62,j.isMultiple(of: 2) ? 0xADF0F4 : 0x54C7DC,sides: 5)
                        m.blob(base+v, V(2,2+sin(Float(j)),3),0xE8FFFF)
                    }
                } else {
                    grove(&m,p+V(0,0,18),a)
                }
            }
        case .crater:
            volcano(&m, hole: hole)
            for i in -4...4 { basalt(&m,V(Float(i)*13,0,-136),sin(Float(i))) }
            for side: Float in [-1,1] {
                for i in 0...9 {
                    let n = Float(i)
                    let top = 39 + 27 * sin(n*7.8 + seed)
                    let p = V(side*(100 + 13*sin(n)),0,-190 + n*42)
                    m.column(p,p+up*top,30,11,0x643654,sides: 7)
                    m.column(p+up*top,p+up*(top+1),11,10,0xFE6F31,sides: 7)
                }
            }
        case .village:
            for i in -5...5 {
                let x = Float(i) * 14
                let base = V(x*1.8,0,-210)
                let h = 55 + 15 * sin(x)
                m.column(base,base+up*(h*0.65),54,19,0x465683)
                m.column(base+up*(h*0.65),base+up*h,19,0.5,0xE3EDFF)
                if i != 0 {
                    cabin(&m,V(x,0,-137))
                    pine(&m,V(x+5,0,-130),10,lights: true)
                }
            }
            pine(&m,V(-9,0,-141),23,lights: true)
            // Raised railway carrying the little express between snowy woods.
            for i in -6...6 {
                let p = V(Float(i)*10,0,-127)
                m.column(p,p+up*5,1.2,1,0x644253,sides: 6)
                let left = p + V(-5,6,2), right = p + V(5,6,2)
                m.quad(left-up*1.6,right-up*1.6,right-up*0.42,left-up*0.42,0x983747)
                m.quad(left,right,right-V(0,0,4),left-V(0,0,4),0xEEF8FF)
                m.quad(left,right,right-up*0.42,left-up*0.42,0xE7F6FF)
                m.blob(left-up,V(repeating: 0.46),0xFFDB61,sides: 5)
                if abs(i) >= 5 { pine(&m,p+V(0,0,6),17,lights: false) }
            }
        }
    }

    private static func grove(_ m: inout Mesh, _ p: V, _ seed: Float) {
        m.blob(p,V(9,2,8),0x21664B)
        for j in 0..<3 {
            let v = p + radial(seed + Float(j)*2.1)*4
            let crown = v + up * (12+6*cos(Float(j)+seed))
            m.column(v,crown,0.85,0.44,0x6A4434,sides: 6)
            m.blob(crown,V(7,5,7),[0x158056,0x2A9951,0x6DB341][j])
            m.blob(v+up*2,V(3,3,4),0x46A247)
            for k in 0..<4 {
                let a = crown + radial(Float(k)*1.7)*5
                m.column(a,a-up*(5+3*sin(Float(k))),0.095,0.04,0x88BF39,sides: 4)
            }
        }
    }

    private static func basalt(_ m: inout Mesh, _ p: V, _ seed: Float) {
        for i in 0..<5 {
            let v = p + radial(Float(i)*2.4)*4
            let top = v + up*(7+5*sin(Float(i)*3.7+seed))
            m.column(v,top,3.1,2.6,0x423445,sides: 6)
            m.column(top,top+up*0.24,2.6,2.5,0xFA6436,sides: 6)
            m.column(top+up*0.24,top+up*1.1,2.5,2.3,0x654B57,sides: 6)
        }
    }

    private static func cabin(_ m: inout Mesh, _ p: V) {
        m.blob(p,V(7,1,6),0xF2FAFF)
        m.column(p,p+up*4,4,4,0xB74837,sides: 6)
        m.column(p+up*4,p+up*7.6,5,0.1,0xF5FBFF,sides: 6)
        m.column(p+V(1.7,3,0),p+V(1.7,7,0),0.52,0.52,0x713843,sides: 4)
        for i in 0..<6 {
            let v = p + radial((Float(i)+0.5) * .pi/3) * 3.48
            m.column(v+up*1.6,v+up*3,0.52,0.52,0xFFDC65,sides: 6)
        }
    }

    private static func pine(_ m: inout Mesh, _ p: V, _ h: Float, lights: Bool) {
        m.blob(p,V(5,1.3,5),0xECF7FF)
        m.column(p,p+up*h,0.52,0.1,0x594450)
        let bulbs = [0xFFBF30,0xFF4C52,0x39E6DB,0xFFFFD0]
        for i in 0..<4 {
            let center = p + up * h * (0.12 + Float(i)*0.17)
            let r = h * (0.28 - Float(i)*0.045)
            m.column(center,center+up*h*0.37,r,0.01,0x126356,sides: 9)
            m.column(center+up*h*0.07,center+up*h*0.40,r*0.88,0.01,0xE5F4FF,sides: 9)
            if lights {
                for j in 0..<8 {
                    m.blob(center + radial(Float(j)*0.785)*r,V(repeating: h*0.022),bulbs[(i+j)%4],sides: 4)
                }
            }
        }
        if lights { m.blob(p + up*h*1.06,V(repeating: h*0.06),0xFFCC45) }
    }

    private static func palm(_ m: inout Mesh, _ shadows: inout Mesh, _ p: V, _ h: Float, _ twist: Float) {
        let lean = radial(twist + 2) * 0.95
        m.blob(p - up * 0.2, V(4.2, 0.5, 4), 0xFFE29D)
        m.blob(p, V(3, 0.46, 3), 0x66B837)
        let shade = 0x0A4551
        let crownShadow = p + lean + h * (up - sun)
        let margin = V(0, 0, 0.2)
        shadows.quad(p - margin, p + margin, crownShadow + margin, crownShadow - margin, shade)
        var last = p
        for i in 1...9 {
            let t = Float(i) / 9
            let next = p + up * (t*h) + lean * (t*t)
            m.column(last, next, 0.24 - 0.1*t, 0.21 - 0.1*t, i % 2 == 0 ? 0xB07844 : 0xD19657, sides: 7)
            last = next
        }
        // The folded leaflets curve out and down from the crown.
        for i in 0..<11 {
            let angle = twist + Float(i) * 2.4
            let along = radial(angle)
            let across = radial(angle + .pi/2)
            let length: Float = i < 6 ? 3.2 : 2.45
            let lift: Float = i < 6 ? 0.95 : 2.1
            func spine(_ t: Float) -> V {
                last + along * (length*t) + up * (t * (lift * 2 - 3*t))
            }
            let tipShadow = spine(1) - spine(1).y * sun
            let spineShadow = spine(0.56) - spine(0.56).y * sun
            shadows.quad(crownShadow, spineShadow + 0.47 * across, tipShadow, spineShadow - 0.47 * across, shade)
            let tint = [0x46B543, 0x78CB39, 0x279F55][i % 3]
            for j in 0..<9 {
                let t = Float(j) / 9
                let a = spine(t)
                let b = spine(t + 1/9)
                let width = 0.13 + 0.45 * sin(t * .pi)
                for side: Float in [-1, 1] {
                    let tip = across * (width * side) + along * 0.28 - up * 0.22
                    m.quad(a, b, b + tip * 0.75, a + tip, tint)
                }
            }
        }
        for i in 0..<3 {
            let r = radial(Float(i) * 2.1 + twist)
            m.blob(last + r * 0.24 - up * 0.27, V(0.17, 0.22, 0.17), 0x83522F)
            m.blob(p + r, V(1.1, 0.65, 1), i == 0 ? 0x30873D : 0x66B837)
            m.blob(p + r * 1.55 + up * 0.52, V(repeating: 0.22), i == 1 ? 0xFFBF26 : 0xFF574B)
        }
    }

    private static func mountains(_ m: inout Mesh, _ base: V, _ t: Float) {
        let across = radial(t + .pi / 2)
        let forward = -radial(t)
        for i in -3...3 {
            let n = Float(i)
            let p = base + across * (n * 16)
            let peak = p + up * (38 + 16 * sin(n * 5.7 + t * 8)) + across * 5
            let shelf = p + 0.66 * (peak - p)
            m.column(p, shelf, 36, 12, 0x427780, sides: 9)
            m.column(shelf, peak, 12, 3, 0x3E956F, sides: 9)
            m.blob(peak, V(4.5, 2, 4.5), 0x67B87A)
            m.blob(p + forward * 23, V(25, 12 + n, 23), 0x338476)
            m.blob(p + forward * 39, V(18, 6, 13), 0x53A75F)
        }
        let lip = base + forward * 24 + up * 27
        let pool = base + forward * 52
        m.quad(lip - across, lip + across, pool + across * 3, pool - across * 3, 0xCDF6FF)
        m.blob(pool, V(6, 2, 6), 0xDDFEFF)
    }

    private static func lighthouse(_ m: inout Mesh, _ p: V) {
        m.blob(p, V(11, 4, 10), 0x687C7C, sides: 11)
        m.blob(p + 3 * up, V(8, 1.3, 8), 0x78BB4C)
        for i in 0..<5 {
            let y = Float(i) * 2.5 + 4
            let r = 2.9 - 0.23 * Float(i)
            m.column(p + y * up, p + (y + 2.5) * up, r, r - 0.23,
                     i % 2 == 0 ? 0xFFF5DD : 0xF34D3A)
        }
        m.column(p + 16.5 * up, p + 17 * up, 2.35, 2.35, 0x293B51)
        m.column(p + 17 * up, p + 19.1 * up, 1.3, 1.3, 0xFFDC73)
        m.column(p + 19.1 * up, p + 20.9 * up, 2.2, 0.1, 0xE6402A)
    }

    // MARK: - Batched, flat-shaded triangles

    private static func color(_ rgb: Int) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    /// One geometry element per tint rather than a SceneKit node per blade, leaf or rock.
    @MainActor private struct Mesh {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var batches: [Int: [Int32]] = [:]

        mutating func triangle(_ a: V, _ b: V, _ c: V, _ tint: Int) {
            let n = simd_cross(b - a, c - a)
            guard simd_length_squared(n) > 0.00000001 else { return }
            let start = Int32(vertices.count)
            let normal = SCNVector3(simd_normalize(n))
            vertices.append(contentsOf: [SCNVector3(a), SCNVector3(b), SCNVector3(c)])
            normals.append(contentsOf: [normal, normal, normal])
            batches[tint, default: []].append(contentsOf: [start, start + 1, start + 2])
        }

        mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ tint: Int) {
            triangle(a, b, c, tint)
            triangle(c, d, a, tint)
        }

        mutating func column(_ a: V, _ b: V, _ r: Float, _ s: Float, _ tint: Int, sides: Int = 12) {
            var prev = radial(0)
            for i in 1...sides {
                let next = radial(2 * .pi * Float(i) / Float(sides))
                quad(a + r * prev, a + r * next, b + s * next, b + s * prev, tint)
                triangle(b, b + s * prev, b + s * next, tint)
                prev = next
            }
        }

        mutating func blob(_ p: V, _ size: V, _ tint: Int, sides: Int = 7) {
            let radius = V(size.x, 0, size.z)
            let height = size.y * up
            var a = radius * radial(0)
            for i in 1...sides {
                let b = radius * radial(2 * .pi * Float(i) / Float(sides))
                let top = p + 0.74 * height
                let low = p - 0.65 * height
                triangle(p + height, top + 0.6 * a, top + 0.6 * b, tint)
                quad(p + a, p + b, top + 0.6 * b, top + 0.6 * a, tint)
                quad(low + 0.65 * a, low + 0.65 * b, p + b, p + a, tint)
                triangle(p - height, low + 0.65 * b, low + 0.65 * a, tint)
                a = b
            }
        }

        func node(name: String, turf: Any? = nil, unlit: Bool = false) -> SCNNode {
            let surface = turf != nil
            var sources = [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)]
            if surface {
                let uv = vertices.map { CGPoint(x: CGFloat($0.x / 10), y: CGFloat($0.z / 10)) }
                sources.append(SCNGeometrySource(textureCoordinates: uv))
            }
            let colors = batches.keys.sorted()
            let elements = colors.map { SCNGeometryElement(indices: batches[$0]!, primitiveType: .triangles) }
            let geometry = SCNGeometry(sources: sources, elements: elements)
            geometry.materials = colors.map { tint in
                let m = SCNMaterial()
                m.diffuse.contents = color(tint)
                m.lightingModel = surface || unlit ? .constant : .lambert
                m.isDoubleSided = true
                if let turf, [fairway, green, rough, collar, fringe].contains(tint) {
                    m.multiply.contents = turf
                    m.multiply.wrapS = .repeat
                    m.multiply.wrapT = .repeat
                    m.multiply.mipFilter = .linear
                    m.multiply.maxAnisotropy = 4
                }
                return m
            }
            let node = SCNNode(geometry: geometry)
            node.name = name
            return node
        }
    }
}
