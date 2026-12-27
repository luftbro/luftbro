import SwiftUI

extension AnyTransition {
    /// Rows that come in from below (Now Playing bar): sliding, or
    /// only fading when Reduce Motion is on (System Settings → Accessibility
    /// → Display).
    static func slideUp(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }
}

extension ShapeStyle where Self == Color {
    /// Secondary text on the film's wash (remote, library, player rows): a
    /// little lighter than the system grey, which is faint there. A plain colour, not a hierarchy level:
    /// `Text.foregroundStyle(.secondary)` ignores levels set further up.
    static var washSecondary: Color { Color.white.opacity(0.68) }
}

/// A filled button in the accent, with dark text (`.borderedProminent` always
/// has white, too faint on it). Keeps its colour when the window is inactive:
/// the remote is used beside other apps.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    /// The one primary button of a screen (Resume, Choose File…).
    var large = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(large ? .title3.weight(.semibold) : .callout.weight(.semibold))
            .foregroundStyle(Brand.ink)
            .lineLimit(1)
            .padding(.horizontal, large ? 20 : 12)
            .padding(.vertical, large ? 8 : 4)
            .frame(minHeight: large ? 40 : 26)
            .background(Capsule().fill(.tint))
            .brightness(hovering && enabled ? 0.05 : 0)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}
