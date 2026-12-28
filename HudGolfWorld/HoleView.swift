import SwiftUI
import UIKit

private func now() -> Double { ProcessInfo.processInfo.systemUptime }

private struct Playback {
    let shot: Shot
    let began: Double
    let replay: Bool
}

private enum Touch {
    case aim(Aim)
    case pull(Swing)
}

struct HoleView: View {
    @Binding var tour: Tour
    let onExit: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("limeStripe") private var stripe = false
    @AppStorage("timingAssist") private var assist = false
    @State private var aim = Aim()
    @State private var touch: Touch?
    @GestureState private var dragging = false
    @State private var flight: Playback?
    @State private var highlight: Shot?
    @State private var paused = false
    @State private var lastWater = false
    @State private var scouting = false
    @State private var justOpened: World?

    private var round: Round { tour.round }

    private var swing: Swing? {
        if case let .pull(swing) = touch { return swing }
        return nil
    }

    private var aerial: Bool {
        guard !round.ball.putt, swing == nil, flight == nil else { return false }
        if case .aim = touch { return true }
        return scouting
    }

    private func needle(_ time: Double) -> Double {
        assist ? 0 : (swing?.needle(at: time) ?? 0)
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: flight == nil && swing == nil)) { _ in
                frame(geo.size, time: now())
            }
        }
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

    private func frame(_ size: CGSize, time: Double) -> some View {
        let elapsed = time - (flight?.began ?? time)
        let start = flight?.shot.points.first ?? round.ball
        return ZStack {
            CourseView(start: start, aim: aim, hole: round.hole, wind: round.wind,
                       aiming: aerial, pulling: swing != nil, flight: flight?.shot,
                       elapsed: elapsed, reduced: reduced)
                .id(round.hole.code)
                .ignoresSafeArea().allowsHitTesting(false)
            if let flight {
                playback(flight, time: elapsed)
            } else if round.finished {
                scorecard
            } else if paused {
                settings
            } else {
                controls(size, time: time)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // Latch the mode until the finger lifts, even across the middle of the screen.
    private func gesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                if touch == nil {
                    if value.startLocation.y < size.height * 0.49 {
                        touch = .aim(aim)
                    } else {
                        scouting = false
                        touch = .pull(Swing(at: now()))
                    }
                }
                switch touch {
                case .aim(let origin):
                    aim = origin.moved(horizontal: Double(value.translation.width / size.width),
                                       vertical: round.ball.putt ? 0 : Double(value.translation.height / size.height))
                case .pull(var active):
                    active.update(pullAmount(value, size), at: now())
                    touch = .pull(active)
                case nil: break
                }
            }
            .onEnded { value in
                defer { touch = nil }
                guard swing != nil else { return }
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
        let shot = Shot(start: round.ball, aim: aim, pull: amount, needle: timing,
                        hole: round.hole, wind: round.wind)
        scouting = false
        lastWater = false
        highlight = shot.highlight ? shot : nil
        flight = Playback(shot: shot, began: now(), replay: false)
        let previous = tour.unlocked
        tour.record(shot)
        justOpened = previous < tour.unlocked ? tour.next : nil
        tour.save()
        UIImpactFeedbackGenerator(style: shot.points[0].putt ? .soft : .medium).impactOccurred()
    }

    private func replay() {
        guard let highlight, flight == nil, touch == nil else { return }
        flight = Playback(shot: highlight, began: now(), replay: true)
    }

    private func finishPlayback() {
        guard let flight else { return }
        self.flight = nil
        guard !flight.replay else { return }
        lastWater = flight.shot.water
        aim = Aim()
        if round.finished { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    private func resetControls() {
        tour.save()
        aim = Aim()
        lastWater = false
        paused = false
        touch = nil
        scouting = false
        highlight = nil
        justOpened = nil
    }

    @ViewBuilder private func controls(_ size: CGSize, time: Double) -> some View {
        let compact = size.height < 670
        ZStack {
            Color.clear.contentShape(Rectangle())
                .gesture(gesture(size))
                .accessibilityElement()
                .accessibilityLabel("Swing " + round.ball.club(round.hole))
                .accessibilityHint("Double tap for a straight shot")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { strike(amount: 0.8, timing: 0) }
            VStack(spacing: 8) {
                header
                HStack(spacing: 8) {
                    if !round.ball.putt { windGauge }
                    Spacer(minLength: 0)
                    if highlight != nil && touch == nil && !aerial {
                        Button(action: replay) { tag("Replay", icon: "gobackward") }
                    }
                }
                if lastWater && touch == nil {
                    tag(round.world.hazard + "  ·  +1 penalty", icon: round.world == .crater ? "flame.fill" : "water.waves")
                }
                Spacer()
                swingPanel(compact: compact).allowsHitTesting(false)
            }
            .padding(.horizontal, 14).padding(.vertical, compact ? 6 : 10)
            .frame(maxWidth: 660)
            if let swing {
                TimingRail(needle: needle(time), assist: assist, cancelled: swing.amount < Swing.cancelBelow)
                    .frame(width: min(360, size.width - 42))
                    .position(x: size.width / 2, y: size.height * 0.40)
                    .allowsHitTesting(false)
            } else {
                if !aerial {
                    Image(systemName: "chevron.down.2")
                        .font(.system(size: 21, weight: .black))
                        .shadow(color: pine, radius: 2, y: 2)
                        .position(x: size.width / 2, y: size.height * 0.655)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                VStack(spacing: 10) {
                    if !round.ball.putt {
                        tool(scouting: scouting, icon: scouting ? "figure.golf" : "map.fill",
                             title: scouting ? "Back to ball" : "Look from above") { scouting.toggle() }
                    }
                    if aim != Aim() {
                        tool(scouting: false, icon: "scope", title: "Reset aim") { aim = Aim() }
                    }
                }
                .position(x: size.width - 40, y: size.height * 0.52)
            }
        }
    }

    private func tool(scouting: Bool, icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3.bold()).frame(width: 46, height: 46)
                .foregroundStyle(scouting ? deep : .white)
                .background(scouting ? lime : pine, in: Circle())
        }
        .accessibilityLabel(title)
    }

    private var windGauge: some View {
        let heading = round.ball.bearing + (aerial ? 0 : aim.turn * 0.7)
        return HStack(spacing: 8) {
            Image(systemName: "arrow.up").rotationEffect(.radians(round.wind.heading - heading))
                .font(.headline.bold()).foregroundStyle(deep)
                .frame(width: 28, height: 28).background(cream, in: Circle())
            Text("\(round.wind.mph) mph").font(.subheadline.bold())
        }
        .padding(.leading, 6).padding(.trailing, 13).frame(height: 40)
        .background(pine, in: Capsule()).allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: round.world.symbol)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(pine)
                    .frame(width: 39, height: 39)
                    .background(gold, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(round.world.name.uppercased())  /  \(round.hole.index + 1) OF \(round.length)").font(.system(size: 10, weight: .black)).tracking(1.2)
                        .foregroundStyle(lime)
                    Text(round.hole.name).font(.system(size: 18, weight: .heavy))
                }
                Spacer(minLength: 1)
                VStack(spacing: 2) {
                    Text("PAR \(round.hole.par)").font(.system(size: 11, weight: .black)).foregroundStyle(lime)
                    Text("Shot \(round.strokes + 1)").font(.system(size: 15, weight: .bold))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.leading, 9).padding(.trailing, 16).frame(height: 57)
            .background {
                Capsule().fill(pine.opacity(0.95))
                    .shadow(color: deep.opacity(0.22), radius: 6, y: 4)
            }
            .allowsHitTesting(false)
            Button { paused = true; touch = nil } label: {
                Image(systemName: "pause.fill").font(.system(size: 18, weight: .heavy))
                    .frame(width: 49, height: 49).background(pine, in: Circle())
                    .contentShape(Rectangle())
            }
            .disabled(touch != nil)
            .accessibilityLabel("Pause and settings")
            .accessibilityIdentifier("game.pause")
        }
    }

    private func swingPanel(compact: Bool) -> some View {
        VStack(spacing: compact ? 7 : 11) {
            HStack {
                Label(yards(round.ball.toCup), systemImage: "flag.fill").foregroundStyle(lime)
                Spacer()
                Text(round.ball.club(round.hole))
            }
            .font(.system(size: 16, weight: .heavy))
            if let swing {
                GeometryReader { geo in
                    let width = geo.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(gold).frame(width: width * CGFloat(swing.amount))
                        Capsule().fill(.white).frame(width: 5, height: 26)
                            .offset(x: (width - 5) * CGFloat(swing.amount))
                    }.frame(height: 14)
                }.frame(height: 24)
                Text(swing.amount < Swing.cancelBelow ? "Let go to cancel" : "Power")
                    .font(.headline.bold())
            } else {
                HStack(spacing: 8) {
                    Image(systemName: aerial ? "scope" : "arrow.down.circle.fill")
                    Text(aerial ? "Landing view" : (round.ball.putt ? "Pull down to putt" : "Pull down to swing"))
                }
                .font(.system(size: compact ? 18 : 21, weight: .black))
                .foregroundStyle(deep)
                .frame(maxWidth: .infinity).frame(height: compact ? 38 : 46)
                .background(lime, in: Capsule())
                Text(aerial ? "Ring shows first bounce at full power" :
                        (round.ball.putt ? "Read the line  •  Choose your power" : "Drag up top to aim  •  Pull from the ball"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, compact ? 10 : 16)
        .frame(maxWidth: 405)
        .background {
            RoundedRectangle(cornerRadius: 28)
                .fill(LinearGradient(colors: [pine, deep], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: deep.opacity(0.24), radius: 9, y: 5)
        }
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.22)))
    }

    private func tag(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.headline.bold())
            .padding(.horizontal, 15).frame(minHeight: 44)
            .background(pine, in: Capsule())
    }

    private func playback(_ play: Playback, time: Double) -> some View {
        let shot = play.shot
        let slow = shot.slowWindow?.contains(shot.simulationTime(time)) == true
        return VStack {
            if play.replay {
                tag("Instant replay", icon: "gobackward").foregroundStyle(gold)
            }
            if time >= shot.duration, shot.water {
                tag(round.world == .crater ? "Lava!" : "Splash!", icon: round.world.symbol)
            } else if time >= shot.duration, shot.holed {
                tag(round.title, icon: "flag.fill").foregroundStyle(lime)
            } else if slow {
                tag("Slow motion", icon: "slowmo").foregroundStyle(gold)
            } else if time >= shot.duration, shot.lipOut {
                tag("Lipped out!", icon: "arrow.turn.up.right")
            } else if time >= shot.duration, shot.slowWindow != nil {
                tag("So close!", icon: "scope")
            } else if time < 1 && shot.error == 0 {
                tag("Perfect timing!", icon: "sparkles").foregroundStyle(lime)
            } else {
                tag(yards(shot.position(time).toCup) + " to go", icon: "flag.fill")
            }
            Spacer()
            Button(action: finishPlayback) {
                tag("Skip", icon: "forward.end.fill")
            }
        }
        .padding(.vertical, 18)
    }

    private var settings: some View {
        MenuPanel {
            Text(round.hole.name).font(.title.bold())
            Text("Drag up top to aim. Pull down from the ball, then let go in the green. Slide back up to cancel.")
                .multilineTextAlignment(.center).font(.subheadline)
            SettingsOptions()
            PlayButton(title: "Resume", icon: "play.fill") { paused = false }
            Button {
                tour.restart()
                resetControls()
            } label: {
                Text("Restart hole").font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            exitButton
        }
    }

    private var exitButton: some View {
        Button(action: onExit) {
            Text("Save & exit").font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("game.exit")
    }

    private var scorecard: some View {
        MenuPanel {
            Text("\(round.world.name.uppercased())   /   \(round.hole.name.uppercased())")
                .font(.caption.bold()).tracking(1.2).foregroundStyle(lime)
            HStack(spacing: 18) {
                Golfer(striped: stripe, height: 110)
                    .padding(.horizontal, 14).background(cream, in: RoundedRectangle(cornerRadius: 20))
                VStack(alignment: .leading) {
                    Text(round.title).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    Text("\(round.strokes) \(round.strokes == 1 ? "shot" : "shots")  ·  Par \(round.hole.par)").font(.headline).foregroundStyle(lime)
                    if round.hole.code == 0, let best = tour.beachBest {
                        Text("Beach best  \(best)").font(.subheadline.bold())
                    }
                }
            }
            HStack(spacing: 3) {
                ForEach(0..<round.length, id: \.self) { i in
                    VStack(spacing: 5) {
                        Text("\(i + 1)").font(.caption.bold()).foregroundStyle(lime)
                        Text(i < round.scores.count ? String(round.scores[i]) : "–").font(.headline.bold())
                    }
                    .padding(.vertical, 6).frame(maxWidth: .infinity)
                    .background(deep, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            if round.complete, let best = tour.best(round.world, round.length) {
                Text("Total \(round.total)   ·   Par \(round.length * 4)   ·   Best \(best)")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                if let justOpened {
                    Label("\(justOpened.name) unlocked!", systemImage: "lock.open.fill")
                        .font(.headline.bold()).foregroundStyle(gold)
                }
            }
            if highlight != nil {
                Button(action: replay) { tag("Instant replay", icon: "gobackward").foregroundStyle(gold) }
            }
            if round.complete {
                PlayButton(title: "Main menu", icon: "house.fill", action: onExit)
                Button("Play this round again") {
                    let old = round
                    tour.start(old.world, length: old.length)
                    resetControls()
                }.font(.headline).frame(minHeight: 44)
            } else {
                PlayButton(title: "Next hole", icon: "arrow.right") {
                    tour.advance()
                    resetControls()
                }
                exitButton
            }
        }
    }
}

struct SettingsOptions: View {
    @AppStorage("limeStripe") private var stripe = false
    @AppStorage("timingAssist") private var assist = false

    var body: some View {
        HStack {
            outfit(false, title: "Forest Green")
            outfit(true, title: "Lime Stripe")
        }
        Toggle("Timing help", isOn: $assist).tint(.green).font(.headline)
        Text("Timing help keeps the pointer in the middle.")
            .font(.subheadline).multilineTextAlignment(.center)
    }

    private func outfit(_ striped: Bool, title: String) -> some View {
        Button { stripe = striped } label: {
            VStack {
                Golfer(striped: striped, height: 112)
                Text(title).font(.system(size: 14, weight: .bold))
            }
            .padding(8).frame(maxWidth: .infinity)
            .foregroundStyle(pine).background(cream, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(stripe == striped ? lime : .clear, lineWidth: 4).allowsHitTesting(false))
            .contentShape(Rectangle())
        }.accessibilityAddTraits(stripe == striped ? .isSelected : [])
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
            .clipped().allowsHitTesting(false).accessibilityHidden(true)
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
