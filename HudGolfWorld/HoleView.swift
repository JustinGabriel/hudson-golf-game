import SwiftUI
import UIKit

private let pine = Color(red: 0.025, green: 0.19, blue: 0.18)
private let deep = Color(red: 0.017, green: 0.12, blue: 0.14)
private let lime = Color(red: 0.79, green: 0.97, blue: 0.42)
private let gold = Color(red: 1, green: 0.8, blue: 0.27)
private let cream = Color(red: 1, green: 0.98, blue: 0.94)
private let roundKey = "calmBeach.v1"

private func meters(_ length: Double) -> String {
    String(format: length < 10 ? "%.1f m" : "%.0f m", length)
}

private func now() -> Double { ProcessInfo.processInfo.systemUptime }

private struct Playback {
    let shot: Shot
    let began: Double
}

private enum Touch {
    case aim(Aim)
    case pull(began: Double, amount: Double)
}

struct HoleView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("limeStripe") private var stripe = false
    @AppStorage("timingAssist") private var assist = false
    @State private var round: Round = {
        guard let data = UserDefaults.standard.data(forKey: roundKey),
              let saved = try? JSONDecoder().decode(Round.self, from: data) else { return Round() }
        return saved
    }()
    @State private var aim = Aim()
    @State private var touch: Touch?
    @GestureState private var dragging = false
    @State private var flight: Playback?
    @State private var paused = false
    @State private var lastWater = false

    private var pulling: Bool {
        if case .pull = touch { return true }
        return false
    }

    private var pull: Double {
        if case let .pull(_, amount) = touch { return amount }
        return Swing.targetPull
    }

    private func needle(_ time: Double) -> Double {
        guard !assist, case let .pull(began, _) = touch else { return 0 }
        return Swing.needle(elapsed: time - began)
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: flight == nil && !pulling)) { _ in
                let time = now()
                let elapsed = time - (flight?.began ?? time)
                let start = flight?.shot.points.first ?? round.ball
                ZStack {
                    CourseView(start: start, aim: aim, pull: pulling ? max(pull, 0.01) : Swing.targetPull,
                               flight: flight?.shot, elapsed: elapsed, reduced: reduced)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                    if let flight {
                        playback(flight.shot, time: elapsed)
                    } else if round.finished {
                        scorecard
                    } else if paused {
                        settings
                    } else {
                        controls(geo.size, time: time)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .fontDesign(.rounded)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .foregroundStyle(.white)
        .background(Color.cyan.ignoresSafeArea())
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { touch = nil }
        }
        .onChange(of: dragging) { _, active in
            if !active { touch = nil }
        }
        .task(id: flight?.began) {
            guard let flight else { return }
            let remaining = flight.shot.endTime - (now() - flight.began)
            try? await Task.sleep(for: .seconds(max(0, remaining)))
            guard !Task.isCancelled else { return }
            finishPlayback()
        }
    }

    // Drag the course to change the destination. Drag from the ball or the
    // lower panel to swing. Latch the mode until the finger lifts.
    private func gesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                if touch == nil {
                    if value.startLocation.y < size.height * 0.49 {
                        touch = .aim(aim)
                    } else {
                        touch = .pull(began: now(), amount: 0)
                    }
                }
                switch touch {
                case .aim(let origin):
                    aim = origin.moved(horizontal: Double(value.translation.width / size.width),
                                       vertical: Double(value.translation.height / size.height))
                case let .pull(began, previous):
                    let amount = pullAmount(value, size)
                    if previous < 0.58 && amount >= 0.58 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    touch = .pull(began: began, amount: amount)
                case nil: break
                }
            }
            .onEnded { value in
                defer { touch = nil }
                guard pulling else { return }
                let amount = pullAmount(value, size)
                guard amount >= Swing.cancelBelow else { return }
                strike(amount: amount, timing: needle(now()))
            }
    }

    private func pullAmount(_ value: DragGesture.Value, _ size: CGSize) -> Double {
        Swing.pull(distance: Double(value.translation.height),
                   startY: Double(value.startLocation.y), height: Double(size.height))
    }

    private func strike(amount: Double, timing: Double) {
        guard flight == nil, !paused, !round.finished else { return }
        let shot = Shot(start: round.ball, aim: aim, pull: amount, needle: timing)
        lastWater = false
        flight = Playback(shot: shot, began: now())
        round.record(shot)
        save()
        UIImpactFeedbackGenerator(style: shot.points[0].putt ? .soft : .medium).impactOccurred()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(round) {
            UserDefaults.standard.set(data, forKey: roundKey)
        }
    }

    private func finishPlayback() {
        guard let flight else { return }
        lastWater = flight.shot.water
        self.flight = nil
        aim = Aim()
        if round.finished { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    private func restart() {
        round.restart()
        save()
        aim = Aim()
        lastWater = false
        paused = false
        touch = nil
    }

    @ViewBuilder private func controls(_ size: CGSize, time: Double) -> some View {
        let ball = round.ball
        let length = Swing.distance(from: ball, aim: aim, pull: pull)
        let compact = size.height < 670
        ZStack {
            Color.clear.contentShape(Rectangle())
                .gesture(gesture(size))
                .accessibilityElement()
                .accessibilityLabel("Swing " + ball.club + " at suggested power")
                .accessibilityHint("Double tap for a straight shot")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { strike(amount: Swing.targetPull, timing: 0) }
            VStack(spacing: 10) {
                header
                if lastWater && touch == nil {
                    tag("Water  •  +1 penalty", icon: "water.waves")
                }
                Spacer()
                swingPanel(distance: length, compact: compact)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compact ? 6 : 10)
            .frame(maxWidth: 660)
            if pulling {
                TimingRail(needle: needle(time), assist: assist, cancelled: pull < Swing.cancelBelow)
                    .frame(width: min(360, size.width - 42))
                    .position(x: size.width / 2, y: size.height * 0.40)
                    .allowsHitTesting(false)
            } else {
                Image(systemName: "chevron.down.2")
                    .font(.system(size: 21, weight: .black))
                    .shadow(color: pine, radius: 2, y: 2)
                    .position(x: size.width / 2, y: size.height * 0.655)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if aim != Aim() && !pulling {
                Button { aim = Aim() } label: {
                    Image(systemName: "scope").font(.title2.bold()).frame(width: 46, height: 46)
                        .background(pine, in: Circle())
                }
                .position(x: size.width - 40, y: size.height * 0.56)
                .accessibilityLabel("Reset aim")
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "sun.horizon.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(pine)
                    .frame(width: 39, height: 39)
                    .background(gold, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("HAWAII   /   01").font(.system(size: 10, weight: .black)).tracking(1.2)
                        .foregroundStyle(lime)
                    Text("Calm Beach").font(.system(size: 18, weight: .heavy))
                }
                Spacer(minLength: 1)
                VStack(spacing: 2) {
                    Text("PAR 3").font(.system(size: 11, weight: .black)).foregroundStyle(lime)
                    Text("Shot \(round.strokes + 1)").font(.system(size: 15, weight: .bold))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.leading, 9).padding(.trailing, 16).frame(height: 57)
            .background(pine.opacity(0.95), in: Capsule())
            Button { paused = true; touch = nil } label: {
                Image(systemName: "pause.fill").font(.system(size: 18, weight: .heavy))
                    .frame(width: 49, height: 49).background(pine, in: Circle())
            }
            .disabled(pulling)
            .accessibilityLabel("Pause and settings")
        }
        .shadow(color: deep.opacity(0.22), radius: 6, y: 4)
    }

    private func swingPanel(distance: Double, compact: Bool) -> some View {
        VStack(spacing: compact ? 7 : 11) {
            HStack {
                Label(meters(round.ball.toCup), systemImage: "flag.fill")
                    .foregroundStyle(lime)
                Spacer()
                Text(round.ball.club + "  ·  " + meters(distance))
                    .monospacedDigit()
            }
            .font(.system(size: 16, weight: .heavy))
            if pulling {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(gold).frame(width: geo.size.width * CGFloat(pull))
                        RoundedRectangle(cornerRadius: 5)
                            .fill(lime.opacity(0.75))
                            .frame(width: geo.size.width * 0.20)
                            .offset(x: geo.size.width * 0.58)
                        Capsule().fill(.white).frame(width: 5, height: 26)
                            .offset(x: (geo.size.width - 5) * CGFloat(pull))
                    }.frame(height: 14)
                }.frame(height: 24)
                Text(pull < Swing.cancelBelow ? "Let go to cancel" :
                    (pull < 0.58 ? "Pull a little more" : (pull > 0.78 ? "Extra power" : "Target power")))
                    .font(.headline.bold())
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(round.ball.putt ? "Pull down to putt" : "Pull down to swing")
                }
                .font(.system(size: compact ? 18 : 21, weight: .black))
                .foregroundStyle(deep)
                .frame(maxWidth: .infinity).frame(height: compact ? 38 : 46)
                .background(lime, in: Capsule())
                Text("Drag the course to aim  •  Pull from the ball")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, compact ? 10 : 16)
        .frame(maxWidth: 405)
        .background(LinearGradient(colors: [pine, deep], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.22)))
        .shadow(color: deep.opacity(0.24), radius: 9, y: 5)
    }

    private func tag(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.headline.bold())
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(pine, in: Capsule())
    }

    private func playback(_ shot: Shot, time: Double) -> some View {
        let ball = shot.position(time)
        return VStack {
            if time < 1 && shot.error == 0 {
                tag("Perfect timing!", icon: "sparkles").foregroundStyle(lime)
            } else if shot.water && time >= shot.duration {
                tag("Splash!", icon: "water.waves")
            } else {
                tag(meters(ball.toCup) + " to go", icon: "flag.fill")
            }
            Spacer()
            Button(action: finishPlayback) {
                tag("Skip", icon: "forward.end.fill")
            }
        }
        .padding(.vertical, 18)
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.headline.bold())
                .foregroundStyle(deep)
                .frame(maxWidth: .infinity).frame(height: 51)
                .background(lime, in: Capsule())
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            deep.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16, content: content)
                .padding(22)
                .frame(maxWidth: 370)
                .background(pine, in: RoundedRectangle(cornerRadius: 30))
                .shadow(radius: 18)
                .padding(16)
        }
    }

    private var settings: some View {
        panel {
            Text("Calm Beach").font(.title.bold())
            Text("Drag the course to aim. Pull down from the ball, then release when the pointer is in the green. Slide back up to cancel.")
                .multilineTextAlignment(.center).font(.subheadline)
            Toggle("Timing help", isOn: $assist).tint(.green).font(.headline)
            HStack {
                outfit(false, title: "Forest Green")
                outfit(true, title: "Lime Stripe")
            }
            action("Resume", icon: "play.fill") { paused = false }
            Button("Restart hole", action: restart).font(.headline).frame(minHeight: 42)
        }
    }

    private func outfit(_ striped: Bool, title: String) -> some View {
        Button { stripe = striped } label: {
            VStack {
                Golfer(striped: striped, height: 112)
                Text(title).font(.system(size: 14, weight: .bold))
            }
            .padding(8).frame(maxWidth: .infinity)
            .foregroundStyle(pine).background(cream, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(stripe == striped ? lime : .clear, lineWidth: 4))
        }.accessibilityAddTraits(stripe == striped ? .isSelected : [])
    }

    private var scorecard: some View {
        panel {
            Text("HAWAII   /   CALM BEACH").font(.caption.bold()).tracking(2).foregroundStyle(lime)
            Golfer(striped: stripe, height: 162)
                .padding(.horizontal, 26).background(cream, in: RoundedRectangle(cornerRadius: 24))
            Text(round.title).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.7)
            HStack {
                stat("STROKES", round.strokes)
                stat("PAR", 3)
                stat("BEST", round.best ?? round.strokes)
            }
            action("Play again", icon: "arrow.clockwise", perform: restart)
        }
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        VStack {
            Text(title).font(.caption.bold()).foregroundStyle(lime)
            Text(String(value)).font(.title.bold())
        }.frame(maxWidth: .infinity)
    }
}

