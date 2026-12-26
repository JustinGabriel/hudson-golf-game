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

/// Calm Beach. All distances are in metres, with the tee at the origin and the pin down -Z.
@MainActor
enum Island {
    private typealias V = SIMD3<Float>
    private static let up = V(0, 1, 0)
    private static let sun = V(-0.7, 1, 0.4)

    static func populate(_ scene: SCNScene, textures: CourseTextures) {
        let root = scene.rootNode
        let sky = SCNSphere(radius: 445)
        let skyMaterial = SCNMaterial()
        skyMaterial.lightingModel = .constant
        skyMaterial.cullMode = .front
        skyMaterial.diffuse.contents = textures.load(skyTexture(), fallback: color(0x64C8FF))
        sky.firstMaterial = skyMaterial
        let dome = SCNNode(geometry: sky)
        dome.position = SCNVector3(0, 0, -45)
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
        landscape(&shore)
        let turf = textures.load(grassTexture(), fallback: .white)
        root.addChildNode(shore.node(name: "Calm Beach", turf: turf))
        var scenery = Mesh(), shadows = Mesh()
        landmarks(&scenery, shadows: &shadows)
        root.addChildNode(scenery.node(name: "Island scenery"))
        // Projected palm silhouettes avoid a second full-scene shadow pass.
        let shade = shadows.node(name: "Palm shadows", unlit: true)
        shade.geometry?.firstMaterial?.transparency = 0.24
        shade.geometry?.firstMaterial?.writesToDepthBuffer = false
        root.addChildNode(shade)

        var clouds = Mesh()
        for i in 0..<19 {
            let t = Float(i) * 2.4
            let center = radial(t) * 240 + V(0, 39 + 17 * sin(5 * t), -45)
            let across = radial(t + .pi / 2)
            for j in -3...3 {
                let bump = center + across * Float(j * 7)
                let height = 5 + 8 * cos(Float(j) * 0.45) + 3 * sin(Float(j + i))
                clouds.blob(bump, V(12, height, 11), 0xFFFFFF, sides: 9)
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

    private static func landscape(_ mesh: inout Mesh) {
        // Cross-sections of the stadium around the tee–pin segment. Ring boundaries
        // share vertices so the ball rolls on one continuous, perfectly flat surface.
        let bands = [green, collar, fairway, fringe, rough, beach, 0xC8FFFA, 0x65E1D8, 0x24C7C7, 0x13AFC7]
        func row(_ d: Float, _ side: Float) -> [V] {
            let beyond = max(0, max(-d, d - 90))
            func width(_ r: Float) -> Float { sqrt(max(0, r*r - beyond*beyond)) }
            let putt = max(0, 169 - (d-90)*(d-90))
            let ring = max(0, 196 - (d-90)*(d-90))
            let cut = 14 + 2 * cos(d * 0.075) + side * 1.4 * sin(d * 0.11)
            let edge = max(sqrt(ring), width(cut))
            let foam = 29.6 + 0.3 * sin(1.1 * d)
            let widths: [Float] = [0, sqrt(putt), sqrt(ring), edge, max(edge, width(cut + 1)),
                                   width(24), width(29), width(foam), width(35), width(43), width(55)]
            return widths.enumerated().map { index, offset in
                V(side * offset, index > 6 ? -0.04 : 0, -d)
            }
        }
        for side: Float in [-1, 1] {
            var previous = row(-55, side)
            for i in -219...580 {
                let next = row(Float(i) / 4, side)
                for k in bands.indices {
                    mesh.quad(previous[k], previous[k+1], next[k+1], next[k], bands[k])
                }
                previous = next
            }
        }

        // Underlay the whole scene with deep water. Thin ribbons suggest sunlight on waves.
        mesh.quad(V(-335,-0.12,290), V(335,-0.12,290), V(335,-0.12,-380),
                  V(-335,-0.12,-380), 0x0C97BE)
        for i in 0..<520 {
            let n = Float(i)
            let radius = 30.3 + 75 * pow(0.5 + 0.5 * sin(n * 4.97), 2)
            let p = radial(n * 2.4) * radius + V(0, -0.025, 45 * sin(n * 1.13) - 45)
            let long = V(0.78 + 0.4 * sin(n), 0, 0.14)
            let wide = V(0, 0, 0.08)
            mesh.quad(p - long, p + wide, p + long, p - wide, 0xA3F1E8)
        }
    }

    private static func skyTexture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 1024), format: format)
        return renderer.image { context in
            let stops = [0x2166C7, 0x3FBAFF, 0xC1F0FA, 0x3FBAFF, 0x2166C7].map { color($0).cgColor }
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

    private static func landmarks(_ m: inout Mesh, shadows: inout Mesh) {
        // Palm islets leave space for the camera even when the ball is in sand.
        // The surface stays clear all the way to the waterline (29 metres).
        for side: Float in [-1, 1] {
            for i in 0..<8 {
                let n = Float(i)
                let p = V((37 + cos(n)) * side, 0, -6 - n * 11 + side * 3)
                palm(&m, &shadows, p, 7 + 2 * sin(n + side), n)
            }
            for i in 0..<4 {
                let angle = 0.38 + Float(i) * 0.32
                let p = V(side * 37 * sin(angle), 0, -90 - 37 * cos(angle))
                palm(&m, &shadows, p, 6 + 2 * sin(angle * 5 + side), angle)
            }
            palm(&m, &shadows, V(side * 21, 0, 31), 8, side)
        }

        for i in 0..<11 {
            let t = Float(i) * 2 * .pi / 11
            let center = V(0, -0.3, -45) + 214 * radial(t)
            mountains(&m, center, t)
        }
        lighthouse(&m, V(-21, -0.25, -146))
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
