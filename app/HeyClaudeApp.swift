import SwiftUI

@main
struct HeyClaudeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(delegate: delegate).environmentObject(delegate.engine)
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
    @EnvironmentObject var engine: Engine

    var body: some View {
        Text(engine.status.title)
        Button(engine.status.isRunning ? "Pause Listening" : "Start Listening") {
            engine.status.isRunning ? engine.stop() : engine.start()
        }
        Divider()
        Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
        Button("Quit Hey Claude") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let engine = Engine()
    private var window: NSWindow?
    private var pill: PillPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Stay in the menu bar when macOS opened us at login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        pill = PillPanel(state: engine.pill) { [engine] in engine.stopTalking() }
        engine.start()
        // Used by the automated screenshots: open with `--args -demo YES`.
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
                rootView: SettingsView().ignoresSafeArea().environmentObject(engine))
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
