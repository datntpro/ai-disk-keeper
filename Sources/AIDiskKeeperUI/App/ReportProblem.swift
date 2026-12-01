import AppKit
import Foundation

/// "Report a Problem…": opens a pre-filled GitHub issue. The body carries only app/OS/arch/language, never paths or names.
@MainActor
enum ReportProblem {
    static func start() {
        let alert = NSAlert()
        alert.messageText = loc("report.title", "Report a problem")
        alert.informativeText = loc("report.message", "This opens a new public issue on GitHub with your app and macOS version filled in. Don't paste file paths or names you want to keep private. If the app crashed, attach the newest AIDiskKeeper report from the Crash Reports folder (Help › Show Crash Reports).")
        alert.addButton(withTitle: loc("report.open", "Open GitHub"))
        alert.addButton(withTitle: loc("report.cancel", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(issueURL())
    }

    static func revealDiagnosticReports() {
        let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/DiagnosticReports")
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    static func issueBody(info: [String: Any]? = Bundle.main.infoDictionary,
                          osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
                          language: String = L10n.languageCode) -> String {
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return """
        **What happened?**


        **Steps to reproduce**


        ---
        App: \(short) (\(build))
        macOS: \(osVersion)
        Mac: \(arch)   App language: \(language)
        """
    }

    /// Pure, so tests can inspect it.
    static func issueURL(info: [String: Any]? = Bundle.main.infoDictionary,
                         osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
                         language: String = L10n.languageCode) -> URL {
        var c = URLComponents(url: AppLinks.newIssue, resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "title", value: ""),
            URLQueryItem(name: "body", value: issueBody(info: info, osVersion: osVersion, language: language)),
        ]
        return c.url ?? AppLinks.newIssue
    }
}
