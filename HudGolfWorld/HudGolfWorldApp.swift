import SwiftUI

@main
struct HudGolfWorldApp: App {
    var body: some Scene {
        WindowGroup {
            Clubhouse()
                .defaultAppStorage(.golfProfile)
                .preferredColorScheme(.light)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

let pine = Color(red: 0.025, green: 0.19, blue: 0.18)
let deep = Color(red: 0.017, green: 0.12, blue: 0.14)
let lime = Color(red: 0.79, green: 0.97, blue: 0.42)
let gold = Color(red: 1, green: 0.8, blue: 0.27)
let cream = Color(red: 1, green: 0.98, blue: 0.94)

// The adventure illustration is a triptych. Crop inside the appropriate
// panel before filling the card so a neighboring world never peeks through.
struct WorldArt: View {
    let world: World

    var body: some View {
        GeometryReader { geo in
            let coast = world == .beach
            let panels: CGFloat = coast ? 1 : 3
            let ratio = 1672 / (941 * panels)
            let w = max(geo.size.width, geo.size.height * ratio) * 1.02
            let h = w / ratio
            let index = CGFloat(max(0, world.rawValue - 1))
            let focus: CGFloat = coast ? 0.48 : 0.27
            Image(coast ? "Coast" : "Adventure")
                .resizable()
                .frame(width: panels * w, height: h)
                .offset(x: -index * w)
                .frame(width: w, height: h, alignment: .leading)
                .position(x: geo.size.width / 2, y: h / 2 - (h - geo.size.height) * focus)
        }
        // Clipping changes the pixels but leaves the oversized illustration's
        // hit area intact. Only the control displaying it should receive taps.
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PlayButton: View {
    let title: String
    let icon: String
    var primary = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 19, weight: .black)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(primary ? deep : .white)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background {
                    Capsule().fill(primary ? lime : pine)
                        .shadow(color: deep.opacity(0.6), radius: 0, y: 4)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1.5))
                        .allowsHitTesting(false)
                }
                .contentShape(Capsule())
        }
    }
}

struct MenuPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content

    private var card: some View {
        VStack(spacing: 14, content: content)
            .padding(20)
            .frame(maxWidth: 410)
            .background {
                RoundedRectangle(cornerRadius: 30).fill(pine)
                    .shadow(color: deep.opacity(0.55), radius: 18)
                    .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(.white.opacity(0.16)))
                    .allowsHitTesting(false)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        ZStack {
            deep.opacity(0.55).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                card.fixedSize(horizontal: false, vertical: true)
                ScrollView { card }
            }
        }
    }
}

private struct Clubhouse: View {
    private enum Page: Equatable {
        case home, worlds, setup(World), golfer, instructions, game
    }
    @State private var tour = Tour.restore()
    @State private var page = Page.home
    @State private var length = 3
    @State private var difficulty: Difficulty?
    @State private var replace = false

