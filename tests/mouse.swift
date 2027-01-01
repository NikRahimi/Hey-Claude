// Moves the real mouse and clicks, for the automated tests: mouse x y [click],
// mouse type words, or mouse open (Command-O)
import CoreGraphics
import Foundation

let parts = CommandLine.arguments
func press(_ key: CGKeyCode, _ text: String? = nil, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
        if let text { event?.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(30_000)
    }
}
if parts[1] == "type" {
    for letter in parts[2] { press(0, String(letter)) }
    exit(0)
}
if parts[1] == "open" {
    press(31, nil, .maskCommand)
    exit(0)
}
let point = CGPoint(x: Double(parts[1])!, y: Double(parts[2])!)
func send(_ type: CGEventType, _ place: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: place, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(60_000)
}
send(.mouseMoved, CGPoint(x: point.x - 3, y: point.y))
send(.mouseMoved, point)
if parts.count > 3 {
    send(.leftMouseDown, point)
    send(.leftMouseUp, point)
}
