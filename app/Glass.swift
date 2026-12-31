import SwiftUI

/// The colour washed over the glass. "Clear" leaves it untinted.
enum Tint: String, CaseIterable, Identifiable {
    case clear, blue, purple, pink, orange, green, graphite
    var id: String { rawValue }

    var color: Color? {
        switch self {
        case .clear: nil
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .graphite: .gray
        }
    }
}

extension View {
    /// Apple's Liquid Glass on macOS 26 and later, frosted glass before that.
    @ViewBuilder
    func glass(_ tint: Color? = nil, strength: Double = 0.16, radius: CGFloat = 20,
               interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(
                .regular.tint(tint?.opacity(strength)).interactive(interactive),
                in: .rect(cornerRadius: radius))
        } else {
            frosted(tint, strength, radius)
        }
        #else
        frosted(tint, strength, radius)
        #endif
    }

    private func frosted(_ tint: Color?, _ strength: Double, _ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.regularMaterial, in: shape)
            .background((tint ?? .clear).opacity(strength), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.18)))
    }
}

/// Lets the desktop show through the window, blurred.
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
