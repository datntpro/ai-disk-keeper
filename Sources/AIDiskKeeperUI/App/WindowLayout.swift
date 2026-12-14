import CoreGraphics

/// Widths of the main window and its columns. The window must fit a 1024-pt screen (11" MacBook Air, scaled
/// displays, VMs). A system inspector column does not fit there: the split view keeps demanding room for all columns
/// (even a collapsed sidebar), clipping content or throwing an AppKit constraint-loop exception. So below
/// `dockedInspectorMinWidth` the inspector floats over the detail column instead (`WindowPanes`).
enum WindowLayout {
    static let sidebarMinWidth: CGFloat = 190
    static let sidebarIdealWidth: CGFloat = 220
    static let sidebarMaxWidth: CGFloat = 280
    static let inspectorMinWidth: CGFloat = 260
    static let inspectorIdealWidth: CGFloat = 300
    static let inspectorMaxWidth: CGFloat = 320
    /// Measured, not derived: with the inspector docked, macOS 26.2 keeps the split view 1368 pt wide (more than the
    /// column minimums add up to), clipping both sides of any narrower window. The default window is narrower than
    /// this, so it uses the overlay.
    static let measuredDockedSplitWidth: CGFloat = 1368
    static let dockedInspectorMinWidth: CGFloat = 1400
    static let defaultWindowSize = CGSize(width: 1200, height: 760)
    /// Every module view must lay out inside this (`NarrowWidthRenderTests`).
    /// The overlay inspector starts below the module header, so trailing header buttons stay clickable.
    static let overlayInspectorTopInset: CGFloat = 56
    static let detailMinWidth: CGFloat = 540
    static let windowMinWidth: CGFloat = 1000
    static let windowMinHeight: CGFloat = 540

    /// Cleanup History's run list and run detail, side by side inside the detail column.
    static let historyListMinWidth: CGFloat = 200
    static let historyDetailMinWidth: CGFloat = 300
    /// The Uninstaller's app list and app detail, same constraint.
    static let uninstallListMinWidth: CGFloat = 220
    static let uninstallDetailMinWidth: CGFloat = 310
}

/// Main-window sizing that the app target needs.
public enum MainWindow {
    /// The default size, shrunk to the screen so the first launch is never partly off-screen.
    public static func defaultSize(visible: CGSize?) -> CGSize {
        let size = WindowLayout.defaultWindowSize
        guard let visible else { return size }
        return CGSize(width: min(size.width, visible.width), height: min(size.height, visible.height))
    }

    /// `frame` (default or restored) moved, and shrunk if needed, to lie inside the screen's visible area.
    static func clamped(_ frame: CGRect, to visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width), height = min(frame.height, visible.height)
        return CGRect(x: min(max(frame.minX, visible.minX), visible.maxX - width),
                      y: min(max(frame.minY, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }
}
