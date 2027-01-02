import SwiftUI

@main
struct HeyClaudeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(delegate: delegate, updater: delegate.updater)
                .environmentObject(delegate.engine)
        } label: {
            MenuIcon(engine: delegate.engine)
        }
    }
}

struct MenuIcon: View {
    @ObservedObject var engine: Engine

    var body: some View {
        Image(systemName: engine.status.symbol)
            .accessibilityLabel("Hey Claude: \(engine.status.title)")
    }
}

struct MenuContent: View {
    let delegate: AppDelegate
    @ObservedObject var updater: Updater
    @EnvironmentObject var engine: Engine

    var body: some View {
        Text(engine.statusText)
        Button(engine.status.isRunning ? "Pause Listening" : "Start Listening") {
            engine.status.isRunning ? engine.stop() : engine.start()
        }
        if case .available = updater.state {
            Button("Update Hey Claude") { updater.install() }
        }
        Divider()
        Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
        Button("Quit Hey Claude") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let engine = Engine()
    let updater = Updater()
    let eleven = ElevenLabs()
    private var window: NSWindow?
    private var pill: PillPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Stay in the menu bar when macOS opened us at login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        pill = PillPanel(state: engine.pill, stop: { [engine] in engine.stopTalking() },
                         end: { [engine] in engine.endConversation() },
                         send: { [engine] in engine.ask($0) }) { [weak self] in
            guard let self, !engine.openSession() else { return }
            UserDefaults.standard.set(Page.activity.rawValue, forKey: "page")
            showSettings()
        }
        engine.start()
        updater.checkRegularly()
        // Used by the automated screenshots: open with `--args -demo YES`.
        if UserDefaults.standard.bool(forKey: "installNow") { updater.install() }
        if UserDefaults.standard.bool(forKey: "demo") { Task { await engine.pill.demo() } }
        if reason != keyAELaunchedAsLogInItem || !engine.status.isRunning { showSettings() }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { engine.stop() }

    func showSettings() {
        if window == nil {
            let new = NSWindow(
                contentRect: .zero,
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            new.title = "Hey Claude"
            new.titleVisibility = .hidden
            new.titlebarAppearsTransparent = true
            new.isOpaque = false
            new.backgroundColor = .clear
            new.isMovableByWindowBackground = true
            new.isReleasedWhenClosed = false
            new.delegate = self
            let content = NSHostingView(
                rootView: SettingsView().ignoresSafeArea().environmentObject(engine)
                    .environmentObject(updater)
                    .environmentObject(eleven))
            new.contentView = content
            new.setContentSize(content.fittingSize)
            new.center()
            window = new
        }
        NSApp.setActivationPolicy(.regular)  // in the Dock while the window is open
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
