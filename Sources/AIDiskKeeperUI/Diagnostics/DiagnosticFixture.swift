#if DEBUG
import DiskKeeperCore
import Foundation

/// QA only, compiled into Debug builds and nowhere else: `ADK_DIAG_FIXTURE=<file.json>` feeds fake MetricKit payloads
/// through the same path as real ones (so the enabled check and the cutoff still apply). A Release build has neither
/// this code nor the variable name.
enum DiagnosticFixture {
    static let variable = "ADK_DIAG_FIXTURE"

    /// `{"payloads":[{"timeStampBegin":"<ISO-8601 or now>","crashDiagnostics":[…],"hangDiagnostics":[…],
    /// "cpuExceptionDiagnostics":[…],"diskWriteExceptionDiagnostics":[…]}]}`; each diagnostic is MetricKit's own JSON.
    static func parse(_ data: Data, now: Date = Date()) -> [RawDiagnosticPayload] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payloads = root["payloads"] as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return payloads.map { p in
            var begin = now
            if let s = p["timeStampBegin"] as? String, s != "now", let d = iso.date(from: s) { begin = d }
            let categories: [(String, RawDiagnosticCategory)] = [
                ("crashDiagnostics", .crash), ("hangDiagnostics", .hang),
                ("cpuExceptionDiagnostics", .cpuException), ("diskWriteExceptionDiagnostics", .diskWriteException)]
            var items: [RawDiagnostic] = []
            for (key, category) in categories {
                for d in p[key] as? [Any] ?? [] {
                    if let json = try? JSONSerialization.data(withJSONObject: d) { items.append(RawDiagnostic(category: category, json: json)) }
                }
            }
            return RawDiagnosticPayload(begin: begin, diagnostics: items)
        }
    }

    /// The fixture file's bytes when the variable is set. Parsed at delivery time so `now` means "when it arrives".
    static func load(environment: [String: String] = ProcessInfo.processInfo.environment) -> Data? {
        guard let path = environment[variable] else { return nil }
        return FileManager.default.contents(atPath: path)
    }
}
#endif
