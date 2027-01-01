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
    /// Changes when the text is replaced, rather than added to.
    @Published private(set) var turn = 0
    private var full = ""  // all of this answer so far, including words not shown yet
    private var reveal: Task<Void, Never>?

    func show(_ phase: Phase, _ text: String? = nil) {
        if text != nil { reveal?.cancel() }
        withAnimation(.bouncy(duration: 0.5, extraBounce: 0.12)) {
            self.phase = phase
            if let text, text != self.text {
                self.text = text
                turn += 1
            }
            if phase != .listening { levels = Array(repeating: 0, count: Self.bars) }
        }
    }

    /// Adds a sentence to the answer, word by word, at about the speed it's spoken.
    func speak(_ sentence: String, wordsPerMinute: Double = 0) {
        let words = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return }
        reveal?.cancel()
        if phase == .speaking {
            text = full + " " + first  // catch up, if the voice was faster
            full += " " + words.joined(separator: " ")
        } else {
            show(.speaking, first)
            full = words.joined(separator: " ")
        }
        // Slightly ahead of the voice, so the words are there when they're heard.
        let speed = 17 * (wordsPerMinute > 0 ? wordsPerMinute / 175 : 1)
        reveal = Task {
            var last = first
            for word in words.dropFirst() {
                try? await Task.sleep(for: .seconds(Double(last.count + 1) / speed))
                if Task.isCancelled { return }
                text += " " + word
                last = word
            }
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
        speak("It's 38 degrees and clear in Boston.")
        try? await Task.sleep(for: .seconds(2.2))
        speak("You'll want a coat tonight, because it drops below freezing after ten and the "
            + "wind picks up. Tomorrow looks warmer, with sun from the morning until about four.")
        try? await Task.sleep(for: .seconds(10.5))
        show(.listening, "Anything else?")
        try? await Task.sleep(for: .seconds(1.5))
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

/// Text that grows downwards. Once it's a few lines long, older lines move up and
/// fade out at the top.
struct FlowingText: View {
    let text: String
    @State private var height = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let tallest = 84.0  // about four lines

    private var hidden: Double { max(0, height - tallest) }

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { new in
                withAnimation(reduceMotion || height == 0 ? nil : .smooth(duration: 0.45)) {
                    height = new
                }
            }
            .offset(y: -hidden)
            .frame(height: height == 0 ? nil : min(height, tallest), alignment: .top)
            .mask {
                LinearGradient(
                    stops: [.init(color: .black.opacity(hidden > 0 ? 0 : 1), location: 0),
                            .init(color: .black, location: 0.45)],
                    startPoint: .top, endPoint: .bottom)
            }
            .padding(.vertical, 5)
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
            FlowingText(text: state.text)
                .id(state.turn)  // new words slide in as the old ones leave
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
