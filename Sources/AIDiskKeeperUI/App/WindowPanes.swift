import CoreGraphics
import Observation

/// Which side panes of the main window are shown. A narrow window gets only one of them; what the narrow window hid
/// comes back when it is wide again.
@MainActor @Observable
final class WindowPanes {
    private(set) var sidebarShown = true
    /// Starts hidden until the window width is known, so the first layout is never over-constrained.
    private(set) var inspectorShown = false
    @ObservationIgnored private var inspectorWanted = true
    @ObservationIgnored private var sidebarAutoHidden = false
    @ObservationIgnored private var width: CGFloat?

    private var isNarrow: Bool { (width ?? 0) < WindowLayout.bothSidePanesMinWidth }

    func windowResized(to newWidth: CGFloat) {
        width = newWidth
        if isNarrow {
            if sidebarShown, inspectorShown { inspectorShown = false }
        } else {
            if sidebarAutoHidden { sidebarShown = true; sidebarAutoHidden = false }
            if inspectorShown != inspectorWanted { inspectorShown = inspectorWanted }
        }
    }

    /// The user (toolbar button, or the system) shows or hides the inspector.
    func setInspector(_ shown: Bool) {
        guard shown != inspectorShown else { return }
        inspectorWanted = shown
        if shown, isNarrow, sidebarShown {
            sidebarShown = false   // before the inspector appears: never all three at once
            sidebarAutoHidden = true
        }
        inspectorShown = shown
        if !shown, sidebarAutoHidden {
            sidebarShown = true
            sidebarAutoHidden = false
        }
    }

    func setSidebar(_ shown: Bool) {
        guard shown != sidebarShown else { return }
        sidebarAutoHidden = false
        if shown, isNarrow, inspectorShown { inspectorShown = false }
        sidebarShown = shown
    }
}
