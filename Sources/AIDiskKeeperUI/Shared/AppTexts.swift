import DiskKeeperCore
import Foundation

/// Localized explanations for the Applications list's app-bundle items (`apps.bundle`). Core writes English; the text
/// is chosen from the item's English explanation, so a changed Core string falls back to English rather than lying.
enum AppTexts: Sendable {
    nonisolated static func text(for item: ScanItem) -> ScannerTexts.Text? {
        guard item.ruleID == "apps.bundle", let e = explanation(for: item.explanation) else { return nil }
        return ScannerTexts.Text(name: nil, explanation: e)
    }

    nonisolated static func explanation(for english: String) -> String? {
        switch english {
        case "Part of macOS or Apple software. Shown for size only; it can't be removed here.":
            loc("apps.explain.apple", "Part of macOS or Apple software. Shown for size only; it can't be removed here.")
        case "Lives on the protected system volume. Shown for size only.":
            loc("apps.explain.systemVolume", "Lives on the protected system volume. Shown for size only.")
        case "A link to an app stored elsewhere. Shown for size only.":
            loc("apps.explain.symlink", "A link to an app stored elsewhere. Shown for size only.")
        case "Inside a sub-folder of Applications (a suite or vendor folder). Shown for size only.":
            loc("apps.explain.notTopLevel", "Inside a sub-folder of Applications (a suite or vendor folder). Shown for size only.")
        case "Installed for all users (not owned by you). Remove it from Finder; you may need an administrator password.":
            loc("apps.explain.notOwned", "Installed for all users (not owned by you). Remove it from Finder; you may need an administrator password.")
        case "This app has no bundle identifier. Shown for size only.":
            loc("apps.explain.noBundleID", "This app has no bundle identifier. Shown for size only.")
        case "Mac App Store app. Moves to the Trash; its leftover files can be reviewed too.":
            loc("apps.explain.appStore", "Mac App Store app. Moves to the Trash; its leftover files can be reviewed too.")
        case "Moves to the Trash; its leftover files can be reviewed too.":
            loc("apps.explain.trash", "Moves to the Trash; its leftover files can be reviewed too.")
        default: nil
        }
    }
}
