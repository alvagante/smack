import SwiftUI

private struct OnScreenKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the window is open but cannot be seen: minimized, covered or on another Space. SwiftUI keeps
    /// redrawing ticking views there, so anything that redraws on a timer reads this and holds still.
    var isOnScreen: Bool {
        get { self[OnScreenKey.self] }
        set { self[OnScreenKey.self] = newValue }
    }
}

/// Passes the window's visibility down to the views inside it.
struct OnScreenEnvironment: ViewModifier {
    @ObservedObject var visibility: PanelVisibility

    func body(content: Content) -> some View {
        content.environment(\.isOnScreen, visibility.visible)
    }
}

/// A date that counts on screen without a model update per second, and holds still while nobody can see it.
struct TickingDate: View {
    let date: Date
    let style: Text.DateStyle
    @Environment(\.isOnScreen) private var isOnScreen

    var body: some View { Self.text(date, style: style, isOnScreen: isOnScreen) }

    static func text(_ date: Date, style: Text.DateStyle, isOnScreen: Bool) -> Text {
        isOnScreen ? Text(date, style: style) : Text(verbatim: Formatting.date(date))
    }
}
