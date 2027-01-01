// Moves the real mouse and clicks, for the automated tests: mouse x y [click]
import CoreGraphics
import Foundation

let parts = CommandLine.arguments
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
