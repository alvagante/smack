import SwiftUI

private struct PageSettingsKey: EnvironmentKey {
    static let defaultValue: PageSettingsState? = nil
}

private struct PageDetailsKey: EnvironmentKey {
    static let defaultValue: PageDetails? = nil
}

/// The Details state of a Page that has some, and how to change it.
struct PageDetails {
    let isShown: Bool
    let toggle: @MainActor @Sendable () -> Void
}

extension EnvironmentValues {
    /// Nil on Pages that always show everything.
    var pageDetails: PageDetails? {
        get { self[PageDetailsKey.self] }
        set { self[PageDetailsKey.self] = newValue }
    }

    /// Set by the Panel for the current Page, so the shared page header can offer its Settings button.
    var pageSettings: PageSettingsState? {
        get { self[PageSettingsKey.self] }
        set { self[PageSettingsKey.self] = newValue }
    }
}

/// Shows or hides the rest of a concise Page; each Page remembers its own choice.
struct PageDetailsButton: View {
    @Environment(\.pageDetails) private var details

    var body: some View {
        if let details {
            Button(details.isShown ? "Hide Details" : "Details", systemImage: details.isShown ? "chevron.up" : "chevron.down") { details.toggle() }
                .controlSize(.large)
                .fixedSize()
                .keyboardShortcut("i", modifiers: .command)
                .help((details.isShown ? "Show only the most important information" : "Show everything this page has") + " (⌘I)")
        }
    }
}

/// The one Settings button every Page has, always last in its header. Nothing outside the Panel, such as in previews.
struct PageSettingsButton: View {
    @Environment(\.pageSettings) private var state

    var body: some View {
        if let state { Control(state: state) }
    }

    private struct Control: View {
        @ObservedObject var state: PageSettingsState

        var body: some View {
            Button { state.toggle() } label: {
                Label("Settings", systemImage: "slider.horizontal.3")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .background(Color.primary.opacity(state.isOpen ? 1 : 0.78), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .keyboardShortcut(",", modifiers: [.command, .shift])
            .help("Settings for this page (⇧⌘,)")
            .accessibilityLabel("Page settings")
            .accessibilityAddTraits(state.isOpen ? .isSelected : [])
        }
    }
}

/// The current Page's Settings Pane over its right side; clicking the Page, Escape or Close puts it away.
struct PageSettingsPanel: View {
    let store: MonitorStore
    let pane: SettingsPane
    @ObservedObject var state: PageSettingsState

    var body: some View {
        if state.isOpen {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.08)
                    .contentShape(Rectangle())
                    .onTapGesture { state.close() }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(16)
                    Divider()
                    SettingsView(store: store, page: pane)
                    Divider()
                    Button("Open App Settings") { store.route = .settings }
                        .buttonStyle(.link)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
                .frame(width: 420)
                .frame(maxHeight: 640)
                .background(MonitorStyle.page)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
                .padding(MonitorStyle.inset)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(pane.title) settings")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(pane.title) settings").font(.headline)
                Text(Self.scope(pane)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Close") { state.close() }.keyboardShortcut(.cancelAction).controlSize(.small)
        }
    }

    /// Says when a change here reaches further than the Page it was opened from.
    static func scope(_ pane: SettingsPane) -> String {
        let pages = pane.pages.map(\.title)
        return pages.count > 1 ? "Shared by \(pages.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))" : "For this page"
    }
}
