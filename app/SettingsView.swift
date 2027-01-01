import ServiceManagement
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case general, voice, claude, look, activity
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .voice: "speaker.wave.2"
        case .claude: "sparkles"
        case .look: "paintpalette"
        case .activity: "text.bubble"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var engine: Engine
    @EnvironmentObject var updater: Updater
    @AppStorage("page") private var page = Page.general
    @AppStorage("tint") private var tint = Tint.clear
    @Namespace private var selection
    // Used by the automated screenshots.
    private let startsScrolled = UserDefaults.standard.bool(forKey: "scrolled")

    var body: some View {
        VStack(spacing: 0) {
            GlassGroup {
                VStack(spacing: 12) {
                    header
                    tabs
                }
            }
            ScrollView {
                GlassGroup { VStack(spacing: 12) {
                    switch page {
                    case .general: GeneralPage()
                    case .voice: VoicePage()
                    case .claude: ClaudePage()
                    case .look: LookPage()
                    case .activity: ActivityPage()
                    }
                } }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 18)
                .reportsScroll()
            }
            .id(page)  // each page starts at its top
            .defaultScrollAnchor(startsScrolled ? .center : .top)
            .fadesAtEdges()
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.top, 40)
        .frame(width: 560, height: 664)
        .background {
            WindowBackground(tint: tint.color).ignoresSafeArea()
        }
        .tint(tint.color ?? .claudeOrange)
    }

    private var header: some View {
        HStack(spacing: 14) {
            HeaderLogo(pill: engine.pill)
                .frame(width: 26, height: 26)
                .frame(width: 48, height: 48)
                .foregroundStyle(.white)
                .background(tint.color ?? .claudeOrange, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Hey Claude").font(.title2.weight(.semibold))
                Text(engine.status.title).quiet().contentTransition(.opacity)
                    .animation(.snappy, value: engine.status)
            }
            Spacer()
            if case .available = updater.state {
                Button("Update") { updater.install() }
                    .controlSize(.large)
                    .glassButton()
                    .transition(.scale.combined(with: .opacity))
            }
            Button(engine.status.isRunning ? "Pause" : "Start") {
                engine.status.isRunning ? engine.stop() : engine.start()
            }
            .glassButton(prominent: true)
            .controlSize(.large)
        }
        .padding(14)
        .pane(radius: 26)
        .padding(.horizontal, 18)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases) { item in
                Button {
                    withAnimation(.bouncy(duration: 0.4, extraBounce: 0.1)) { page = item }
                } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if page == item {
                                Capsule(style: .continuous).fill((tint.color ?? .claudeOrange).opacity(0.32))
                                    .matchedGeometryEffect(id: "tab", in: selection)
                            }
                        }
                        .contentShape(.capsule(style: .continuous))
                }
                .buttonStyle(Springy())
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(4)
        .pane(radius: 22)
        .padding(.horizontal, 18)
    }
}

struct HeaderLogo: View {
    @ObservedObject var pill: PillState
    var body: some View { LivingLogo(phase: pill.phase, level: pill.level) }
}

/// A titled glass panel holding a few settings.
struct Card<Content: View>: View {
    let title: String
    var note: String?
    var delay = 0.0
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
            if let note {
                Text(note).font(.callout).quiet()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pane(radius: 24)
        .modifier(SpringIn(delay: delay))
    }
}

/// A label on the left and a control on the right.
struct Row<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 16)
            control.labelsHidden()
        }
    }
}

