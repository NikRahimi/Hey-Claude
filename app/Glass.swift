import SwiftUI

/// The colour washed over the glass. "Clear" leaves it untinted.
enum Tint: String, CaseIterable, Identifiable {
    case clear, claude, blue, purple, pink, orange, green, graphite
    var id: String { rawValue }

    var color: Color? {
        switch self {
        case .clear: nil
        case .claude: .claudeOrange
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .graphite: .gray
        }
    }
}

extension Color {
    static let claudeOrange = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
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

/// The window itself: a sheet of clear glass. The desktop shows through it, and the
/// frosted panes that hold text float on top.
struct WindowBackground: View {
    let tint: Color?
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.clear.tint(tint?.opacity(0.18)), in: shape)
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

/// Lets neighbouring panes of glass blend and move as one material.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 8) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            plainButton(prominent)
        }
        #else
        plainButton(prominent)
        #endif
    }

    @ViewBuilder
    private func plainButton(_ prominent: Bool) -> some View {
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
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
