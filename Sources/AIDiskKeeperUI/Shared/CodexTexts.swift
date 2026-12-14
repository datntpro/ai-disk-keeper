import DiskKeeperCore
import Foundation

/// Display name for a Codex per-day session folder (`sessions/YYYY/MM/DD`): the folder is just "14", so show the date.
enum CodexTexts: Sendable {
    nonisolated static let ruleID = "codex.sessions"

    nonisolated static func text(for item: ScanItem) -> ScannerTexts.Text? {
        guard item.ruleID == ruleID, let day = sessionDay(path: item.path) else { return nil }
        return ScannerTexts.Text(name: name(for: day), explanation: nil)
    }

    /// Parses `YYYY/MM/DD` from the last three path components; nil (fall back to the folder name) when they are not a valid date.
    nonisolated static func sessionDay(path: String) -> DateComponents? {
        let parts = path.split(separator: "/").suffix(3).map(String.init)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = DateComponents(calendar: cal, year: y, month: m, day: d)
        guard c.isValidDate else { return nil }
        return c
    }

    nonisolated static func name(for day: DateComponents, locale: Locale = L10n.locale) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = cal.date(from: day) else { return "" }
        let f = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: cal, timeZone: cal.timeZone)
        return loc("codex.sessionDay", "Codex sessions · \(date.formatted(f))")
    }
}
