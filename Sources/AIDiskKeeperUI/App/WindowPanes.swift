import AppKit
import Observation

/// How the main window shows its inspector. A wide window docks it as a column (shown unless the user closed it).
/// A narrow window never adds a column: the inspector opens on request as an overlay on the detail column, which
/// changes no layout minimum.
@MainActor @Observable
final class WindowPanes {
    /// Until the window width is known: narrow, so the first layout is never over-constrained.
    private(set) var isNarrow = true
    private var wantsDocked = true
    private var overlayOpen = false

    /// Views covering the module content and the overlay inspector, so tests can read their frames in window coordinates.
    @ObservationIgnored weak var contentProbe: NSView?
    @ObservationIgnored weak var inspectorProbe: NSView?

    /// How far down the module content its header controls reach, as measured by the module (`reservesInspectorClearance`).
    /// The overlay inspector starts below it so those controls stay clickable, however the header wraps.
    private(set) var overlayClearance: CGFloat = 0
    func setClearance(_ value: CGFloat) { if abs(value - overlayClearance) > 0.5 { overlayClearance = value } }

    var dockedInspectorShown: Bool { !isNarrow && wantsDocked }
    var overlayInspectorShown: Bool { isNarrow && overlayOpen }
    var inspectorShown: Bool { dockedInspectorShown || overlayInspectorShown }

    func windowResized(to width: CGFloat) {
        let narrow = width < WindowLayout.dockedInspectorMinWidth
        guard narrow != isNarrow else { return }
        isNarrow = narrow
        overlayOpen = false
    }

    func setInspector(_ shown: Bool) {
        if isNarrow { overlayOpen = shown } else { wantsDocked = shown }
    }
}
