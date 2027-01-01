import AppKit

/// Where the assistant's Python side and its settings live.
enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Hey Claude")
    static let settings = home.appending(path: "settings.json")
    static let python = home.appending(path: "venv/bin/python")
    static let log = home.appending(path: "engine.log")
}

/// Matches `Settings` in hey_claude/config.py, which reads the saved file.
struct Settings: Codable, Equatable {
    var wake = "hey_claude"
    var followUp = 6.0
    var chime = true
    var brain = "api"  // or "code"
    var speaker = "mac"
    var elevenVoice = "AaOhDHYJ1XLZk74lXhdE"  // Caleb, in ElevenLabs.swift
    var voice = ""
    var rate = 0.0
    var whisper = "base.en"
    var model = "claude-opus-5-6"
    var effort = "low"
    var tone = "friendly"
    var name = ""
    var about = ""
    var webSearch = true
    var shortcuts = true

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: Paths.settings),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? encoder.encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return Settings() }
        // Start from the defaults, so settings added later don't reset the rest.
        merged.merge(saved) { _, new in new }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let whole = try? JSONSerialization.data(withJSONObject: merged),
              let settings = try? decoder.decode(Settings.self, from: whole)
        else { return Settings() }
        return settings
    }

    func save() throws {
        try FileManager.default.createDirectory(
            at: Paths.home, withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: Paths.settings, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

/// Runs a command-line tool and returns its output, or nil if it failed.
@discardableResult
func runTool(_ path: String, _ arguments: [String], input: String? = nil) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let output = Pipe(), stdin = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = stdin
    guard (try? process.run()) != nil else { return nil }
    if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
    try? stdin.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

/// Runs commands in a Terminal window, where the user can follow them.
enum TerminalWindow {
    static func run(_ commands: String, named name: String) throws {
        let folder = Paths.home.appending(path: "updates")
        let script = folder.appending(path: "\(name).command")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/zsh\n\(commands)\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        guard runTool("/usr/bin/open", ["-a", "Terminal", script.path]) != nil else {
            throw CocoaError(.executableLoad)
        }
    }

    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// A key kept in the Keychain. It goes through Apple's `security` tool, which the
/// Python side also uses, so that macOS doesn't ask about each app.
struct APIKey: Sendable {
    static let claude = APIKey(service: "hey-claude", prefix: "sk-ant-")
    static let elevenLabs = APIKey(service: "hey-claude-elevenlabs", prefix: "sk_")

    let service: String
    let prefix: String

    var exists: Bool {
        runTool("/usr/bin/security", ["find-generic-password", "-s", service]) != nil
    }

    func isValid(_ key: String) -> Bool {
        key.hasPrefix(prefix) && key.wholeMatch(of: /[A-Za-z0-9_\-]{24,}/) != nil
    }

    func read() -> String? {
        runTool("/usr/bin/security", ["find-generic-password", "-s", service, "-w"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func save(_ key: String) -> Bool {
        guard isValid(key) else { return false }
        // Sent as input, not as an argument that other programs could see.
        runTool("/usr/bin/security", ["-i"],
                input: "add-generic-password -U -a hey-claude -s \(service) -w \(key)\n")
        return exists
    }

    func remove() {
        runTool("/usr/bin/security", ["delete-generic-password", "-s", service])
    }
}

/// The user's own copy of Claude Code. Signing in happens there, never in this app.
enum ClaudeCode {
    enum State { case checking, missing, signedOut, ready }

    /// The same places as find_claude in hey_claude/code_brain.py.
    static var path: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                "\(home)/.claude/local", "\(home)/.npm-global/bin"]
            .map { $0 + "/claude" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Opens a voice conversation in the Claude app, or in Terminal without it.
    static func open(session: String) throws {
        guard let path, UUID(uuidString: session) != nil else { throw CocoaError(.fileNoSuchFile) }
        let claude = TerminalWindow.quoted(path)
        let setUp = """
            export PATH="$PATH":\(TerminalWindow.quoted((path as NSString).deletingLastPathComponent))
            cd \(TerminalWindow.quoted(Paths.home.appending(path: "claude-code").path))
            """
        let hasApp = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
        if hasApp, runTool("/bin/zsh", ["-c", "\(setUp) && \(claude) --resume \(session) --desktop"]) != nil {
            return
        }
        try TerminalWindow.run("""
            \(setUp) && clear
            exec \(claude) --resume \(session) --fork-session
            """, named: "Open in Claude Code")
    }

    static func state() -> State {
        guard let path else { return .missing }
        // Through env, because a copy installed with npm needs Node from the same folder.
        let folder = (path as NSString).deletingLastPathComponent
        let output = runTool("/usr/bin/env", [
            "PATH=\(folder):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", path, "auth", "status",
        ])
        return output?.contains(/"loggedIn":\s*true/) == true ? .ready : .signedOut
    }
}

struct Voice: Identifiable, Hashable {
    let name: String
    let language: String
    var id: String { name }

    /// English voices installed on this Mac.
    static func installed() -> [Voice] {
        let list = runTool("/usr/bin/say", ["-v", "?"]) ?? ""
        return list.split(separator: "\n").compactMap { line in
            guard let match = line.firstMatch(of: /^(.+?)\s+(en[_-]\w+)\s+#/) else { return nil }
            return Voice(name: String(match.1), language: String(match.2))
        }
    }
}
