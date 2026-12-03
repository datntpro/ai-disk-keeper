import CoreGraphics

/// Minimum widths of the main window and its three columns. The window must fit a 1024-pt screen (11" MacBook Air,
/// scaled displays, VMs), so the column minimums plus the two dividers stay within `windowMinWidth`.
enum WindowLayout {
    static let sidebarMinWidth: CGFloat = 190
    static let inspectorMinWidth: CGFloat = 260
    /// Every module view must lay out inside this (`NarrowWidthRenderTests`).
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
