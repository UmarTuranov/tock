import SwiftUI

/// Black hardware, neutral greys and one amber accent borrowed from a stopwatch hand.
enum Theme {
    static let island = Color.black
    static let window = Color(white: 0.075)
    static let surface = Color.white.opacity(0.07)
    static let surfaceHover = Color.white.opacity(0.11)
    static let hairline = Color.white.opacity(0.08)
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.64)
    static let muted = Color.white.opacity(0.50)
    static let accent = Color(red: 1.0, green: 0.69, blue: 0.26)

    static let body = Font.system(size: 13)
    static let strong = Font.system(size: 13, weight: .medium)
    static let caption = Font.system(size: 11)
    static let title = Font.system(size: 16, weight: .semibold)

    /// The island opens with a soft overshoot and closes without one.
    static let open = Animation.spring(response: 0.44, dampingFraction: 0.76)
    static let close = Animation.spring(response: 0.36, dampingFraction: 0.9)
    static let peek = Animation.spring(response: 0.28, dampingFraction: 0.68)
    static let morph = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let quick = Animation.easeOut(duration: 0.14)
}

/// Content surfaces out of a light blur instead of popping in.
private struct Soften: ViewModifier {
    var amount: CGFloat
    func body(content: Content) -> some View {
        content
            .opacity(1 - amount)
            .blur(radius: 10 * amount)
            .scaleEffect(1 - 0.05 * amount, anchor: .top)
    }
}

extension AnyTransition {
    /// The old content leaves quickly; the new one waits until the shape has started to move.
    static var surface: AnyTransition {
        let soften = AnyTransition.modifier(active: Soften(amount: 1), identity: Soften(amount: 0))
        return .asymmetric(insertion: soften.animation(.easeOut(duration: 0.26).delay(0.06)),
                           removal: soften.animation(.easeIn(duration: 0.12)))
    }
}

/// The signature: a tiny stopwatch whose hand moves only while time is counted.
struct Dial: View {
    var seconds: TimeInterval
    var isRunning: Bool
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().strokeBorder(isRunning ? Theme.accent.opacity(0.4) : Theme.muted, lineWidth: 1.5)
            Capsule()
                .fill(isRunning ? Theme.accent : Theme.muted)
                .frame(width: 1.5, height: size * 0.34)
                .offset(y: -size * 0.15)
                .rotationEffect(.degrees(isRunning ? Double(Int(seconds)) * 6 : 0))
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.62), value: Int(seconds))
            Circle().fill(isRunning ? Theme.accent : Theme.muted).frame(width: 3, height: 3)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Keycap: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
    }
}

/// Hover, press and keyboard focus for every clickable thing.
struct PressStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    var kind: Kind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, kind: kind)
    }

    private struct Content: View {
        let configuration: Configuration
        let kind: Kind
        @State private var hover = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .lineLimit(1)
                .fixedSize()
                .font(Theme.strong)
                .foregroundStyle(kind == .primary ? Color.black : kind == .quiet && !hover ? Theme.secondary : Theme.primary)
                .padding(.horizontal, kind == .quiet ? 8 : 14)
                .frame(height: kind == .quiet ? 28 : 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
                .opacity(isEnabled ? 1 : 0.35)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(Theme.quick, value: configuration.isPressed)
                .animation(Theme.quick, value: hover)
                .onHover { hover = $0 }
                .contentShape(Rectangle())
        }

        private var fill: Color {
            switch kind {
            case .primary: return Color.white.opacity(hover ? 1 : 0.92)
            case .secondary: return hover ? Theme.surfaceHover : Theme.surface
            case .quiet: return hover ? Theme.surface : .clear
            }
        }
    }
}
