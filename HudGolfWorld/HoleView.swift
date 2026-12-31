import SwiftUI
import UIKit

private func now() -> Double { ProcessInfo.processInfo.systemUptime }

struct Playback {
    static let windUp = 0.23
    let shot: Shot
    let began: Double
    let replay: Bool
    var computer = false
    var speed: Double { computer ? 1.6 : 1 }
    var duration: Double {
        let linger = shot.holed && !computer ? 2.35 : shot.endTime - shot.duration
        return (Self.windUp + shot.duration + linger) / speed
    }
    func time(at now: Double) -> Double { (now - began) * speed - Self.windUp }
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
    @State private var selectedClub: Club?

    private var round: Round { tour.round }
    private var club: Club {
        selectedClub ?? .recommended(at: round.activeBall, hole: round.hole)
    }
    private var waitingForComputer: Bool {
        phase == .active && flight == nil && !paused && round.computerTurn
    }

    private var swing: Swing? {
        if case let .pull(swing) = touch { return swing }
        return nil
    }

    private var aerial: Bool {
        guard !round.ball.putt, !round.computerTurn, !round.finished, swing == nil, flight == nil else { return false }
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
        .background(deep.ignoresSafeArea())
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { touch = nil }
        }
        .onChange(of: dragging) { _, active in
            if !active { touch = nil }
        }
        .task(id: flight?.began) {
            guard let flight else { return }
            let remaining = flight.duration - (now() - flight.began)
            try? await Task.sleep(for: .seconds(max(0, remaining)))
            guard !Task.isCancelled else { return }
            finishPlayback()
        }
        .task(id: waitingForComputer) {
            guard waitingForComputer else { return }
            try? await Task.sleep(for: .milliseconds(930))
            guard !Task.isCancelled, waitingForComputer, let shot = round.computerShot() else { return }
            play(shot, computer: true)
        }
    }

    private func map(for size: CGSize) -> CourseMap? {
        guard aerial else { return nil }
        let preview = Shot(start: round.ball, aim: aim, pull: 1, needle: 0, hole: round.hole,
                           wind: round.wind, guide: true, club: club)
        return CourseMap(hole: round.hole, shot: preview, size: size)
    }

    private func frame(_ size: CGSize, time: Double) -> some View {
        let elapsed = flight?.time(at: time) ?? 0
        let start = flight?.shot.points.first ?? round.activeBall
        let map = map(for: size)
        return ZStack {
            CourseView(start: start, aim: aim, hole: round.hole, wind: round.wind,
                       club: club, map: map, pull: swing?.amount,
                       isRival: flight?.computer ?? round.computerTurn, flight: flight?.shot,
                       elapsed: elapsed, reduced: reduced)
                .id(round.hole.code)
                .ignoresSafeArea(.container, edges: map == nil ? .all : [])
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
            if let map { OverheadGuide(map: map, hole: round.hole) }
            if let flight {
                playback(flight, time: elapsed)
            } else if round.holeComplete {
                scorecard
            } else if paused {
                settings
            } else if round.computerTurn, let opponent = round.opponent {
                VStack(spacing: 14) {
                    tag("\(opponent.level.mascot) \(opponent.level.rivalName)’s turn", icon: "figure.golf")
                    Text("Shot \(opponent.strokes+1) • \(club.name)").font(.headline)
                        .padding(10).background(deep, in: Capsule())
                    Spacer()
                }.padding(.top)
            } else {
                controls(size, time: time, map: map)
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
                    if scouting || value.startLocation.y < size.height * 0.49 {
                        touch = .aim(aim)
                    } else {
                        scouting = false
                        touch = .pull(Swing(at: now()))
                    }
                }
                switch touch {
                case .aim(let origin):
                    let horizontal = Double(value.translation.width / max(1, size.width))
                    let vertical = Double(value.translation.height / max(1, size.height))
                    let across = size.width > size.height && !round.ball.putt
                    aim = origin.moved(horizontal: across ? vertical : horizontal,
                                       vertical: round.ball.putt ? 0 : (across ? -horizontal : vertical))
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
        guard flight == nil, !paused, !round.finished, !round.computerTurn else { return }
        let shot = Shot(start: round.ball, aim: aim, pull: amount, needle: timing,
                        hole: round.hole, wind: round.wind, club: club)
        scouting = false
        lastWater = false
        highlight = shot.highlight ? shot : nil
        play(shot, computer: false)
    }

    private func play(_ shot: Shot, computer: Bool) {
        flight = Playback(shot: shot, began: now(), replay: false, computer: computer)
        selectedClub = nil
        let previous = tour.unlocked
        tour.record(shot)
        justOpened = previous < tour.unlocked ? tour.next : nil
        tour.save()
        if !computer {
            let style: UIImpactFeedbackGenerator.FeedbackStyle = shot.club == .putter ? .soft : (shot.club == .driver ? .heavy : .medium)
            let impact = UIImpactFeedbackGenerator(style: style)
            impact.prepare()
            let began = flight?.began
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Playback.windUp))
                if flight?.began == began { impact.impactOccurred() }
            }
        }
    }

    private func replay() {
        guard let highlight, flight == nil, touch == nil else { return }
        flight = Playback(shot: highlight, began: now(), replay: true)
    }

    private func finishPlayback() {
        guard let flight else { return }
        self.flight = nil
        guard !flight.replay, !flight.computer else { return }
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
        selectedClub = nil
        justOpened = nil
    }

    @ViewBuilder private func controls(_ size: CGSize, time: Double, map: CourseMap?) -> some View {
        let compact = size.height < 670
        ZStack {
            Color.clear.contentShape(Rectangle())
                .gesture(gesture(size))
                .accessibilityElement()
                .accessibilityLabel("Swing " + club.name)
                .accessibilityHint("Double tap for a straight shot")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { strike(amount: 0.8, timing: 0) }
            VStack(spacing: 8) {
                header
                HStack(spacing: 8) {
                    if !round.ball.putt { windGauge(heading: map?.rig.heading) }
                    clubSelector
                    Spacer(minLength: 0)
                    if highlight != nil && touch == nil && !aerial {
                        Button(action: replay) {
                            Image(systemName: "gobackward").font(.headline.bold()).frame(width: 44, height: 44)
                                .background(pine, in: Circle()).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Replay")
                    }
                }
                if lastWater && touch == nil && !aerial {
                    tag(round.world.hazard + "  ·  +1 penalty", icon: round.world == .crater ? "flame.fill" : "water.waves")
                }
                Spacer()
                if scouting {
                    PlayButton(title: "Back to ball", icon: "figure.golf") { scouting = false }
                        .frame(maxWidth: 340).accessibilityIdentifier("map.close")
                    Text("Ring = first bounce   •   Dots = roll").font(.subheadline.bold())
                        .padding(8).background(deep, in: Capsule())
                } else {
                    swingPanel(compact: compact).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, compact ? 6 : 10)
            .frame(maxWidth: 660)
            if let swing {
                TimingArc(needle: needle(time), assist: assist, cancelled: swing.amount < Swing.cancelBelow)
                    .frame(width: min(320, size.width - 42))
                    .position(x: size.width / 2, y: size.height * 0.385)
                    .allowsHitTesting(false)
            } else {
                if !aerial && !round.ball.putt {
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
                            .accessibilityIdentifier("game.map")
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

    private func windGauge(heading: Double?) -> some View {
        let heading = heading ?? (round.ball.bearing + aim.turn * 0.7)
        return HStack(spacing: 8) {
            Image(systemName: "arrow.up").rotationEffect(.radians(round.wind.heading - heading))
                .font(.headline.bold()).foregroundStyle(deep)
                .frame(width: 28, height: 28).background(cream, in: Circle())
            Text("\(round.wind.mph) mph").font(.subheadline.bold())
        }
        .padding(.leading, 6).padding(.trailing, 13).frame(height: 40)
        .background(pine, in: Capsule()).allowsHitTesting(false)
    }

    private var clubSelector: some View {
        let available = [Club.driver, .iron, .wedge, .putter].filter {
            $0.available(at: round.ball, hole: round.hole)
        }
        return Menu {
            ForEach(available, id: \.rawValue) { choice in
                Button {
                    selectedClub = choice
                    aim.adjustment = 0
                } label: {
                    Label(choice.name + " • " + choice.description,
                          systemImage: choice == club ? "checkmark.circle.fill" : "circle")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "figure.golf").foregroundStyle(lime)
                Text(club.name).lineLimit(1).minimumScaleFactor(0.75)
                if available.count > 1 {
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(lime)
                }
            }
            .font(.subheadline.bold()).padding(.horizontal, 12).frame(height: 44)
            .background(deep, in: Capsule()).contentShape(Capsule())
        }
        .disabled(available.count <= 1 || touch != nil)
        .accessibilityLabel("Club, " + club.name)
        .accessibilityIdentifier("game.club")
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

    private var lieName: String {
        if round.ball.putt { return "Green" }
        if golf_surface(round.hole.code, round.ball) == GolfSand { return "Bunker" }
        return round.ball.distance(to: round.hole.tee) < 0.01 ? "Tee" : "Fairway"
    }

    private func swingPanel(compact: Bool) -> some View {
        VStack(spacing: compact ? 7 : 11) {
            HStack {
                Label(yards(round.ball.toCup), systemImage: "flag.fill").foregroundStyle(lime)
                Spacer()
                if let rival = round.opponent {
                    Text("You \(round.strokes)  •  \(rival.level.mascot) \(rival.strokes)")
                } else {
                    Text(lieName).font(.subheadline.bold())
                }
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
        return ZStack {
            VStack(spacing: 10) {
                if play.replay {
                    tag("Instant replay", icon: "gobackward").foregroundStyle(gold)
                } else if play.computer, let rival = round.opponent {
                    tag("\(rival.level.mascot) \(rival.level.rivalName)  •  \(shot.club.name)", icon: "figure.golf")
                }
                feedback(play, time: time)
                Spacer()
                Button(action: finishPlayback) {
                    tag("Skip", icon: "forward.end.fill").contentShape(Capsule())
                }.accessibilityIdentifier("shot.skip")
            }
            .padding(.vertical, 18)
            if !play.computer && shot.holed && time >= shot.duration {
                FinishBurst(result: round.finish, time: time - shot.duration, reduced: reduced)
            }
        }
    }

    @ViewBuilder private func feedback(_ play: Playback, time: Double) -> some View {
        let shot = play.shot
        if time >= shot.duration {
            if shot.water {
                tag(round.world.hazard + "  •  +1 penalty", icon: round.world.symbol)
            } else if shot.holed {
                if play.computer, let rival = round.opponent {
                    tag(Finish(strokes: rival.strokes, par: round.hole.par).title, icon: "flag.fill").foregroundStyle(gold)
                }
            } else if shot.lipOut {
                tag("Lipped out!", icon: "arrow.turn.up.right")
            } else if shot.slowWindow != nil {
                tag("So close!", icon: "scope")
            } else if golf_surface(round.hole.code, shot.result.rest) == GolfSand {
                tag("Bunker", icon: "sun.dust.fill")
            } else {
                tag(yards(shot.result.rest.toCup) + " to go", icon: "flag.fill")
            }
        } else if shot.slowWindow?.contains(shot.simulationTime(time)) == true {
            tag("Slow motion", icon: "slowmo").foregroundStyle(gold)
        } else if time >= 0 && time < 1.05 && !play.computer {
            let perfect = shot.error == 0
            let title = perfect ? "Perfect strike!" : (shot.error < 0 ? "Left" : "Right")
            let icon = perfect ? "sparkles" : (shot.error < 0 ? "arrow.up.left" : "arrow.up.right")
            tag(title, icon: icon)
                .foregroundStyle(perfect ? lime : gold)
                .scaleEffect(reduced ? 1 : 1 + 0.18 * sin(.pi * unit(time / 0.32)))
        } else if time >= 0 {
            tag(yards(shot.position(time).toCup) + " to go", icon: "flag.fill")
        }
    }

    private var settings: some View {
        MenuPanel {
            Text(round.hole.name).font(.title.bold())
            Text("Drag up top to aim. Pull down from the ball, then let go in the green. Slide back up to cancel.")
                .multilineTextAlignment(.center).font(.subheadline)
            SettingsOptions()
            PlayButton(title: "Resume", icon: "play.fill") { paused = false }
            if !round.finished {
                Button {
                    tour.restart()
                    resetControls()
                } label: {
                    Text("Restart hole").font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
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

    private func matchSummary(_ rival: ComputerPlayer) -> some View {
        let you = round.complete ? round.total : round.strokes
        let them = round.complete ? rival.total : rival.strokes
        let stage = round.complete ? "round" : "hole"
        let verdict = you == them ? "Tied \(stage)!" :
            (you < them ? "You win the \(stage)!" : "\(rival.level.rivalName) wins the \(stage)")
        return VStack(spacing: 5) {
            HStack {
                Text("You  \(you)")
                Spacer()
                Text("\(rival.level.mascot) \(rival.level.rivalName)  \(them)").foregroundStyle(gold)
            }.font(.headline.bold())
            Text(verdict).font(.title3.bold()).foregroundStyle(lime)
            if !round.complete {
                Text("Round so far  •  You \(round.total)   \(rival.level.rivalName) \(rival.total)").font(.subheadline.bold())
            }
        }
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
                        if let rival = round.opponent {
                            Text(i < rival.scores.count ? String(rival.scores[i]) : "–")
                                .font(.headline.bold()).foregroundStyle(gold)
                        }
                    }
                    .padding(.vertical, 6).frame(maxWidth: .infinity)
                    .background(deep, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            if let rival = round.opponent {
                matchSummary(rival)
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
                    tour.start(old.world, length: old.length, difficulty: old.opponent?.level)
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
