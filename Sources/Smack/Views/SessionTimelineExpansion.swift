import SwiftUI

private struct SessionTimelineExpandedKey: EnvironmentKey {
    static var defaultValue: Binding<Bool> { .constant(false) }
}

extension EnvironmentValues {
    /// True while the Session Timeline fills the window below the title bar and beside the sidebar. Everything that
    /// surrounds it on its Page hides meanwhile; the timeline itself stays the same view, so its zoom, selection and
    /// loaded transcript are kept. Never stored: leaving the timeline ends it.
    var sessionTimelineExpanded: Binding<Bool> {
        get { self[SessionTimelineExpandedKey.self] }
        set { self[SessionTimelineExpandedKey.self] = newValue }
    }
}

struct SessionTimelineExpandButton: View {
    @Environment(\.sessionTimelineExpanded) private var expanded

    var body: some View {
        let isExpanded = expanded.wrappedValue
        Button { expanded.wrappedValue.toggle() } label: {
            Label(isExpanded ? "Collapse" : "Expand",
                  systemImage: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(height: 24)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .help(isExpanded ? "Show the session list and figures again (E)" : "Fill the window with the timeline (E)")
    }
}
