import DiskKeeperCore
import Foundation

/// User-facing strings for agent log archiving (H8). Every key uses `logzip.` so `scripts/l10n/H8.vi.py` owns it.
public enum LogArchiveCopy {
    private static func bytes(_ n: Int64) -> String { Formatting.bytes(n) }

    // Action picker & review sheet
    public static var actionLabel: String { loc("logzip.action.label", "Action") }
    public static var actionTrash: String { loc("logzip.action.trash", "Move to Trash") }
    public static var actionCompress: String { loc("logzip.action.compress", "Compress") }
    public static var actionCompressOption: String {
        loc("logzip.action.compressOption", "Compress (keeps a copy, about 90% smaller)")
    }
    public static func reviewTitle(_ n: Int64) -> String {
        loc("logzip.review.title", "Compress \(bytes(n))?")
    }
    public static func reviewPreview(original: Int64, estimated: Int64) -> String {
        loc("logzip.review.preview",
            "Compress \(bytes(original)) → about \(bytes(estimated)); originals are removed after the copy is checked.")
    }
    public static var reviewFooterNote: String {
        loc("logzip.review.footer",
            "Originals are removed after the compressed copy is checked. Every action is recorded in the audit log.")
    }
    public static func confirm(_ n: Int64) -> String {
        loc("logzip.review.confirm", "Compress \(bytes(n))")
    }
    public static var trioWillCompress: String { loc("logzip.trio.willCompress", "Will compress") }
    public static var trioEstimated: String { loc("logzip.trio.estimated", "Estimated archive") }
    public static func rowEstimate(_ n: Int64) -> String {
        loc("logzip.row.estimate", "→ about \(bytes(n))")
    }
    public static func progress(done: Int, total: Int) -> String {
        loc("logzip.progress.title", "Compressing… \(Formatting.count(done)) of \(Formatting.count(total))")
    }

    // Results & outcomes
    public static var openArchiveFolder: String { loc("logzip.result.openArchive", "Archive folder") }
    public static var outcomeArchived: String { loc("logzip.outcome.archived", "Archived") }
    public static func outcomeArchivedTo(_ path: String) -> String {
        loc("logzip.outcome.archivedTo", "Archived to \(path)")
    }
    public static func resultSummaryArchived(items: Int, errors: Int, skipped: Int) -> String {
        loc("logzip.result.summary",
            "archived · \(CleanupCopy.resultItems(items)) · \(CleanupCopy.resultErrors(errors)) · \(Formatting.count(skipped)) skipped")
    }

    // History restore
    public static var restore: String { loc("logzip.history.restore", "Restore") }
    public static var historyArchived: String { loc("logzip.history.archived", "Archived") }
    public static var historyRestored: String { loc("logzip.history.restored", "Restored") }
    public static var historyRunRestored: String { loc("logzip.history.runRestored", "Restored") }
    public static func restoredTo(_ path: String) -> String {
        loc("logzip.history.restoredTo", "Restored to \(path)")
    }
    public static var archiveMissing: String {
        loc("logzip.history.archiveMissing", "Archive file is no longer on disk")
    }
    public static var alreadyRestored: String {
        loc("logzip.history.alreadyRestored", "Already restored")
    }
    public static var restoreFailed: String {
        loc("logzip.history.restoreFailed", "Couldn't restore archive")
    }
    public static var restoreExists: String {
        loc("logzip.history.restoreExists", "A file already exists at the original path, so it wasn't overwritten.")
    }

    // Settings
    public static var settingsSection: String { loc("logzip.settings.section", "Agent log archive") }
    public static func settingsMinAge(_ days: Int) -> String {
        loc("logzip.settings.minAge", "Only sessions older than \(days) days")
    }
    public static func settingsKeepNewest(_ count: Int) -> String {
        loc("logzip.settings.keepNewest", "Keep the newest \(count) sessions per project")
    }
    public static var settingsRevealArchive: String { loc("logzip.settings.reveal", "Reveal archive folder") }
    public static var settingsNote: String {
        loc("logzip.settings.note",
            "Compressed logs are verified before originals are removed. You can restore them anytime from Cleanup History.")
    }

    // Blockers
    public static var blockerNotCompressible: String {
        loc("logzip.blocker.notCompressible", "Only older AI agent session logs can be compressed.")
    }
    public static func blockerTooRecent(_ days: Int) -> String {
        loc("logzip.blocker.tooRecent", "Only sessions older than \(days) days can be compressed.")
    }
    public static func blockerKeepNewest(_ count: Int) -> String {
        loc("logzip.blocker.keepNewest", "Keep the newest \(count) sessions per project.")
    }
    public static var blockerDataless: String {
        loc("logzip.blocker.dataless", "This file is stored only in iCloud (dataless), so it wasn't compressed.")
    }
    public static var blockerInsufficientSpace: String {
        loc("logzip.blocker.insufficientSpace",
            "Not enough free disk space to compress safely (needs archive size plus 1 GB).")
    }
    public static var blockerVerifyFailed: String {
        loc("logzip.blocker.verifyFailed", "Compressed copy failed verification; the original was left untouched.")
    }
}
