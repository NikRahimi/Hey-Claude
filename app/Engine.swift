import AVFoundation
import SwiftUI

/// Runs the Python side, which does the listening and talking.
@MainActor
final class Engine: ObservableObject {
    enum Status: Equatable {
        case paused, loading, listening, hearing, thinking, speaking
        case needsKey, needsMicrophone, notInstalled, failed

        var title: String {
            switch self {
            case .paused: "Paused"
            case .loading: "Getting ready…"
            case .listening: "Listening"
            case .hearing: "Go ahead…"
            case .thinking: "Thinking…"
            case .speaking: "Speaking"
            case .needsKey: "Connect to Claude"
            case .needsMicrophone: "Microphone is off"
            case .notInstalled: "Run setup again"
            case .failed: "Something went wrong"
            }
        }

        var symbol: String {
            switch self {
            case .paused: "mic.slash"
            case .loading, .thinking: "ellipsis"
            case .listening: "waveform"
            case .hearing: "ear"
            case .speaking: "speaker.wave.2"
            case .needsKey: "key"
            default: "exclamationmark.triangle"
            }
        }

        var isRunning: Bool {
            [.loading, .listening, .hearing, .thinking, .speaking].contains(self)
        }
    }

    struct Entry: Identifiable {
        let id = UUID()
        let kind: String
        let text: String
    }

    @Published private(set) var status = Status.paused
    /// How much of the speech model has arrived, the first time.
    @Published private(set) var downloaded: String?
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var hasKey = APIKey.claude.exists
    @Published var settings = Settings.load() {
        didSet {
            guard settings != oldValue else { return }
            do { try settings.save() } catch {
                add("problem", "Couldn't save settings: \(error.localizedDescription)")
            }
        }
    }

    var statusText: String {
        if status == .loading, let downloaded {
            return "Downloading the speech model, once: \(downloaded)%"
        }
        return status.title
    }

    let pill = PillState()
    /// The latest conversation in Claude Code, if that's what is in use.
    private var session = UserDefaults.standard.string(forKey: "demoSession")
    private var process: Process?
    private var input: Pipe?
    private var pending = Data()

    func start() {
        guard process == nil else { return }
        guard FileManager.default.isExecutableFile(atPath: Paths.python.path) else {
            status = .notInstalled
            return
        }
        // `ant auth login` keeps its sign-in here; the SDK finds it by itself.
        let signIn = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".config/anthropic")
        let usesCode = settings.brain == "code"
        guard usesCode ? ClaudeCode.path != nil : hasKey || FileManager.default.fileExists(atPath: signIn.path) else {
            status = .needsKey
            return
        }
        status = .loading
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                status = .needsMicrophone
                return
            }
            // Paused or already started while macOS was asking.
            if status == .loading, process == nil { launch() }
        }
    }

    func stop() {
        let running = process
        process = nil
        input = nil
        running?.terminate()
        pill.close()
        pill.isDismissed = false
        status = .paused
    }

    func restart() {
        stop()
        start()
    }

    /// Cuts Claude off in the middle of an answer.
    func stopTalking() {
        try? input?.fileHandleForWriting.write(contentsOf: Data("stop\n".utf8))
    }

    /// Ends the conversation: stops listening, or drops the rest of the answer.
    func endConversation() {
        try? input?.fileHandleForWriting.write(contentsOf: Data("close\n".utf8))
    }

    /// Sends something typed in the pill. False if the assistant isn't running.
    func ask(_ text: String) -> Bool {
        guard let input, status.isRunning, status != .loading else { return false }
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return (try? input.fileHandleForWriting.write(contentsOf: Data("ask \(line)\n".utf8))) != nil
    }

    /// Opens the conversation in Claude Code. False if there isn't one to open.
    func openSession() -> Bool {
        guard let session else { return false }
        // From here on it's the user's, so the next request starts a new one.
        try? input?.fileHandleForWriting.write(contentsOf: Data("new\n".utf8))
        self.session = nil
        Task {
            let opened = await Task.detached { (try? ClaudeCode.open(session: session)) != nil }.value
            if !opened { add("problem", "Couldn't open the conversation in Claude Code.") }
        }
        return true
    }

    func saveKey(_ key: String) -> Bool {
        let saved = APIKey.claude.save(key)
        hasKey = APIKey.claude.exists
        if saved { restart() }
        return saved
    }

    func removeKey() {
        APIKey.claude.remove()
        hasKey = APIKey.claude.exists
        restart()
    }

    private func launch() {
        let process = Process(), output = Pipe(), input = Pipe()
        process.executableURL = Paths.python
        process.arguments = ["-m", "hey_claude", "--app"]
        process.currentDirectoryURL = Paths.home
        process.standardInput = input
        process.standardOutput = output
        FileManager.default.createFile(atPath: Paths.log.path, contents: nil)
        process.standardError = try? FileHandle(forWritingTo: Paths.log)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(data, from: process) }
            }
        }
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.ended(ended) }
            }
        }
        pending = Data()
        downloaded = nil
        session = nil
        do {
            try process.run()
            self.process = process
            self.input = input
        } catch {
            add("problem", error.localizedDescription)
            status = .failed
        }
    }

    private func ended(_ ended: Process) {
        guard ended === process else { return }  // we stopped it ourselves
        process = nil
        input = nil
        pill.isDismissed = false
        pill.hide()
        let log = (try? String(contentsOf: Paths.log, encoding: .utf8)) ?? ""
        let reason = log.split(separator: "\n").last.map(String.init)
        add("problem", reason ?? "The assistant stopped unexpectedly.")
        status = .failed
    }

    private func receive(_ data: Data, from sender: Process) {
        guard sender === process else { return }
        pending.append(data)
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<newline]
            pending = Data(pending[pending.index(after: newline)...])
            guard let event = try? JSONDecoder().decode([String: String].self, from: line),
                  let kind = event["kind"], let text = event["text"]
            else { continue }
            handle(kind, text)
        }
    }

    private func handle(_ kind: String, _ text: String) {
        switch (kind, text) {
        case ("status", "loading"): status = .loading
        case ("status", "listening"):
            status = .listening
            pill.isDismissed = false
            pill.hide()
        case ("status", "hearing"):
            status = .hearing
            pill.show(.listening, "Listening…")
        case ("status", "thinking"):
            status = .thinking
            pill.show(.thinking)
        case ("session", _): session = text.isEmpty ? nil : text
        case ("download", _): downloaded = text
        case ("follow_up", _):
            status = .hearing
            pill.show(.listening, text)
        case ("level", _): pill.heard(Double(text) ?? 0)
        case ("status", _): break
        default:
            if kind == "claude" {
                status = .speaking
                pill.speak(text, wordsPerMinute: settings.rate)
            } else if kind == "you" {
                pill.ask(text)
            } else if kind == "action" {
                pill.did(text)
            }
            add(kind, text)
        }
    }

    private func add(_ kind: String, _ text: String) {
        entries.append(Entry(kind: kind, text: text))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }
}
