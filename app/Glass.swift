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

/// A floating pane that holds text. A light wash of the window colour keeps the text
/// readable; "frost" is how strong it is, from 0 to 1.
struct Pane: ViewModifier {
    enum Kind {
        case glass  // real glass, for what stays still
        case light  // looks much the same but is far cheaper to draw, for what scrolls
        case alone  // the pill, which has no window behind it and needs more wash
    }

    let radius: CGFloat
    let kind: Kind
    @AppStorage("tint") private var tint = Tint.clear
    @AppStorage("frost") private var frost = Pane.defaultFrost
    static let defaultFrost = 0.4

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            switch kind {
            case .light:
                content.background {
                    shape.fill(wash.opacity(frost))
                        .overlay(shape.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.14)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                }
            case .glass:
                content.glassEffect(.clear.tint(wash.opacity(frost)), in: shape)
            case .alone:
                content.glassEffect(.regular.tint(wash.opacity(min(0.9, frost + 0.2))), in: shape)
            }
        } else {
            content.glass(tint.color, radius: radius)
        }
        #else
        content.glass(tint.color, radius: radius)
        #endif
    }

    @available(macOS 15, *)
    private var wash: Color {
        let base = Color(nsColor: .windowBackgroundColor)
        return tint.color.map { base.mix(with: $0, by: 0.35) } ?? base
    }
}

extension View {
    func pane(radius: CGFloat, _ kind: Pane.Kind = .glass) -> some View {
        modifier(Pane(radius: radius, kind: kind))
    }

    /// Quieter than normal text, but still readable over glass.
    func quiet() -> some View { foregroundStyle(.primary.opacity(0.84)) }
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
    // Only these are kept, so nothing is redone while scrolling through the middle.
    @State private var above = 0.0
    @State private var below = 0.0

    func body(content view: Content) -> some View {
        GeometryReader { outer in
            view
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(ScrolledFrame.self) { content in
                    let top = min(1, max(0, -content.minY / reach))
                    let bottom = min(1, max(0, (content.maxY - outer.size.height) / reach))
                    if top != above { above = top }
                    if bottom != below { below = bottom }
                }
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
