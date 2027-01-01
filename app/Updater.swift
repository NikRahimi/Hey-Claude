import SwiftUI

/// Finds and installs new versions. The work is done by update.sh.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case checking, current, needsAccess, installing
        case available([String])
        case failed(String)
    }

    @Published private(set) var state = State.current
    private var schedule: Task<Void, Never>?

    func checkRegularly() {
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(12 * 60 * 60))
            }
        }
    }

    func check() {
        guard state != .checking, state != .installing else { return }
        set(.checking)
        Task {
            let output = await Self.run("check").output
            guard state == .checking else { return }  // an update started meanwhile
            let lines = output.split(separator: "\n").map(String.init)
            switch lines.first {
            case "current": set(.current)
            case "available": set(.available(Array(lines.dropFirst())))
            case "access": set(.needsAccess)
            default: set(.failed(lines.count > 1 ? lines[1] : "Couldn't check for updates."))
            }
        }
    }

    private var waiting: Task<Void, Never>?

    /// Runs the update in a Terminal window, where it can be followed. Setup closes this
    /// app and opens the new one, so this only hears back if something failed.
    func install() {
        waiting?.cancel()
        let folder = Paths.home.appending(path: "updates")
        let script = folder.appending(path: "Update Hey Claude.command")
        let failure = folder.appending(path: "failed")
        guard let updater = Bundle.main.path(forResource: "update", ofType: "sh") else { return }
        // Only set by the automated tests.
        let repo = ProcessInfo.processInfo.environment["HEY_CLAUDE_REPO"]
            .map { "export HEY_CLAUDE_REPO=\(Self.quoted($0))\n" } ?? ""
        let commands = """
            #!/bin/zsh
            \(repo)clear
            echo "Updating Hey Claude. It reopens by itself when it's done."
            echo
            pkill -f updates/source/setup.command  # an earlier update that got stuck
            updater=\(Self.quoted(updater))
            found="$(zsh "$updater" check)"
            case "$found" in
              available*) zsh "$updater" install && exit 0 ;;
              current*) echo "You already have the latest version." ;;
              *) echo "$found" ;;
            esac
            echo
            echo "The update didn't install, so nothing changed. The reason is above."
            touch \(Self.quoted(failure.path))
            """
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: failure)
            try Data((commands + "\n").utf8).write(to: script)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            set(.failed("Couldn't start the update: \(error.localizedDescription)"))
            return
        }
        guard runTool("/usr/bin/open", ["-a", "Terminal", script.path]) != nil else {
            set(.failed("Couldn't open Terminal to run the update."))
            return
        }
        set(.installing)
        waiting = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if FileManager.default.fileExists(atPath: failure.path) {
                    set(.failed("The update didn't install. The Terminal window says why."))
                    return
                }
            }
        }
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Puts this Mac's read-only key on the clipboard and opens the page to add it.
    func connect() {
        Task {
            let result = await Self.run("key")
            guard result.succeeded else {
                set(.failed("Couldn't make a key."))
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                result.output.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
            NSWorkspace.shared.open(
                URL(string: "https://github.com/NikRahimi/Hey-Claude/settings/keys/new")!)
        }
    }

    private func set(_ new: State) {
        withAnimation(.bouncy) { state = new }
    }

    /// Output goes to a file, so that an install carries on after this app closes.
    private nonisolated static func run(
        _ command: String, log: String = "last.log"
    ) async -> (succeeded: Bool, output: String) {
        await Task.detached {
            let folder = Paths.home.appending(path: "updates")
            let file = folder.appending(path: log)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            guard let script = Bundle.main.url(forResource: "update", withExtension: "sh"),
                  let output = try? FileHandle(forWritingTo: file)
            else { return (false, "") }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [script.path, command]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            guard (try? process.run()) != nil else { return (false, "") }
            process.waitUntilExit()
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return (process.terminationStatus == 0, text)
        }.value
    }
}