struct GeneralPage: View {
    @EnvironmentObject var engine: Engine
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        Card(title: "Respond to",
             note: engine.settings.wake == "claude"
                ? "Also answers to “Hey Claude”. It may wake by accident when someone mentions Claude."
                : "The safest choice if people around you talk about Claude.") {
            HStack(spacing: 12) {
                WakeChoice(phrase: "Hey Claude", value: "hey_claude")
                WakeChoice(phrase: "Claude", value: "claude")
            }
        }
        Card(title: "Conversation",
             note: "While it waits for a follow-up, anything said nearby is sent to Claude.",
             delay: 0.05) {
            Row(label: "Wait for a follow-up") {
                Picker("Wait for a follow-up", selection: $engine.settings.followUp) {
                    Text("Off").tag(0.0)
                    Text("4 seconds").tag(4.0)
                    Text("6 seconds").tag(6.0)
                    Text("10 seconds").tag(10.0)
                }
                .fixedSize()
            }
            Row(label: "Play a sound when it hears its name") {
                Toggle("Play a sound", isOn: $engine.settings.chime).toggleStyle(.switch)
            }
        }
        Card(title: "Startup", note: loginProblem, delay: 0.1) {
            Row(label: "Open at login") {
                Toggle("Open at login", isOn: $opensAtLogin).toggleStyle(.switch)
                    .onChange(of: opensAtLogin) { _, wanted in setLogin(wanted) }
            }
        }
        UpdateCard()
    }

    private func setLogin(_ wanted: Bool) {
        guard wanted != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if wanted {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginProblem = nil
        } catch {
            loginProblem = "macOS refused: \(error.localizedDescription)"
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

struct UpdateCard: View {
    @EnvironmentObject var updater: Updater

    var body: some View {
        Card(title: "Updates", note: note, delay: 0.15) {
            switch updater.state {
            case .available(let changes):
                ForEach(changes, id: \.self) { Label($0, systemImage: "sparkle") }
                Button("Update now") { updater.install() }.glassButton(prominent: true)
            case .needsAccess:
                HStack {
                    Button("Copy key and open GitHub") { updater.connect() }
                        .glassButton(prominent: true)
                    Button("Check again") { updater.check() }.glassButton()
                }
            case .checking, .installing:
                ProgressView().controlSize(.small)
            case .current, .failed:
                Button("Check for updates") { updater.check() }.glassButton()
            }
        }
        .animation(.bouncy, value: updater.state)
    }

    private var note: String {
        switch updater.state {
        case .available: "The app restarts by itself. macOS may ask for the microphone again."
        case .needsAccess:
            "Your GitHub repo is private, so connect it once: click the first button, paste into "
                + "the Key box, leave “Allow write access” off, and add the key. It can only read "
                + "this one repo."
        case .checking: "Checking…"
        case .installing: "Updating. This takes a minute, then the app reopens."
        case .current: "You have the latest version."
        case .failed(let reason): reason
        }
    }
}

struct WakeChoice: View {
    let phrase: String
    let value: String
    @EnvironmentObject var engine: Engine
    @AppStorage("tint") private var tint = Tint.clear

    var body: some View {
        let selected = engine.settings.wake == value
        Button {
            withAnimation(.bouncy(duration: 0.4, extraBounce: 0.1)) { engine.settings.wake = value }
        } label: {
            HStack {
                Text("“\(phrase)”").font(.title3.weight(.semibold))
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: selected)
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(0.5)))
            }
            .padding(16)
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(Springy())
        .glass(selected ? tint.color ?? .claudeOrange : nil, strength: 0.45, radius: 16,
               interactive: true)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct VoicePage: View {
    @EnvironmentObject var engine: Engine
    @State private var voices: [Voice] = []
    private var lifelike: Bool { engine.settings.speaker == "elevenlabs" }

    var body: some View {
        Card(title: "Claude's voice",
             note: lifelike
                ? "The text of each reply goes to ElevenLabs, and uses your credits there, as does "
                    + "trying an accent. If it can't answer, your Mac's voice takes over. The key stays in your Keychain."
                : "For more natural voices, open System Settings > Accessibility > Spoken Content, "
                    + "then System Voice > Manage Voices, and download a Premium one.") {
            Picker("Speak with", selection: $engine.settings.speaker.animation(.bouncy)) {
                Text("Mac voice").tag("mac")
                Text("ElevenLabs").tag("elevenlabs")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if lifelike {
                ElevenLabsOptions()
            } else {
                Row(label: "Voice") {
                    Picker("Voice", selection: $engine.settings.voice) {
                        Text("Mac default").tag("")
                        ForEach(voices) { Text("\($0.name) (\($0.language))").tag($0.name) }
                    }
                    .frame(maxWidth: 260, alignment: .trailing)
                }
            }
            Row(label: "Speed") {
                Picker("Speed", selection: $engine.settings.rate) {
                    Text("Normal").tag(0.0)
                    Text("Slow").tag(140.0)
                    Text("Fast").tag(215.0)
                    Text("Very fast").tag(260.0)
                }
                .fixedSize()
            }
            if !lifelike { Button("Preview", action: preview).glassButton() }
        }
        .task {
            voices = await Task.detached { Voice.installed() }.value
        }
        Card(title: "Hearing you",
             note: "Changing this downloads a new speech model once. It all runs on your Mac.",
             delay: 0.05) {
            Row(label: "Speech recognition") {
                Picker("Speech recognition", selection: $engine.settings.whisper) {
                    Text("Fastest").tag("tiny.en")
                    Text("Balanced").tag("base.en")
                    Text("Most accurate").tag("small.en")
                }
                .fixedSize()
            }
        }
    }

    private func preview() {
        var arguments = [String]()
        if !engine.settings.voice.isEmpty { arguments += ["-v", engine.settings.voice] }
        if engine.settings.rate > 0 { arguments += ["-r", String(Int(engine.settings.rate))] }
        arguments.append("Hello, this is how I will sound.")
        Task.detached { [arguments] in runTool("/usr/bin/say", arguments) }
    }
}

struct ClaudePage: View {
    @EnvironmentObject var engine: Engine
    @State private var key = ""
    @State private var problem: String?
    @State private var code = ClaudeCode.State.checking

    private var note: String {
        if engine.settings.brain == "code" {
            return "Runs the Claude Code on this Mac, with the account you signed in to there. "
                + "It counts toward your Claude plan's limits."
        }
        return problem ?? (engine.hasKey
            ? "Saved in your Mac's Keychain."
            : "It comes from a Claude Console account, which is billed separately from the "
                + "Claude app. It stays in your Mac's Keychain.")
    }

    @ViewBuilder private var codeOptions: some View {
        HStack {
            switch code {
            case .checking: ProgressView().controlSize(.small)
            case .ready: Label("Claude Code is ready", systemImage: "checkmark.circle.fill")
            case .signedOut:
                Label("Open Terminal, type claude, and sign in", systemImage: "terminal")
            case .missing:
                Link("Install Claude Code",
                     destination: URL(string: "https://code.claude.com/docs/en/setup")!)
            }
            Spacer()
            if code != .ready {
                Button("Check again") { Task { await checkCode() } }.glassButton()
            }
        }
    }

    private func checkCode() async {
        guard engine.settings.brain == "code" else { return }
        code = .checking
        code = await Task.detached { ClaudeCode.state() }.value
        if code != .missing, !engine.status.isRunning, engine.status != .paused { engine.start() }
    }

    var body: some View {
        Card(title: "Connect to Claude", note: note) {
            Picker("Connect with", selection: $engine.settings.brain.animation(.bouncy)) {
                Text("API key").tag("api")
                Text("Claude Code").tag("code")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: engine.settings.brain) { engine.restart() }
            if engine.settings.brain == "code" {
                codeOptions
            } else {
                if engine.hasKey {
                    HStack {
                        Label("Key added", systemImage: "checkmark.circle.fill")
                        Spacer()
                        Button("Remove", role: .destructive) { engine.removeKey() }.glassButton()
                    }
                } else {
                    HStack {
                        SecureField("sk-ant-…", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(save)
                        Button("Save", action: save).disabled(key.isEmpty).glassButton()
                    }
                    Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                }
            }
        }
        .task(id: engine.settings.brain) { await checkCode() }
        Card(title: "About you",
             note: "Claude writes every reply itself, and uses this to make them yours. It's sent "
                + "with your requests.",
             delay: 0.03) {
            Row(label: "Call me") {
                TextField("Call me", text: $engine.settings.name, prompt: Text("Your name"))
                    .textFieldStyle(.roundedBorder).frame(width: 260)
            }
            Row(label: "Good to know") {
                TextField("Good to know", text: $engine.settings.about,
                          prompt: Text("Likes, job, pets, how you talk…"), axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder).frame(width: 260)
            }
            Row(label: "Tone") {
                Picker("Tone", selection: $engine.settings.tone) {
                    Text("Friendly").tag("friendly")
                    Text("Playful").tag("playful")
                    Text("Straight to the point").tag("straight")
                }
                .fixedSize()
            }
        }
        Card(title: "Thinking", delay: 0.05) {
            Row(label: "Model") {
                Picker("Model", selection: $engine.settings.model) {
                    Text("Opus 5.6 (smartest)").tag("claude-opus-5-6")
                    Text("Sonnet 5.6").tag("claude-sonnet-5-6")
                    Text("Haiku 5.5 (cheapest)").tag("claude-haiku-5-5")
                }
                .fixedSize()
            }
            Row(label: "Answers") {
                Picker("Answers", selection: $engine.settings.effort) {
                    Text("Quick").tag("low")
                    Text("Balanced").tag("medium")
                    Text("Careful").tag("high")
                }
                .fixedSize()
            }
        }
        Card(title: "Claude may",
             note: "Finding music on Spotify always uses a web search.", delay: 0.1) {
            Row(label: "Search the web") {
                Toggle("Search the web", isOn: $engine.settings.webSearch).toggleStyle(.switch)
            }
            Row(label: "Run my Shortcuts") {
                Toggle("Run my Shortcuts", isOn: $engine.settings.shortcuts).toggleStyle(.switch)
            }
        }
    }

    private func save() {
        let entered = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !APIKey.claude.isValid(entered) {
            problem = "That doesn't look like an API key. It should start with sk-ant-."
        } else if engine.saveKey(entered) {
            key = ""
            problem = nil
        } else {
            problem = "The Keychain didn't accept the key. Unlock it and try again."
        }
    }
}

struct LookPage: View {
    @AppStorage("tint") private var tint = Tint.clear
    @AppStorage("frost") private var frost = Pane.defaultFrost
    @EnvironmentObject var engine: Engine

    var body: some View {
        Card(title: "Glass tint",
             note: "Light and dark follow your Mac. On macOS 26 and later this is Apple's "
                + "Liquid Glass; earlier versions get frosted glass.") {
            HStack(spacing: 10) {
                ForEach(Tint.allCases) { choice in
                    Button {
                        withAnimation(.bouncy(duration: 0.4, extraBounce: 0.1)) { tint = choice }
                    } label: {
                        VStack(spacing: 6) {
                            Circle()
                                .fill((choice.color ?? .white).opacity(choice == .clear ? 0.15 : 0.75))
                                .overlay(Circle().strokeBorder(.primary.opacity(0.25)))
                                .overlay {
                                    if tint == choice { Image(systemName: "checkmark").bold() }
                                }
                                .frame(width: 34, height: 34)
                                .scaleEffect(tint == choice ? 1.15 : 1)
                            Text(choice.rawValue.capitalized).font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(Springy())
                    .accessibilityAddTraits(tint == choice ? .isSelected : [])
                }
            }
        }
        if #available(macOS 26, *) {
            Card(title: "Glass clarity", note: "Move it toward Frosted if text is hard to read.",
                 delay: 0.05) {
                HStack(spacing: 12) {
                    Text("Clear")
                    Slider(value: $frost, in: 0.05...0.85) { Text("Glass clarity") }
                        .labelsHidden()
                    Text("Frosted")
                }
            }
        }
        Card(title: "Pill", note: "Drops in at the top right when Claude hears its name, and moves "
                + "with your voice. While Claude talks, click the circle to stop it.",
             delay: 0.1) {
            Button("Preview") { Task { await engine.pill.demo() } }.glassButton()
        }
    }
}

struct ActivityPage: View {
    @EnvironmentObject var engine: Engine

    var body: some View {
        Card(title: "Recent activity", note: "Kept only until you quit.") {
            if engine.entries.isEmpty {
                Text("Nothing yet. Say “\(engine.settings.wake == "claude" ? "Claude" : "Hey Claude")” to begin.")
                    .quiet()
            }
            ForEach(engine.entries.suffix(60).reversed()) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(name(entry.kind)).font(.callout.weight(.semibold))
                        .quiet()
                        .frame(width: 64, alignment: .leading)
                    Text(entry.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func name(_ kind: String) -> String {
        ["you": "You", "claude": "Claude", "action": "Did", "problem": "Problem"][kind] ?? kind
    }
}
