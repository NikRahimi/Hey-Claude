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
                in: .rect(cornerRadius: radius, style: .continuous))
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

/// A floating pane of clear glass that holds text. A light wash of the window colour
/// keeps the text readable; "frost" is how strong it is, from 0 to 1.
struct Pane: ViewModifier {
    let radius: CGFloat
    /// A stronger colour of its own, for the pill. Others follow the settings.
    var color: Color?
    @AppStorage("tint") private var tint = Tint.clear
    @AppStorage("frost") private var frost = Pane.defaultFrost
    static let defaultFrost = 0.4

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(
                .clear.tint(wash.opacity(color == nil ? frost : 0.62)).interactive(),
                in: .rect(cornerRadius: radius, style: .continuous))
        } else {
            content.glass(color ?? tint.color, radius: radius)
        }
        #else
        content.glass(color ?? tint.color, radius: radius)
        #endif
    }

    @available(macOS 15, *)
    private var wash: Color {
        let base = Color(nsColor: .windowBackgroundColor)
        if let color { return Color.black.mix(with: color, by: 0.38) }
        return tint.color.map { base.mix(with: $0, by: 0.35) } ?? base
    }
}

extension View {
    func pane(radius: CGFloat, color: Color? = nil) -> some View {
        modifier(Pane(radius: radius, color: color))
    }

    /// Quieter than normal text, but still readable over glass.
    func quiet() -> some View { foregroundStyle(.primary.opacity(0.72)) }
}

/// Buttons that squash when pressed and spring back.
struct Springy: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.bouncy(duration: 0.35, extraBounce: 0.2), value: configuration.isPressed)
    }
}

/// Makes a pane spring into place when it appears.
struct SpringIn: ViewModifier {
    let delay: Double
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(landed || reduceMotion ? 1 : 0.94)
            .offset(y: landed || reduceMotion ? 0 : 22)
            .opacity(landed ? 1 : 0)
            .onAppear {
                withAnimation(.bouncy(duration: 0.5, extraBounce: 0.1).delay(delay)) { landed = true }
            }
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

/// Fades a scroll view's content out at the top and bottom, but only on a side where
/// there is more to see.
struct EdgeFade: ViewModifier {
    static let space = "edge fade"
    private let reach: CGFloat = 36
    @State private var content = CGRect.zero

    func body(content view: Content) -> some View {
        GeometryReader { outer in
            let above = min(1, max(0, -content.minY / reach))
            let below = min(1, max(0, (content.maxY - outer.size.height) / reach))
            view
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(ScrolledFrame.self) { content = $0 }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(1 - above), .black],
                                       startPoint: .top, endPoint: .bottom).frame(height: reach)
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(1 - below)],
                                       startPoint: .top, endPoint: .bottom).frame(height: reach)
                    }
                }
        }
    }
}

struct ScrolledFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

extension View {
    func fadesAtEdges() -> some View { modifier(EdgeFade()) }

    /// Goes on the content of a scroll view that uses fadesAtEdges.
    func reportsScroll() -> some View {
        background(GeometryReader {
            Color.clear.preference(key: ScrolledFrame.self,
                                   value: $0.frame(in: .named(EdgeFade.space)))
        })
    }
}
