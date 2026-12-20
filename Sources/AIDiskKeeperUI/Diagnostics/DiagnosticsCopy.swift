import DiskKeeperCore
import Foundation

enum DiagnosticsCopy {
    static var section: String { loc("diagnostics.settings.title", "Crash reports") }
    static var toggle: String { loc("diagnostics.settings.toggle", "Keep crash and hang reports on this Mac") }
    static func review(_ count: Int) -> String {
        let n = String(count)
        return loc("diagnostics.settings.review", "Review reports (\(n))…")
    }
    static var note: String {
        loc("diagnostics.settings.note", "Off by default. When on, macOS gives AI Disk Keeper reports about its own crashes and hangs. They stay on this Mac with your user name, computer name and home folder removed (max 20 reports, 2 MB, 90 days). Nothing is sent: you review each report and choose to copy, save or share it. A crash in the first day after you turn this on may be skipped.")
    }

    static var offTitle: String { loc("diagnostics.off.title", "Turn off crash reports?") }
    static func offText(_ count: Int) -> String {
        loc("diagnostics.off.text", "No new reports will be kept. You have \(count) saved reports on this Mac.")
    }
    static var offDelete: String { loc("diagnostics.off.delete", "Delete Saved Reports") }
    static var offKeep: String { loc("diagnostics.off.keep", "Keep Reports") }
    static var cancel: String { loc("diagnostics.common.cancel", "Cancel") }

    static var sheetTitle: String { loc("diagnostics.sheet.title", "Crash and hang reports") }
    static var empty: String { loc("diagnostics.sheet.empty", "No reports") }
    static var crash: String { loc("diagnostics.kind.crash", "Crash") }
    static var hang: String { loc("diagnostics.kind.hang", "Hang") }
    static func hang(seconds: Double) -> String {
        let value = seconds.formatted(.number.precision(.fractionLength(1)).locale(L10n.current.locale))
        let duration = loc("diagnostics.unit.seconds", "\(value) s")
        return loc("diagnostics.kind.hangFor", "Hang · \(duration)")
    }
    static func kindTitle(_ r: DiagnosticReport) -> String {
        if r.kind == .crash { return crash }
        if let s = r.summary.hangSeconds { return hang(seconds: s) }
        return hang
    }
    static var kindLabel: String { loc("diagnostics.detail.kind", "Kind") }
    static var dateLabel: String { loc("diagnostics.detail.date", "Date") }
    static var appLabel: String { loc("diagnostics.detail.app", "App") }
    static var macOSLabel: String { loc("diagnostics.detail.macos", "macOS") }
    static var reasonLabel: String { loc("diagnostics.detail.reason", "Reason") }
    static var topFrameLabel: String { loc("diagnostics.detail.topFrame", "Top frame") }
    static var rawLabel: String { loc("diagnostics.detail.raw", "Raw report (as stored on this Mac)") }
    static var truncatedNote: String { loc("diagnostics.detail.truncated", "This report was shortened to fit the size limit.") }

    static var copy: String { loc("diagnostics.action.copy", "Copy") }
    static var save: String { loc("diagnostics.action.save", "Save to File…") }
    static var github: String { loc("diagnostics.action.github", "Open GitHub Issue…") }
    static var delete: String { loc("diagnostics.action.delete", "Delete") }
    static var deleteAll: String { loc("diagnostics.action.deleteAll", "Delete All…") }
    static var deleteAllConfirm: String { loc("diagnostics.action.deleteAllConfirm", "Delete All") }
    static var done: String { loc("diagnostics.action.done", "Done") }
    static var deleteAllTitle: String { loc("diagnostics.deleteAll.title", "Delete all reports?") }
    static var deleteAllText: String { loc("diagnostics.deleteAll.text", "Every saved crash and hang report is removed from this Mac. This cannot be undone.") }
    static var saveFailed: String { loc("diagnostics.error.save", "The file could not be saved. Nothing was written.") }
    static var saveMessage: String { loc("diagnostics.save.message", "Save this report as a JSON file") }

    static var ghTitle: String { loc("diagnostics.github.title", "Open a GitHub issue with this summary?") }
    static var ghWarning: String { loc("diagnostics.github.warning", "GitHub issues are public. Anyone can read this text.") }
    static var ghTitleLabel: String { loc("diagnostics.github.titleLabel", "Title") }
    static var ghBodyLabel: String { loc("diagnostics.github.bodyLabel", "Text (exactly what will be filled in)") }
    static var ghNote: String {
        loc("diagnostics.github.note", "File paths, volume names, and your user and computer names are removed. The raw report is not included; to add it, use Copy and paste it yourself.")
    }
    static var ghOpen: String { loc("diagnostics.github.open", "Open in Browser") }

    /// The words inside the public text, in the app language.
    static var publicLabels: PublicSummary.Labels {
        var l = PublicSummary.Labels()
        l.app = loc("diagnostics.public.app", "App")
        l.macOS = loc("diagnostics.public.macos", "macOS")
        l.kind = loc("diagnostics.public.kind", "Kind")
        l.reason = loc("diagnostics.public.reason", "Reason")
        l.message = loc("diagnostics.public.message", "Message")
        l.topFrames = loc("diagnostics.public.topFrames", "Top frames")
        l.crash = crash
        l.hang = hang
        l.pathRemoved = loc("diagnostics.public.pathRemoved", "[path removed]")
        l.truncated = loc("diagnostics.public.truncated", "…(truncated)")
        l.seconds = loc("diagnostics.public.seconds", "s")
        return l
    }

    static func displayDate(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.current.locale))
    }

    /// "15.2 (24C101) · Mac15,3" (the platform name is dropped).
    static func osLine(_ r: DiagnosticReport) -> String {
        var os = r.osVersion
        if os.hasPrefix("macOS ") { os = String(os.dropFirst(6)) }
        return [os, r.summary.deviceType ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The first frame without the binary name: "ScanEngine.measure(_:) + 212".
    static func topFrame(_ r: DiagnosticReport) -> String? {
        guard let f = r.summary.topFrames.first else { return nil }
        let parts = f.components(separatedBy: "  ")
        return parts.count >= 2 ? parts[1...].joined(separator: "  ") : f
    }
}
