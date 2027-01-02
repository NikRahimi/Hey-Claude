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
    /// True while there is unsent text, so that it isn't thrown away.
    var isTyping = false
    /// Closed by the user, so the rest of this conversation stays out of sight.
    var isDismissed = false
    var size = CGSize.zero  // of the pill itself
    private var leaving: Task<Void, Never>?
    private var reveal: Task<Void, Never>?

    func show(_ phase: Phase, _ text: String? = nil) {
        guard !isDismissed else { return }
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
        guard inside != isHovered else { return }
        withAnimation(.bouncy(duration: 0.4, extraBounce: 0.25)) { isHovered = inside }
        leaving?.cancel()
        if !inside { leaveSoon() }
    }

    private func leaveSoon() {
        leaving?.cancel()
        guard phase == .resting, !isTyping else { return }
        leaving = Task {
            try? await Task.sleep(for: .seconds(isExpanded ? 8 : 0.6))
            if !Task.isCancelled, !isTyping, !isHovered, phase == .resting { close() }
        }
    }

    func expand(_ open: Bool = true) {
        withAnimation(.bouncy(duration: 0.45, extraBounce: 0.08)) { isExpanded = open }
    }

    /// Adds a sentence to the answer, word by word, at about the speed it's spoken.
    func speak(_ sentence: String, wordsPerMinute: Double = 0) {
        let words = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !isDismissed, let first = words.first else { return }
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
        if !isHovered { leaveSoon() }
    }

    /// Closes it for good, even in the middle of something.
    func dismiss() {
        isDismissed = phase != .resting
        close()
    }

    func close() {
        leaving?.cancel()
        reveal?.cancel()
        isTyping = false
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

/// Puts words one after another and wraps them, like text, but lets each one move.
struct WordLayout: Layout {
    var space = 4.0
    var lineGap = 4.0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 260
        return CGSize(width: width, height: place(subviews, width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        for (subview, point) in zip(subviews, place(subviews, bounds.width).points) {
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func place(_ subviews: Subviews, _ width: Double) -> (points: [CGPoint], height: Double) {
        var points: [CGPoint] = [], x = 0.0, y = 0.0, line = 0.0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineGap
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + space
            line = max(line, size.height)
        }
        return (points, y + line)
    }
}

/// One word. The one being read is bright and stands out; those before it soften.
struct Word: View, Equatable {
    let text: String
    /// 0 is being read now, 1 was just before, and so on. Nil when nothing is being read.
    let age: Int?
    let glow: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (a: Word, b: Word) -> Bool {
        a.text == b.text && a.age == b.age && a.glow == b.glow
    }

    var body: some View {
        Text(text)
            .opacity(age == nil || age == 0 ? 1 : age == 1 ? 0.9 : age == 2 ? 0.76 : 0.6)
            .foregroundStyle(age == 0 ? AnyShapeStyle(glow) : AnyShapeStyle(.primary))
            .scaleEffect(reduceMotion ? 1 : age == 0 ? 1.12 : age == 1 ? 1.02 : 1, anchor: .leading)
            .offset(y: age == 0 && !reduceMotion ? -1 : 0)
            .animation(.bouncy(duration: 0.32, extraBounce: 0.15), value: age)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 7)))
    }
}

/// Text that grows downwards. Once it's a few lines long, older lines move up and
/// fade out at the top.
struct FlowingText: View {
    let text: String
    let isBeingRead: Bool
    let glow: Color
    var tallest = 84.0  // about four lines
    @State private var height = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hidden: Double { max(0, height - tallest) }

