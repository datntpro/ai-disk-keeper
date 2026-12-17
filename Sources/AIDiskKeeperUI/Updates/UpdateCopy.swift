enum UpdateCopy {
    static var section: String { loc("updates.settings.title", "Updates") }
    static var automatic: String { loc("updates.settings.automatic", "Check for updates automatically") }
    static var checkNow: String { loc("updates.settings.checkNow", "Check for Updates…") }
    static var note: String {
        loc("updates.settings.note", "When this is on, AI Disk Keeper asks the update server once a day whether a newer version exists. That request is all that is sent: no ID, no system information and nothing about your files. The server only counts how many requests it gets. An update is never installed without your approval, and it must carry a valid signature from the developer.")
    }
    static var unavailable: String {
        loc("updates.settings.unavailable", "Updates are only available in the packaged app. “Check for Updates…” opens the releases page instead.")
    }
}
