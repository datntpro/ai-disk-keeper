import DiskKeeperCore

enum MaintenanceCopy {
    static var title: String { loc("maintenance.title", "Maintenance") }
    static var intro: String {
        loc("maintenance.intro", "Two optional fixes for specific problems. Each runs one fixed command after you confirm, and macOS asks for your administrator password. Nothing runs on its own, and every run is written to the audit log.")
    }
    static var run: String { loc("maintenance.run", "Run…") }
    static var copy: String { loc("maintenance.copy", "Copy command") }
    static var copied: String { loc("maintenance.copied", "Copied") }
    static var cancel: String { loc("maintenance.cancel", "Cancel") }
    static var continueButton: String { loc("maintenance.continue", "Continue") }
    static var commandLabel: String { loc("maintenance.commandLabel", "Command that will run as administrator") }
    static var passwordNote: String {
        loc("maintenance.passwordNote", "macOS will ask for your administrator password. AI Disk Keeper never sees or stores it. If you prefer, copy the command and run it yourself in Terminal.")
    }
    static var running: String { loc("maintenance.running", "Running… macOS may be waiting for your password.") }
    static var done: String { loc("maintenance.done", "Done") }
    static var cancelled: String { loc("maintenance.outcome.cancelled", "Cancelled. Nothing was changed.") }
    static var timedOut: String { loc("maintenance.outcome.timedOut", "It took too long and was stopped.") }
    static var auditUnavailable: String {
        loc("maintenance.outcome.auditUnavailable", "The audit log couldn't be written, so nothing was run.")
    }
    static func failed(_ status: Int32) -> String { loc("maintenance.outcome.failed", "The command failed (exit status \(Int(status))).") }
    static var close: String { loc("maintenance.close", "Close") }

    static func name(_ a: MaintenanceAction) -> String {
        switch a {
        case .flushDNS: loc("maintenance.dns.name", "Flush the DNS cache")
        case .reindexSpotlight: loc("maintenance.spotlight.name", "Rebuild the Spotlight index")
        }
    }
    static func about(_ a: MaintenanceAction) -> String {
        switch a {
        case .flushDNS:
            loc("maintenance.dns.about", "For when a website or server name keeps resolving to an old address, for example after a DNS or network change. It clears the Mac's cached lookups; the next visit looks them up again.")
        case .reindexSpotlight:
            loc("maintenance.spotlight.about", "For when Spotlight search is missing files that are there. It erases and rebuilds the search index of the startup volume. Spotlight results can be incomplete and the Mac may be busier for a while (up to hours on a large disk) while it rebuilds.")
        }
    }
    static func confirmTitle(_ a: MaintenanceAction) -> String {
        switch a {
        case .flushDNS: loc("maintenance.dns.confirm", "Flush the DNS cache?")
        case .reindexSpotlight: loc("maintenance.spotlight.confirm", "Rebuild the Spotlight index?")
        }
    }
    static func success(_ a: MaintenanceAction) -> String {
        switch a {
        case .flushDNS: loc("maintenance.dns.done", "The DNS cache was flushed.")
        case .reindexSpotlight: loc("maintenance.spotlight.done", "Spotlight is rebuilding its index. Search results fill in as it goes.")
        }
    }
}