    var body: some View {
        let words = text.split(separator: " ")
        WordLayout {
            ForEach(words.indices, id: \.self) { index in
                // Past the third, age makes no difference, so older words aren't redrawn.
                Word(text: String(words[index]),
                     age: isBeingRead ? min(3, words.count - 1 - index) : nil, glow: glow)
                    .equatable()
            }
        }
        .font(.system(size: 15, weight: .medium))
        .animation(.smooth(duration: 0.25), value: words.count)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { new in
            withAnimation(reduceMotion || height == 0 ? nil : .smooth(duration: 0.45)) { height = new }
        }
        .offset(y: -hidden)
        .frame(height: height == 0 ? nil : min(height, tallest), alignment: .top)
        .padding(.horizontal, 8)  // room for words to stand out
        .mask {
            LinearGradient(
                stops: [.init(color: .black.opacity(hidden > 0 ? 0 : 1), location: 0),
                        .init(color: .black, location: 0.45)],
                startPoint: .top, endPoint: .bottom)
                .padding(.vertical, hidden > 0 ? 0 : -5)
                .padding(.bottom, -5)
        }
        .padding(.horizontal, -8)
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

struct Pill: View {
    @ObservedObject var state: PillState
    let stop: () -> Void
    let end: () -> Void
    let send: (String) -> Bool
    let open: () -> Void
    @State private var answerHeight = 0.0
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    @AppStorage("tint") private var tint = Tint.clear
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { tint.color ?? .claudeOrange }
    private var shown: Bool { state.phase != .hidden }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            summary
            if state.isExpanded {
                details
            } else if state.isHovered || !state.full.isEmpty {
                Button { state.expand() } label: {
                    Label("Show more", systemImage: "chevron.down")
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(Springy())
                .font(.system(size: 12, weight: .semibold))
                .opacity(0.75)
                .transition(.opacity)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(width: 350)
        .frame(minHeight: 42)
        .pane(radius: 21, .alone)
        .overlay {  // lights up too, for people who turn animations down
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(.white.opacity(state.isHovered ? 0.1 : 0)).allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            if state.isHovered || state.isExpanded { closeButton }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { state.size = $0 }
        .tint(accent)
        .scaleEffect(state.isHovered && !state.isExpanded && !reduceMotion ? 1.045 : 1,
                     anchor: .topTrailing)
        .scaleEffect(shown || reduceMotion ? 1 : 0.6, anchor: .topTrailing)
        .offset(x: shown || reduceMotion ? 0 : 60, y: shown || reduceMotion ? 0 : -14)
        .opacity(shown ? 1 : 0)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Close", dismiss)
        .onExitCommand { state.expand(false) }
        .onChange(of: draft) { _, text in
            state.isTyping = !text.isEmpty
            if UserDefaults.standard.bool(forKey: "demo") {  // for the automated test
                UserDefaults.standard.set(text, forKey: "demoTyped")
            }
        }
        .onChange(of: shown) { _, shown in if !shown { draft = "" } }
    }

    /// The whole answer, what Claude did for it, and a place to type.
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.phase == .speaking {
                FlowingText(text: state.text, isBeingRead: true, glow: accent, tallest: 190)
            } else if !state.full.isEmpty {
                ScrollView {
                    Text(state.full).font(.system(size: 15, weight: .medium)).lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: {
                            answerHeight = $0
                        }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(answerHeight, 190))
            }
            ForEach(Array(state.actions.suffix(3).enumerated()), id: \.offset) { _, action in
                Label(action, systemImage: "checkmark.circle").font(.system(size: 12)).lineLimit(1)
                    .quiet()
            }
            HStack(spacing: 8) {
                TextField("Type to Claude…", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($isFocused)
                    .onSubmit(submit)
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 20))
                        .foregroundStyle(accent)
                }
                .buttonStyle(Springy())
                .disabled(draft.isEmpty)
                .opacity(draft.isEmpty ? 0.4 : 1)
                .accessibilityLabel("Send")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 34)
            .background(.primary.opacity(0.1), in: .capsule)
            HStack {
                Button {
                    state.close()
                    open()
                } label: { Label("Open in Claude", systemImage: "arrow.up.forward.app") }
                    .keyboardShortcut("o")
                Spacer()
                Button { state.expand(false) } label: { Label("Show less", systemImage: "chevron.up") }
            }
            .buttonStyle(Springy())
            .font(.system(size: 12, weight: .semibold))
            .opacity(0.75)
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .padding(.bottom, 8)
        .transition(.opacity)
        .task {  // once the window has the keyboard
            try? await Task.sleep(for: .milliseconds(120))
            isFocused = true
        }
    }

    /// Sits on the corner, like the one on a Mac notification.
    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                .frame(width: 22, height: 22)
                .pane(radius: 11, .alone)
                .contentShape(.circle)
        }
        .buttonStyle(Springy())
        .offset(x: -7, y: -7)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
        .help("Close")
        .accessibilityLabel("Close")
    }

    private func dismiss() {
        state.dismiss()
        end()
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, send(text) { draft = "" }
        isFocused = true
    }

    private var summary: some View {
        HStack(spacing: 12) {
            LivingLogo(phase: state.phase, level: state.level)
                .foregroundStyle(Color.claudeOrange)
                .frame(width: 22, height: 22)
            FlowingText(text: headline, isBeingRead: state.phase == .speaking && !state.isExpanded,
                        glow: accent)
                // New words slide in as the old ones leave.
                .id(state.isExpanded ? "open" : "\(state.turn)")
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 16).combined(with: .opacity),
                    removal: .offset(y: -16).combined(with: .opacity)
                        .animation(.easeOut(duration: 0.12))))
            if state.phase == .listening {
                VoiceBars(levels: state.levels)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            badge.opacity(state.phase == .resting ? 0 : 1)  // the corner has the X by then
        }
    }

    /// Once it's open, the answer is below, so the top says what was asked.
    private var headline: String {
        state.isExpanded && !state.question.isEmpty ? state.question : state.text
    }

    private var badge: some View {
        Button(action: stop) label: {
            ZStack {
                Circle().fill(accent.opacity(0.35))
                    .scaleEffect(reduceMotion ? 1 : 1 + state.level * 0.45)
                Circle().fill(accent)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(Springy())
        .disabled(state.phase != .speaking)
        .accessibilityHidden(state.phase == .resting)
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

/// Takes clicks without needing one first to bring the window forward.
final class ClickableView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Only takes the keyboard while there is somewhere to type.
final class PillWindow: NSPanel {
    var takesKeyboard = false
    override var canBecomeKey: Bool { takesKeyboard }
}

/// Holds the pill in a see-through panel above other windows. It leaves the keyboard
/// with the app in use, until someone clicks Show more.
@MainActor
final class PillPanel {
    private let panel: PillWindow
    private let state: PillState
    private var watching: Set<AnyCancellable> = []
    private var mouse: Timer?

    init(state: PillState, stop: @escaping () -> Void, end: @escaping () -> Void,
         send: @escaping (String) -> Bool,
         open: @escaping () -> Void) {
        self.state = state
        panel = PillWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 170),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.contentView = ClickableView(rootView: Pill(state: state, stop: stop, end: end,
                                                      send: send, open: open))
        state.$phase.removeDuplicates().sink { [weak self] phase in
            if phase == .hidden { self?.closeSoon() } else { self?.open() }
        }
        .store(in: &watching)
        // Only as tall as needed, to stay out of the way of what's underneath.
        // A moment later, because changing the window while the state is still changing
        // makes SwiftUI miss the change.
        state.$isExpanded.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] in self?.expanded($0) }
            .store(in: &watching)
    }

    private func expanded(_ open: Bool) {
        resize(to: open ? 480 : 170)
        panel.takesKeyboard = open
        if open {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.orderOut(nil)  // gives the keyboard back to the app in use
            if state.phase != .hidden { panel.orderFrontRegardless() }
        }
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
        // Checking where the mouse is works whichever app is in front. Only while showing.
        mouse = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkMouse() }
        }
    }

    private func checkMouse() {
        let frame = panel.frame, size = state.size
        var pill = NSRect(x: frame.maxX - 14 - size.width, y: frame.maxY - 14 - size.height,
                          width: size.width, height: size.height)
        if state.isHovered {  // it's bigger then, and has an X sticking out
            pill.origin.x -= 26
            pill.size.width += 26
            pill.size.height += 10
        }
        state.hover(state.phase != .hidden && pill.contains(NSEvent.mouseLocation))
    }

    private func closeSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(450))  // let it animate out
            if state.phase == .hidden {
                mouse?.invalidate()
                mouse = nil
                panel.orderOut(nil)
            }
        }
    }
}
