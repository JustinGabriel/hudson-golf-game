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
        root.addChildNode(cloudBank)
        let breeze = SCNAction.moveBy(x: 25, y: 0, z: 0, duration: 100)
        breeze.timingMode = .easeInEaseOut
        cloudBank.runAction(.repeatForever(.sequence([breeze, breeze.reversed()])))
    }

    // MARK: - Terrain

    private static let green = 0xAADF59, collar = 0x6FC04B, fairway = 0x82CC42
    private static let rough = 0x50AB43, fringe = 0x69BD3E, beach = 0xFFE29D

    // Every row shares its center line and lie boundaries with the physics.
    // The green gets a finer grid so the ball and glowing guide sit on its slopes.
    private static func landscape(_ mesh: inout Mesh, hole: Hole) {
        let fringeColors: [Int]
        switch hole.world {
        case .beach: fringeColors = [beach, 0xC8FFFA, 0x65E1D8, 0x24C7C7, 0x13AFC7, 0x0C97BE, 0xA3F1E8]
        case .forest: fringeColors = [0xD5B97B, 0xAAEDD6, 0x37B7AC, 0x178D89, 0x087576, 0x105965, 0x76DED3]
        case .crater: fringeColors = [0x665164, 0xFFE27F, 0xFF942F, 0xF74318, 0xAF2223, 0x782732, 0xFFCB46]
        case .village: fringeColors = [0xF5FBFF, 0xCFF7FF, 0x99D4ED, 0x648BC2, 0x405E98, 0x314175, 0xBBF3FF]
        }
        let bands = [green, collar, fairway, fringe, rough] + fringeColors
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
                for k in 1..<10 {
                    mesh.quad(last[k], last[k+1], next[k+1], next[k], bands[k])
                }
                last = next
            }
        }
        // Keep the distant water plane below even the deepest part of a green.
        let sea: Float = -0.35
        mesh.quad(V(-345,sea,390), V(345,sea,390), V(345,sea,-380), V(-345,sea,-380), fringeColors[5])
        for i in 0..<600 {
            let n = Float(i)
            let z = -125 + (Float(tee)+160) * (0.5+0.5*sin(n*1.13))
            let side: Float = i.isMultiple(of: 2) ? 1 : -1
            let r = Float(golf_width(hole.code,Double(z))) + 6 + 50 * pow(sin(n*3.43),2)
            let x = Float(golf_axis(hole.code,Double(z))) + side*r
            let p = V(x,-0.021,z)
            let long = V(0.78 + 0.4*sin(n),0,0.14)
            let wide = V(0,0,0.08)
            mesh.quad(p-long, p+wide, p+long, p-wide, fringeColors[6])
        }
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
                let stripe = (x + y) % size < size/2 ? 13 : 0
                let value = UInt8(217 + stripe + Int(seed >> 28))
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
            lighthouse(&m, V(hole.index.isMultiple(of: 2) ? -21 : 21, -0.25, -146))
        case .forest:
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
            let base = V(12*sin(seed),0,-212)
            m.column(base,base+up*62,75,19,0x5C3548,sides: 17)
            m.column(base+up*62,base+up*68,19,16,0xFF6524,sides: 17)
            for i in 0..<22 {
                let t = Float(i)*2.4
                let ray = radial(t)
                let start = base + ray*18 + up*65
                let mid = base + ray*43 + up*37
                m.column(start,mid,1.4,1,0xFF9327,sides: 5)
                m.column(mid,base+ray*77,1,1.8,0xFF5120,sides: 5)
                m.blob(base+ray*10+up*(78+10*sin(t*5)), V(2,4,2),0xFFAD36)
            }
            for i in -4...4 { basalt(&m,V(Float(i)*13,0,-136),sin(Float(i))) }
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
            pine(&m,V(-4,0,-132),23,lights: true)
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
