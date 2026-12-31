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
            let lines = output.split(separator: "\n").map(String.init)
            switch lines.first {
            case "current": set(.current)
            case "available": set(.available(Array(lines.dropFirst())))
            case "access": set(.needsAccess)
            default: set(.failed(lines.count > 1 ? lines[1] : "Couldn't check for updates."))
            }
        }
    }

    /// Setup closes this app and opens the new one, so this only returns if it failed.
    func install() {
        guard state != .installing else { return }
        set(.installing)
        Task {
            let result = await Self.run("install", log: "install.log")
            if result.succeeded { return }
            let reason = result.output.split(separator: "\n").last.map(String.init)
            set(.failed("The update didn't install, so nothing changed. \(reason ?? "")"))
        }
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
