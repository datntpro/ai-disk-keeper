import Foundation

public enum DiagnosticKind: String, Codable, Sendable, CaseIterable {
    case crash, hang
}

/// The readable part of a report: what the list and the GitHub text are built from.
public struct DiagnosticSummary: Codable, Sendable, Equatable {
    /// "EXC_BAD_ACCESS (SIGSEGV)"; nil for a hang or when MetricKit gave no exception.
    public var reason: String?
    /// The exception message, already redacted.
    public var message: String?
    /// Innermost first, at most 3: "Binary  symbol + offset".
    public var topFrames: [String]
    /// Hang duration in seconds.
    public var hangSeconds: Double?
    public var deviceType: String?

    public init(reason: String? = nil, message: String? = nil, topFrames: [String] = [], hangSeconds: Double? = nil,
                deviceType: String? = nil) {
        self.reason = reason
        self.message = message
        self.topFrames = topFrames
        self.hangSeconds = hangSeconds
        self.deviceType = deviceType
    }
}

/// One stored crash or hang: `{kind, date, appVersion, osVersion, summary, payload}` (+ `truncated` when cut).
public struct DiagnosticReport: Codable, Sendable, Equatable {
    public var kind: DiagnosticKind
    public var date: Date
    public var appVersion: String
    public var osVersion: String
    public var summary: DiagnosticSummary
    public var payload: DiagnosticJSON?
    public var truncated: Bool?

    public init(kind: DiagnosticKind, date: Date, appVersion: String, osVersion: String, summary: DiagnosticSummary,
                payload: DiagnosticJSON?, truncated: Bool? = nil) {
        self.kind = kind
        self.date = date
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.summary = summary
        self.payload = payload
        self.truncated = truncated
    }
}

/// Reads the summary out of one MetricKit diagnostic (as JSON). Every field is optional: a payload with no
/// exception and no call stack still gives a valid, if sparse, summary.
public enum DiagnosticSummarizer {
    public static func summarize(kind: DiagnosticKind, payload: DiagnosticJSON) -> (appVersion: String, osVersion: String, summary: DiagnosticSummary) {
        let meta = payload["diagnosticMetaData"] ?? .object([:])
        var app = meta["appVersion"]?.stringValue ?? ""
        if let build = meta["appBuildVersion"]?.stringValue, !build.isEmpty { app += app.isEmpty ? build : " (\(build))" }
        let summary = DiagnosticSummary(
            reason: kind == .crash ? reason(meta) : nil,
            message: message(meta),
            topFrames: topFrames(payload["callStackTree"]),
            hangSeconds: kind == .hang ? meta["hangDuration"]?.doubleValue : nil,
            deviceType: meta["deviceType"]?.stringValue)
        return (app, meta["osVersion"]?.stringValue ?? "", summary)
    }

    private static let exceptionTypes = [1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 4: "EXC_EMULATION",
                                         5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT", 7: "EXC_SYSCALL", 8: "EXC_MACH_SYSCALL",
                                         9: "EXC_RPC_ALERT", 10: "EXC_CRASH", 11: "EXC_RESOURCE", 12: "EXC_GUARD",
                                         13: "EXC_CORPSE_NOTIFY"]
    private static let signals = [1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 7: "SIGEMT",
                                  8: "SIGFPE", 9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV", 12: "SIGSYS", 13: "SIGPIPE",
                                  14: "SIGALRM", 15: "SIGTERM"]

    private static func reason(_ meta: DiagnosticJSON) -> String? {
        let type = meta["exceptionType"]?.intValue.flatMap { exceptionTypes[$0] ?? "EXC_\($0)" }
        let signal = meta["signal"]?.intValue.flatMap { signals[$0] ?? "SIG\($0)" }
        switch (type, signal) {
        case let (t?, s?): return "\(t) (\(s))"
        case let (t?, nil): return t
        case let (nil, s?): return s
        default: return meta["terminationReason"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private static func message(_ meta: DiagnosticJSON) -> String? {
        guard let r = meta["exceptionReason"] else { return nil }
        let text = r["composedMessage"]?.stringValue ?? r["message"]?.stringValue ?? r.stringValue
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func topFrames(_ tree: DiagnosticJSON?) -> [String] {
        guard let stacks = tree?["callStacks"]?.arrayValue, !stacks.isEmpty else { return [] }
        let stack = stacks.first { if case .bool(true)? = $0["threadAttributed"] { return true } else { return false } } ?? stacks[0]
        guard var node = stack["callStackRootFrames"]?.arrayValue?.first else { return [] }
        var chain = [node]
        while let subs = node["subFrames"]?.arrayValue, !subs.isEmpty, chain.count < 512 {
            node = subs.max { ($0["sampleCount"]?.intValue ?? 0) < ($1["sampleCount"]?.intValue ?? 0) } ?? subs[0]
            chain.append(node)
        }
        return chain.suffix(3).reversed().map(frameText)
    }

    private static func frameText(_ f: DiagnosticJSON) -> String {
        var parts: [String] = []
        if let b = f["binaryName"]?.stringValue, !b.isEmpty { parts.append(b) }
        var tail = f["symbolName"]?.stringValue ?? ""
        if let off = (f["offsetIntoSymbol"] ?? f["offsetIntoBinaryTextSegment"])?.stringValue {
            tail += tail.isEmpty ? "+ \(off)" : " + \(off)"
        }
        if !tail.isEmpty { parts.append(tail) }
        return parts.joined(separator: "  ")
    }
}
