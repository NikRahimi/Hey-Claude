import Combine
import SwiftUI

/// What the pill at the top right of the screen is showing.
@MainActor
final class PillState: ObservableObject {
    enum Phase { case hidden, listening, thinking, speaking }

    static let bars = 9
    @Published private(set) var phase = Phase.hidden
    @Published private(set) var text = ""
    /// Recent loudness of the user's voice, 0 to 1, newest last.
    @Published private(set) var levels = Array(repeating: 0.0, count: bars)
    var level: Double { levels.last ?? 0 }

    func show(_ phase: Phase, _ text: String? = nil) {
        withAnimation(.bouncy(duration: 0.5, extraBounce: 0.12)) {
            self.phase = phase
            if let text { self.text = text }
            if phase != .listening { levels = Array(repeating: 0, count: Self.bars) }
        }
    }

    func hide() {
        guard phase != .hidden else { return }
        withAnimation(.snappy(duration: 0.35)) { phase = .hidden }
    }

    func heard(_ level: Double) {
        guard phase == .listening else { return }
        withAnimation(.spring(duration: 0.22, bounce: 0.45)) {
            levels = levels.dropFirst() + [level]
        }
    }

    /// Plays a short made-up exchange, to show what the pill looks like.
    func demo() async {
        show(.listening, "Listening…")
        for step in 0..<48 {
            let wave = abs(sin(Double(step) * 0.55)) * abs(sin(Double(step) * 0.13 + 0.4))
            heard(min(1, wave * 1.15 + .random(in: 0...0.12)))
            try? await Task.sleep(for: .milliseconds(60))
        }
        show(.thinking, "What's the weather in Boston?")
        try? await Task.sleep(for: .seconds(1.8))
        show(.speaking, "It's 38 degrees and clear in Boston.")
        try? await Task.sleep(for: .seconds(2.2))
        show(.speaking, "You'll want a coat tonight, it drops below freezing after ten.")
        try? await Task.sleep(for: .seconds(2.6))
        hide()
    }
}

/// The Claude logo, as a shape that takes any colour.
struct Logo: View {
    private static let image: NSImage = {
        let url = Bundle.main.url(forResource: "claude-logo", withExtension: "svg")
        let image = url.flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        image.isTemplate = true
        return image
    }()

    var body: some View {
        Image(nsImage: Self.image).resizable().scaledToFit().accessibilityHidden(true)
    }
}

/// The logo, brought to life: it swells with the user's voice, turns while thinking
/// and breathes while Claude talks.
struct LivingLogo: View {
    let phase: PillState.Phase
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || phase == .hidden || phase == .listening)) {
            let time = $0.date.timeIntervalSinceReferenceDate
            Logo()
                .rotationEffect(.degrees(phase == .thinking ? (time * 150).truncatingRemainder(dividingBy: 360) : 0))
                .scaleEffect(phase == .speaking ? 1 + sin(time * 6) * 0.09 : 1)
        }
        .scaleEffect(reduceMotion ? 1 : 1 + level * 0.32)
    }
}

/// Bars that jump with how loud the user is.
struct VoiceBars: View {
    let levels: [Double]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule(style: .continuous)
                    .frame(width: 3, height: 4 + 20 * height(index))
            }
        }
        .frame(height: 26)
        .accessibilityHidden(true)
    }

    /// The newest sound sits in the middle and ripples out to both sides.
    private func height(_ index: Int) -> Double {
        let fromCentre = abs(index - levels.count / 2)
        return levels[levels.count - 1 - fromCentre] * (1 - Double(fromCentre) * 0.12)
    }
}

struct Pill: View {
    @ObservedObject var state: PillState
    let stop: () -> Void
    @AppStorage("tint") private var tint = Tint.clear
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { tint.color ?? .claudeOrange }
    private var shown: Bool { state.phase != .hidden }

    var body: some View {
        HStack(spacing: 12) {
            LivingLogo(phase: state.phase, level: state.level)
                .foregroundStyle(Color.claudeOrange)
                .frame(width: 22, height: 22)
            Text(state.text)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(state.text)  // new words slide in as the old ones leave
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 16).combined(with: .opacity),
                    removal: .offset(y: -16).combined(with: .opacity)
                        .animation(.easeOut(duration: 0.12))))
            if state.phase == .listening {
                VoiceBars(levels: state.levels)
                    .foregroundStyle(.white)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            badge
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(width: 350)
        .frame(minHeight: 42)
        .pane(radius: 21, color: accent)
        .scaleEffect(shown || reduceMotion ? 1 : 0.6, anchor: .topTrailing)
        .offset(x: shown || reduceMotion ? 0 : 60, y: shown || reduceMotion ? 0 : -14)
        .opacity(shown ? 1 : 0)
        .environment(\.colorScheme, .dark)  // white on dark in both modes, like Siri
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .accessibilityElement(children: .combine)
    }

    private var badge: some View {
        Button(action: stop) {
            ZStack {
                Circle().fill(.white.opacity(0.35))
                    .scaleEffect(reduceMotion ? 1 : 1 + state.level * 0.45)
                Circle().fill(.white)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.36, green: 0.16, blue: 0.12))
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(Springy())
        .disabled(state.phase != .speaking)
        .accessibilityLabel(state.phase == .speaking ? "Stop talking" : "Listening")
    }

    private var symbol: String {
        switch state.phase {
        case .thinking: "ellipsis"
        case .speaking: "stop.fill"
        default: "mic"
        }
    }
}

/// Holds the pill in a see-through panel above other windows. It never takes the
/// keyboard away from the app in use.
@MainActor
final class PillPanel {
    private let panel: NSPanel
    private let state: PillState
    private var watching: AnyCancellable?

    init(state: PillState, stop: @escaping () -> Void) {
        self.state = state
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 150),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: Pill(state: state, stop: stop))
        watching = state.$phase.removeDuplicates().sink { [weak self] phase in
            if phase == .hidden { self?.closeSoon() } else { self?.open() }
        }
    }

    private func open() {
        guard !panel.isVisible, let screen = NSScreen.main else { return }
        let area = screen.visibleFrame  // below the menu bar
        panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width,
                                     y: area.maxY - panel.frame.height))
        panel.orderFrontRegardless()
    }

    private func closeSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(450))  // let it animate out
            if state.phase == .hidden { panel.orderOut(nil) }
        }
    }
}
