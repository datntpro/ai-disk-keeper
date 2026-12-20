import Foundation

public enum RawDiagnosticCategory: String, Sendable { case crash, hang, cpuException, diskWriteException }

/// One MetricKit diagnostic, still as JSON.
public struct RawDiagnostic: Sendable {
    public var category: RawDiagnosticCategory
    public var json: Data
    public init(category: RawDiagnosticCategory, json: Data) { self.category = category; self.json = json }
}

/// One MetricKit diagnostic payload: the start of its reporting window and its diagnostics.
public struct RawDiagnosticPayload: Sendable {
    public var begin: Date
    public var diagnostics: [RawDiagnostic]
    public init(begin: Date, diagnostics: [RawDiagnostic]) { self.begin = begin; self.diagnostics = diagnostics }
}

/// Turns received payloads into stored reports.
public enum DiagnosticIngest {
    /// Keeps crash and hang diagnostics from payloads that begin at or after `enabledAt` (the latest time the
    /// user turned reports on). Everything else is dropped without being written. Returns the file names written.
    /// A payload dated in the future is kept as is.
    @discardableResult
    public static func ingest(_ payloads: [RawDiagnosticPayload], enabledAt: Date, redactor: Redactor, store: ReportStore) -> [String] {
        var written: [String] = []
        for payload in payloads where payload.begin >= enabledAt {
            for d in payload.diagnostics {
                let kind: DiagnosticKind
                switch d.category {
                case .crash: kind = .crash
                case .hang: kind = .hang
                case .cpuException, .diskWriteException: continue
                }
                guard let parsed = DiagnosticJSON.parse(d.json) else { continue }
                let redacted = redactor.redact(parsed)
                let s = DiagnosticSummarizer.summarize(kind: kind, payload: redacted)
                let report = DiagnosticReport(kind: kind, date: payload.begin, appVersion: s.appVersion, osVersion: s.osVersion,
                                              summary: s.summary, payload: redacted)
                if let name = try? store.save(report) { written.append(name) }
            }
        }
        return written
    }
}
