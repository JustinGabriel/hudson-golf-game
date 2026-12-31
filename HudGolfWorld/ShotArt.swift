import SwiftUI

// Project ground positions through the same top-down lens as SceneKit. The
// line ends at rest. The large crosshair marks first contact, even in water.
struct OverheadGuide: View {
    let map: CourseMap
    let hole: Hole

    var body: some View {
        let shot = map.shot
        let contact = map.point(shot.landing)
        let tee = map.point(hole.tee)
        let flag = map.point(.pin)
        let start = map.point(shot.points[0])
        let tint: Color = shot.water ? .orange : lime
        return ZStack {
            Canvas { ctx, _ in
                let bounce = max(0, Int(shot.result.landing))
                var carry = Path(), roll = Path()
                carry.move(to: start)
                roll.move(to: contact)
                for i in stride(from: 1, to: shot.points.count, by: 4) {
                    let point = map.point(shot.points[i])
                    if i <= bounce { carry.addLine(to: point) } else { roll.addLine(to: point) }
                }
                carry.addLine(to: contact)
                let end = map.point(shot.points.last!)
                roll.addLine(to: end)
                ctx.stroke(carry, with: .color(deep.opacity(0.7)), lineWidth: 5)
                ctx.stroke(carry, with: .color(.white), lineWidth: 2.5)
                ctx.stroke(roll, with: .color(deep), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 5]))
                for (p, radius) in [(start, CGFloat(6)), (end, CGFloat(4))] {
                    let dot = Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                                     width: radius * 2, height: radius * 2))
                    ctx.fill(dot, with: .color(.white))
                    ctx.stroke(dot, with: .color(deep), lineWidth: 2)
                }
            }
            Text("TEE").font(.system(size: 10, weight: .black)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3).background(deep, in: Capsule())
                .position(x: tee.x, y: tee.y + 15)
            Image(systemName: "flag.fill").font(.system(size: 14, weight: .bold))
                .frame(width: 27, height: 27).background(.red, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .position(x: flag.x, y: flag.y - 15)
            ZStack {
                Circle().stroke(deep, lineWidth: 6)
                Circle().stroke(tint, lineWidth: 3)
                Circle().stroke(.white, lineWidth: 2).padding(6)
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(.white).frame(width: 3, height: 8)
                        .offset(y: -18).rotationEffect(.degrees(Double(i) * 90))
                }
            }
            .frame(width: 32, height: 32).position(contact)
        }
        .frame(width: map.size.width, height: map.size.height)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// A moving needle sweeps the same sweet spot used by Swing.error.
struct TimingArc: View {
    let needle: Double
    let assist: Bool
    let cancelled: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Canvas { ctx, size in
                let r = size.width * 0.45
                let center = CGPoint(x: size.width / 2, y: r + 25)
                func arc(_ a: Double, _ b: Double) -> Path {
                    var path = Path()
                    path.addArc(center: center, radius: r, startAngle: .degrees(270 + a * 61),
                                endAngle: .degrees(270 + b * 61), clockwise: false)
                    return path
                }
                func point(_ value: Double, _ radius: CGFloat) -> CGPoint {
                    let angle = value * 61 * .pi / 180
                    return CGPoint(x: center.x + radius * CGFloat(sin(angle)),
                                   y: center.y - radius * CGFloat(cos(angle)))
                }
                ctx.stroke(arc(-1,1), with: .color(deep), style: StrokeStyle(lineWidth: 32, lineCap: .round))
                ctx.stroke(arc(-1,1), with: .color(.orange), style: StrokeStyle(lineWidth: 22, lineCap: .round))
                ctx.stroke(arc(-0.63,0.63), with: .color(gold), lineWidth: 22)
                ctx.stroke(arc(-Swing.sweetSpot,Swing.sweetSpot), with: .color(lime), lineWidth: 22)
                for tick in -10...10 {
                    let n = Double(tick) / 10
                    var line = Path()
                    line.move(to: point(n, r + 10))
                    line.addLine(to: point(n, r + (tick.isMultiple(of: 5) ? -5 : 4)))
                    ctx.stroke(line, with: .color(deep.opacity(0.66)), lineWidth: 2)
                }
                var pointer = Path()
                pointer.move(to: point(needle, r + 17))
                pointer.addLine(to: point(needle, r - 28))
                ctx.stroke(pointer, with: .color(deep), style: StrokeStyle(lineWidth: 11, lineCap: .round))
                ctx.stroke(pointer, with: .color(.white), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                let tip = point(needle, r - 28)
                ctx.fill(Path(ellipseIn: CGRect(x: tip.x - 6, y: tip.y - 6, width: 12, height: 12)), with: .color(.white))
            }
            Text(cancelled ? "Pull down" : assist ? "Release to hit" : "Release in green")
                .font(.system(size: 16, weight: .heavy)).padding(.horizontal, 14)
                .frame(height: 36).background(deep, in: Capsule())
        }
        .frame(height: 126)
    }
}

