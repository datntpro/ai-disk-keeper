import AppKit
import SwiftUI

/// App-menu About / Check for Updates, and the Help menu (report, crash reports, privacy, license, source).
public struct AppInfoCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(loc("menu.app.about", "About AI Disk Keeper")) { AboutPanel.show() }
            Button(loc("menu.app.checkUpdates", "Check for Updates…")) { NSWorkspace.shared.open(AppLinks.releases) }
        }
        CommandGroup(replacing: .help) {
            Button(loc("menu.help.report", "Report a Problem…")) { ReportProblem.start() }
            Button(loc("menu.help.crashReports", "Show Crash Reports")) { ReportProblem.revealDiagnosticReports() }
            Divider()
            Button(loc("menu.help.privacy", "Privacy Policy")) { NSWorkspace.shared.open(AppLinks.privacy) }
            Button(loc("menu.help.license", "License")) { NSWorkspace.shared.open(AppLinks.license) }
            Button(loc("menu.help.github", "AI Disk Keeper on GitHub")) { NSWorkspace.shared.open(AppLinks.repo) }
        }
    }
}