    var body: some View {
        ZStack {
            if page == .game {
                HoleView(tour: $tour) { page = .home }
            } else {
                WorldArt(world: .beach).ignoresSafeArea()
                switch page {
                case .home: home
                case .worlds: worlds
                case .setup(let world): setup(world)
                case .golfer:
                    MenuPanel {
                        Text("My golfer").font(.largeTitle.bold())
                        SettingsOptions()
                        PlayButton(title: "Done", icon: "checkmark") { page = .home }
                    }
                case .instructions: instructions
                case .game: EmptyView()
                }
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var home: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 630
            let size = min(geo.size.width * 0.165, geo.size.height * 0.088, 95)
            VStack(spacing: compact ? 10 : 16) {
                Spacer(minLength: 0)
                VStack(spacing: -size * 0.22) {
                    Text("HUD GOLF").font(.system(size: size, weight: .black))
                        .tracking(-size * 0.06).foregroundStyle(cream)
                    Text("WORLD").font(.system(size: size * 1.23, weight: .black))
                        .tracking(-size * 0.055).foregroundStyle(lime)
                }
                .italic().lineLimit(1).minimumScaleFactor(0.75)
                .shadow(color: deep, radius: 0, y: 5)
                .shadow(color: deep, radius: 2, y: 1)
                .shadow(color: deep.opacity(0.6), radius: 10, y: 7)
                .rotationEffect(.degrees(-5))
                .accessibilityElement(children: .ignore).accessibilityLabel("Hud Golf World")
                Spacer(minLength: 4)
                if tour.canResume {
                    PlayButton(title: "Continue \(tour.round.world.name)  ·  \(tour.round.hole.index+1)/\(tour.round.length)",
                               icon: "play.fill") { page = .game }
                        .accessibilityIdentifier("menu.continue")
                }
                PlayButton(title: tour.canResume ? "Choose world" : "Play golf",
                           icon: tour.canResume ? "globe.americas.fill" : "play.fill",
                           primary: !tour.canResume) { page = .worlds }
                    .accessibilityIdentifier("menu.worlds")
                HStack(spacing: 10) {
                    shortcut("My golfer", icon: "tshirt.fill", page: .golfer)
                    shortcut("How to play", icon: "questionmark.circle.fill", page: .instructions)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, compact ? 8 : 24)
            .frame(maxWidth: 450).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinearGradient(colors: [.clear, .clear, deep.opacity(0.78)],
                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
    }

    private func shortcut(_ title: String, icon: String, page: Page) -> some View {
        Button { self.page = page } label: {
            Label(title, systemImage: icon)
                .lineLimit(1).minimumScaleFactor(0.72).font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 46).background(deep.opacity(0.9), in: Capsule())
                .contentShape(Capsule())
        }
    }

    private func heading(_ title: String, back: Page) -> some View {
        HStack {
            Button { page = back } label: {
                Image(systemName: "chevron.left").frame(width: 46, height: 46)
                    .background(.white.opacity(0.12), in: Circle())
                    .contentShape(Rectangle())
            }.accessibilityLabel("Back").accessibilityIdentifier("menu.back")
            Text(title).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
        }.font(.title3.bold())
    }

    private var worlds: some View {
        VStack(spacing: 10) {
            heading("Choose a world", back: .home)
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(World.allCases, id: \.rawValue) { world in
                        worldCard(world)
                    }
                }
            }
            Text(tour.unlocked < World.allCases.count ? "Tap a world to play or take a peek." : "All worlds unlocked!")
                .font(.subheadline.bold()).foregroundStyle(lime).multilineTextAlignment(.center)
        }
        .padding(16).frame(maxWidth: 560)
        .frame(maxWidth: .infinity).background(deep.ignoresSafeArea())
    }

    private func worldCard(_ world: World) -> some View {
        let open = tour.canPlay(world)
        let previous = World(rawValue: world.rawValue - 1) ?? .beach
        let subtitle = open ? world.course : "Finish \(previous.name) to open"
        return Button {
            length = 3
            page = .setup(world)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Label("WORLD  0\(world.rawValue + 1)", systemImage: world.symbol)
                        .font(.caption.bold()).foregroundStyle(open ? lime : gold)
                    Text(world.name).font(.system(size: 29, weight: .black))
                    Text(subtitle).font(.subheadline.bold())
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Image(systemName: open ? "play.fill" : "lock.fill")
                    .font(.title3.bold()).foregroundStyle(open ? deep : .white)
                    .frame(width: 46, height: 46).background(open ? lime : deep, in: Circle())
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 148, maxHeight: 148, alignment: .bottomLeading)
            .background {
                WorldArt(world: world).saturation(open ? 1 : 0.65)
                    .overlay(LinearGradient(colors: [.clear, deep.opacity(0.65), deep.opacity(0.96)],
                                            startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.22)).allowsHitTesting(false))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(world.name), \(subtitle)")
        .accessibilityHint(open ? "Choose a round" : "Preview this locked world")
        .accessibilityIdentifier("world.\(world.rawValue)")
    }

    private func setup(_ world: World) -> some View {
        let open = tour.canPlay(world)
        return VStack(spacing: 12) {
            heading(world.name, back: .worlds)
            ScrollView {
                VStack(spacing: 14) {
                    WorldArt(world: world).frame(height: 126)
                        .overlay(alignment: .bottomLeading) {
                            Text(world.course).font(.headline).padding(10)
                                .background(deep.opacity(0.9), in: Capsule()).padding(10)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    Text(open ? "How many holes?" : "Course preview").font(.title2.bold())
                    HStack(spacing: 10) {
                        ForEach(Round.lengths, id: \.self) { option in
                            Button { length = option } label: {
                                VStack(spacing: 0) {
                                    Text("\(option)").font(.system(size: 32, weight: .black))
                                    Text("HOLES").font(.caption2.bold())
                                }
                                .frame(maxWidth: .infinity, minHeight: 76)
                                .foregroundStyle(length == option ? deep : .white)
                                .background(length == option ? lime : pine, in: RoundedRectangle(cornerRadius: 20))
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("length.\(option)")
                            .accessibilityAddTraits(length == option ? .isSelected : [])
                        }
                    }
                    HStack {
                        Text("Par \(length * 4)")
                        Spacer()
                        if let best = tour.best(world, length) {
                            Label("Best \(best)", systemImage: "trophy.fill").foregroundStyle(gold)
                        }
                    }.font(.headline)
                    if open { opponentPicker }
                    ForEach(0..<length, id: \.self) { i in
                        let hole = Hole(world: world, index: i)
                        HStack {
                            Text("\(i+1)").frame(width: 26, height: 26).foregroundStyle(deep)
                                .background(lime, in: Circle())
                            Text(hole.name)
                            Spacer()
                            Text(yards(hole.tee.toCup)).foregroundStyle(cream.opacity(0.8))
                            Text("Par \(hole.par)").foregroundStyle(lime)
                        }
                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }.padding(.bottom, 12)
            }
            if open {
                PlayButton(title: difficulty.map { "Play \($0.rivalName)" } ?? "Tee off", icon: "flag.fill") {
                    if tour.canResume { replace = true } else { start(world) }
                }
                .accessibilityIdentifier("round.start")
            } else if let previous = World(rawValue: world.rawValue - 1) {
                Label("Finish a round in \(previous.name) to unlock \(world.name).", systemImage: "lock.fill")
                    .multilineTextAlignment(.center).font(.headline).foregroundStyle(gold)
                PlayButton(title: "Back to worlds", icon: "arrow.left") { page = .worlds }
                    .accessibilityIdentifier("round.preview.back")
            }
        }
        .id(world)
        .alert("Start a new round?", isPresented: $replace) {
            Button("Cancel", role: .cancel) {}
            Button("Start new round", role: .destructive) { start(world) }
        } message: {
            Text("This replaces your round in \(tour.round.world.name). You keep your worlds and best scores.")
        }
        .padding(18).frame(maxWidth: 510)
        .frame(maxWidth: .infinity).background(deep.ignoresSafeArea())
    }

    private func start(_ world: World) {
        guard tour.start(world, length: length, difficulty: difficulty) else { return }
        tour.save()
        page = .game
    }

    private var opponentPicker: some View {
        VStack(spacing: 9) {
            Text("Play solo or challenge a rival").font(.headline)
            HStack(spacing: 7) {
                modeButton(nil)
                ForEach(Difficulty.allCases, id: \.rawValue) { level in
                    modeButton(level)
                }
            }
            if let level = difficulty {
                Text("\(level.rivalName) • \(level.style)").font(.subheadline.bold()).foregroundStyle(gold)
                Text("Take turns. Fewest shots wins the round.").font(.caption.bold())
            }
        }
        .multilineTextAlignment(.center).padding(.bottom, 8)
    }

    private func modeButton(_ level: Difficulty?) -> some View {
        let selected = level == difficulty
        let title = level?.name ?? "Solo"
        return Button { difficulty = level } label: {
            VStack(spacing: 4) {
                if let level {
                    Text(level.mascot).font(.title2)
                } else {
                    Image(systemName: "figure.golf").font(.title2)
                }
                Text(title).font(.system(size: 14, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, minHeight: 65)
            .foregroundStyle(selected ? deep : .white)
            .background(selected ? lime : pine, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("mode.\(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var instructions: some View {
        MenuPanel {
            Text("How to play").font(.largeTitle.bold())
            tip("scope", "Drag up top to see the whole hole. The ring marks the first bounce. Dots show the roll.")
            tip("figure.golf", "Tap the club to switch. Try the driver on long tees. Use the wedge in sand.")
            tip("wind", "The arrow shows which way the wind blows. Aim into it a little.")
            tip("arrow.down.circle.fill", "Pull down from the ball. A bigger swing makes the pointer faster. Slide back up to cancel.")
            tip("hand.tap.fill", "Let go in the green for a straight shot. Try Timing help in My golfer.")
            tip("flag.fill", "On the green, follow the glowing line. You pick how hard to putt.")
            PlayButton(title: "Got it", icon: "checkmark") { page = .home }
        }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2.bold()).frame(width: 32).foregroundStyle(lime)
            Text(text).font(.body.bold()).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
