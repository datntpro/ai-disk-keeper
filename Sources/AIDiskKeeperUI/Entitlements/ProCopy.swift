enum ProCopy {
    static var full: String { loc("pro.badge.full", "Pro — free during beta") }
    static var help: String { loc("pro.badge.help", "A Pro feature. It's free while AI Disk Keeper is in public beta.") }
    static var settingsTitle: String { loc("pro.settings.title", "Pro features") }
    static var settingsNote: String {
        loc("pro.settings.note", "Features marked PRO are free during the public beta. Safety features (the audit log, protected folders, Keep and the preview before cleanup) are always free.")
    }
}
