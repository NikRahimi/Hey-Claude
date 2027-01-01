import Combine
import SwiftUI

/// What the pill at the top right of the screen is showing.
@MainActor
final class PillState: ObservableObject {
    /// Resting is when it only stays because the mouse is on it.
    enum Phase { case hidden, listening, thinking, speaking, resting }

    static let bars = 9
    @Published private(set) var phase = Phase.hidden
    @Published private(set) var text = ""
    /// Recent loudness of the user's voice, 0 to 1, newest last.
    @Published private(set) var levels = Array(repeating: 0.0, count: bars)
    var level: Double { levels.last ?? 0 }
    /// Changes when the text is replaced, rather than added to.
    @Published private(set) var turn = 0
    /// All of this answer so far, including words not shown yet.
    @Published private(set) var full = ""
    @Published private(set) var question = ""
    @Published private(set) var actions: [String] = []
    @Published private(set) var isExpanded = false
    @Published private(set) var isHovered = false
    private var leaving: Task<Void, Never>?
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

    func ask(_ question: String) {
        self.question = question
        full = ""
        actions = []
        show(.thinking, question)
    }

    func did(_ action: String) {
        withAnimation(.bouncy) { actions.append(action) }
    }

    func hover(_ inside: Bool) {
        withAnimation(.bouncy(duration: 0.4, extraBounce: 0.25)) { isHovered = inside }
        leaving?.cancel()
        guard !inside, phase == .resting else { return }
        leaving = Task {
            try? await Task.sleep(for: .seconds(isExpanded ? 2 : 0.6))
            if !Task.isCancelled { close() }
        }
    }

    func expand() {
        withAnimation(.bouncy(duration: 0.5, extraBounce: 0.12)) { isExpanded = true }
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
            if phase != .thinking {  // not an answer, such as a timer
                question = ""
                actions = []
            }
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
        guard phase != .hidden, phase != .resting else { return }
        guard isHovered || isExpanded else { return close() }
        show(.resting, full.isEmpty ? nil : full)  // someone is reading it
        if !isHovered { hover(false) }
    }

    func close() {
        leaving?.cancel()
        reveal?.cancel()
        guard phase != .hidden else { return }
        withAnimation(.snappy(duration: 0.35)) {
            phase = .hidden
            isExpanded = false
            isHovered = false
        }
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
        ask("What's the weather in Boston?")
        did("web search Boston weather")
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
        TimelineView(.animation(paused: reduceMotion || phase == .hidden || phase == .listening || phase == .resting)) {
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
    let open: () -> Void
    @State private var answerHeight = 0.0
    @AppStorage("tint") private var tint = Tint.clear
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { tint.color ?? .claudeOrange }
    private var shown: Bool { state.phase != .hidden }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
            if state.isExpanded { details }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(width: 350)
        .frame(minHeight: 42)
        .pane(radius: 21, color: accent)
        .overlay {  // lights up too, for people who turn animations down
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(.white.opacity(state.isHovered ? 0.1 : 0)).allowsHitTesting(false)
        }
        .contentShape(.rect(cornerRadius: 21, style: .continuous))
        .onTapGesture(perform: click)
        .background(MouseWatcher { state.hover($0) })
        .scaleEffect(state.isHovered && !reduceMotion ? 1.045 : 1, anchor: .topTrailing)
        .scaleEffect(shown || reduceMotion ? 1 : 0.6, anchor: .topTrailing)
        .offset(x: shown || reduceMotion ? 0 : 60, y: shown || reduceMotion ? 0 : -14)
        .opacity(shown ? 1 : 0)
        .environment(\.colorScheme, .dark)  // white on dark in both modes, like Siri
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: state.isExpanded ? "Open the conversation" : "Show more", click)
    }

    private func click() {
        guard shown else { return }
        if state.isExpanded {
            state.close()
            open()
        } else {
            state.expand()
        }
    }

    /// What a click adds: the whole answer, and what Claude did for it.
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !state.full.isEmpty {
                ScrollView {
                    answer.onGeometryChange(for: Double.self) { $0.size.height } action: {
                        answerHeight = $0
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(answerHeight, 230))
            }
            ForEach(Array(state.actions.enumerated()), id: \.offset) { _, action in
                Label(action, systemImage: "checkmark.circle").font(.system(size: 12)).lineLimit(2)
            }
            Label("Click again to open the conversation", systemImage: "arrow.up.forward.app")
                .font(.system(size: 12)).opacity(0.75)
        }
        .padding(.leading, 34)
        .padding(.trailing, 10)
        .padding(.bottom, 8)
        .transition(.opacity.combined(with: .offset(y: -8)))
    }

    private var answer: some View {
        Text(state.full).font(.system(size: 14)).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: some View {
        HStack(spacing: 12) {
            LivingLogo(phase: state.phase, level: state.level)
                .foregroundStyle(Color.claudeOrange)
                .frame(width: 22, height: 22)
            FlowingText(text: headline)
                .id(state.isExpanded ? -1 : state.turn)  // new words slide in as the old ones leave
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
    }

    /// Once it's open, the answer is below, so the top says what was asked.
    private var headline: String {
        state.isExpanded && !state.question.isEmpty ? state.question : state.text
    }

    private var badge: some View {
        Button { state.phase == .resting ? state.close() : stop() } label: {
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
        .disabled(state.phase != .speaking && state.phase != .resting)
        .accessibilityLabel(state.phase == .speaking ? "Stop talking" : state.phase == .resting ? "Close" : "Listening")
    }

    private var symbol: String {
        switch state.phase {
        case .thinking: "ellipsis"
        case .speaking: "stop.fill"
        case .resting: "xmark"
        default: "mic"
        }
    }
}

/// Notices the mouse even though another app is in front.
struct MouseWatcher: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self))
        }
        override func mouseEntered(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }  // clicks go to the pill
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.changed = changed }
}

/// Takes clicks without needing one first to bring the window forward.
final class ClickableView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Holds the pill in a see-through panel above other windows. It never takes the
/// keyboard away from the app in use.
@MainActor
final class PillPanel {
    private let panel: NSPanel
    private let state: PillState
    private var watching: Set<AnyCancellable> = []

    init(state: PillState, stop: @escaping () -> Void, open: @escaping () -> Void) {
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
        panel.contentView = ClickableView(rootView: Pill(state: state, stop: stop, open: open))
        state.$phase.removeDuplicates().sink { [weak self] phase in
            if phase == .hidden { self?.closeSoon() } else { self?.open() }
        }
        .store(in: &watching)
        // Only as tall as needed, to stay out of the way of what's underneath.
        state.$isExpanded.removeDuplicates().sink { [weak self] in self?.resize(to: $0 ? 480 : 150) }
            .store(in: &watching)
    }

    private func resize(to height: Double) {
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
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
