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

/// The window itself: one sheet of glass that the desktop shows through.
struct WindowBackground: View {
    let tint: Color?
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular.tint(tint?.opacity(0.22)), in: shape)
        } else {
            frosted
        }
        #else
        frosted
        #endif
    }

    private var frosted: some View {
        ZStack {
            BehindWindowBlur()
            (tint ?? .clear).opacity(0.10)
        }
        .clipShape(shape)
    }
}

extension View {
    /// A quiet panel on top of the window's glass. Stacking more glass here
    /// would turn it milky and hide the effect.
    func panel(radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.primary.opacity(0.05), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.08)))
    }
}

struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
