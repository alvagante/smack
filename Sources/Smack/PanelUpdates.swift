import Foundation

/// Tells SwiftUI that Live Data changed, but only while the Panel can be seen. Background samples keep arriving for
/// alerts, Historical Data and the CLI, and announcing each of them would lay out a Page nobody is looking at.
/// Values stay current meanwhile; showing the Panel announces whatever was held back, once.
@MainActor
final class PanelUpdates {
    /// Starts true, so a model used without a Panel announces every change.
    private(set) var isVisible = true
    private var pending = false
    /// Set by the owning model to send its `objectWillChange`.
    var announce: () -> Void = {}

    /// Call before changing a value that views read.
    func willChange() {
        if isVisible { announce() } else { pending = true }
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        guard visible, pending else { return }
        pending = false
        announce()
    }
}