// Explicit shot time keeps the burst in sync during playback and instant replay.
struct FinishBurst: View {
    let result: Finish
    let time: Double
    let reduced: Bool

    private var tint: Color {
        switch result {
        case .complete: return .white
        case .par: return lime
        case .birdie: return .cyan
        case .eagle: return gold
        case .albatross: return .pink
        case .ace: return gold
        }
    }

    private var emblem: String {
        ["checkmark", "star.fill", "bird.fill", "medal.fill", "crown.fill", "trophy.fill"][result.rawValue]
    }

    private func fireworks(_ context: inout GraphicsContext, size: CGSize) {
        let count = result == .ace ? 5 : result == .albatross ? 3 : 2
        for i in 0..<count {
            let age = (time - 0.15 - Double(i) * 0.23) / 0.84
            guard age >= 0 && age < 1 else { continue }
            let anchor = CGPoint(x: size.width * (i.isMultiple(of: 2) ? 0.25 : 0.75),
                                 y: size.height * CGFloat([0.29, 0.24, 0.67, 0.64, 0.19][i]))
            let radius = min(size.width * 0.21, 95) * CGFloat(sqrt(age))
            var rays = Path()
            for k in 0..<16 {
                let angle = Double(k) * .pi / 8 + Double(i) * 0.2
                let x = CGFloat(cos(angle)) * radius
                let y = CGFloat(sin(angle)) * radius
                rays.move(to: CGPoint(x: anchor.x + x * 0.69, y: anchor.y + y * 0.69))
                rays.addLine(to: CGPoint(x: anchor.x + x, y: anchor.y + y))
            }
            let color = [gold, .cyan, lime, .pink, .white][i]
            context.stroke(rays, with: .color(color.opacity(1 - age)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
    }

    var body: some View {
        let t = max(0, time)
        let tier = result.rawValue
        let settle = unit(t / 0.29)
        let bounce = 1 - pow(1 - settle, 3) + sin(.pi * settle) * 0.18
        return ZStack {
            if !reduced && tier > 0 {
                Canvas { context, size in
                    if tier >= Finish.eagle.rawValue { fireworks(&context, size: size) }
                    let colors = [tint, .white, gold, lime, Color.cyan, Color.pink]
                    let center = CGPoint(x: size.width / 2, y: size.height * 0.45)
                    let radius = Double(min(size.width, size.height))
                    let count = 12 + tier * 16
                    for i in 0..<count {
                        let n = Double(i)
                        let angle = n * 2.39996
                        let age = t - Double(i % 5) * 0.025 - (tier > 2 && i.isMultiple(of: 3) ? 0.32 : 0)
                        guard age >= 0 && age < 1.75 else { continue }
                        let speed = radius * (0.27 + 0.027 * Double(i % 9))
                        let distance = speed * (1 - exp(-age * 3))
                        let dx = distance * cos(angle)
                        let dy = distance * sin(angle) - 110 * age + 175 * age * age
                        var particle = context
                        particle.opacity = unit((1.75 - age) * 1.6)
                        particle.translateBy(x: center.x + CGFloat(dx), y: center.y + CGFloat(dy))
                        particle.rotate(by: .radians(angle + age * 6))
                        let confetti = CGRect(x: -3, y: -6, width: 6, height: 12)
                        particle.fill(Path(roundedRect: confetti, cornerRadius: 2),
                                      with: .color(colors[i % min(tier+2, colors.count)]))
                    }
                }
            }
            VStack(spacing: 8) {
                if result == .ace {
                    Text("ACE").font(.headline.bold()).tracking(6).foregroundStyle(gold)
                }
                HStack(spacing: 8) {
                    ForEach(0..<max(1, tier), id: \.self) { i in
                        Image(systemName: i == tier/2 ? emblem : "star.fill")
                            .font(.system(size: i == tier/2 ? 42 : 24, weight: .black))
                            .foregroundStyle(tint)
                    }
                }
                Text(result.title.uppercased())
                    .font(.system(size: 44, weight: .black, design: .rounded))
                    .italic().lineLimit(1).minimumScaleFactor(0.48)
                    .foregroundStyle(.white)
            }
            .padding(.vertical, 20).padding(.horizontal, 24)
            .background {
                RoundedRectangle(cornerRadius: 32).fill(deep.opacity(0.96))
                    .overlay(RoundedRectangle(cornerRadius: 32).strokeBorder(tint, lineWidth: 4))
                    .shadow(color: tint.opacity(0.7), radius: 12)
            }
            .rotationEffect(.degrees(reduced ? 0 : -4))
            .scaleEffect(reduced ? 1 : bounce)
            .padding(.horizontal, 22)
            .offset(y: -30)
        }
        .allowsHitTesting(false)
    }
}