private struct Golfer: View {
    let striped: Bool
    let height: CGFloat
    var body: some View {
        let width = height * 4 / 9
        Image("Golfers").resizable()
            .frame(width: width * 4, height: height)
            .offset(x: striped ? -width : 0)
            .frame(width: width, height: height, alignment: .leading)
            .clipped().accessibilityHidden(true)
    }
}

private struct TimingRail: View {
    let needle: Double
    let assist: Bool
    let cancelled: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(cancelled ? "Pull down" : (assist ? "Release to hit" : "Release in green"))
                .font(.headline.bold())
            GeometryReader { geo in
                ZStack {
                    Capsule().fill(.orange)
                    Rectangle().fill(gold).frame(width: geo.size.width * 0.66)
                    Rectangle().fill(lime).frame(width: geo.size.width * CGFloat(Swing.sweetSpot))
                    Image(systemName: "scope").font(.system(size: 14, weight: .black)).foregroundStyle(deep)
                    Capsule().fill(.white).frame(width: 7, height: 32)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .offset(x: (geo.size.width - 7) * 0.5 * CGFloat(needle))
                }.frame(height: 20)
            }.frame(height: 24)
        }
        .padding(16)
        .background(deep.opacity(0.94), in: RoundedRectangle(cornerRadius: 22))
    }
}
