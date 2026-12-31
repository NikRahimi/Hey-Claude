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
            case .needsKey: "Add your API key"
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
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var hasKey = APIKey.exists
    @Published var settings = Settings.load() {
        didSet {
            guard settings != oldValue else { return }
            do { try settings.save() } catch {
                add("problem", "Couldn't save settings: \(error.localizedDescription)")
            }
        }
    }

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
        guard hasKey || FileManager.default.fileExists(atPath: signIn.path) else {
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
        status = .paused
    }

    func restart() {
        stop()
        start()
    }

    func saveKey(_ key: String) -> Bool {
        let saved = APIKey.save(key)
        hasKey = APIKey.exists
        if saved { restart() }
        return saved
    }

    func removeKey() {
        APIKey.remove()
        hasKey = APIKey.exists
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
        case ("status", "listening"): status = .listening
        case ("status", "hearing"): status = .hearing
        case ("status", "thinking"): status = .thinking
        case ("status", _): break
        default:
            if kind == "claude" { status = .speaking }
            add(kind, text)
        }
    }

    private func add(_ kind: String, _ text: String) {
        entries.append(Entry(kind: kind, text: text))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }
}
