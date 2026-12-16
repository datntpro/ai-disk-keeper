import Foundation

/// The only two maintenance commands AI Disk Keeper can run, and the only way a command string exists in the app.
///
/// Security shape (keep it this small):
///  - A closed enum. There is no initializer from a string, no associated value, no argument of any kind, so no
///    user-controlled text can reach a command.
///  - Each command is one fixed literal with absolute executable paths. Nothing is interpolated, ever.
///  - The only way to run one is `MaintenanceRunner`, which hands the fixed AppleScript to `/usr/bin/osascript`, so
///    macOS shows its own administrator password prompt. There is no privileged helper and no stored credential.
///  - `copyCommand` is the same command for the user to paste into Terminal (with `sudo`), the alternative to the prompt.
public enum MaintenanceAction: String, CaseIterable, Sendable, Codable {
    case flushDNS
    case reindexSpotlight

    /// What runs as root, byte for byte. Absolute paths; `&&` so the second step only runs after the first succeeds.
    public var shellCommand: String {
        switch self {
        case .flushDNS: "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
        case .reindexSpotlight: "/usr/bin/mdutil -E /"
        }
    }

    /// The same command for pasting into Terminal. `sudo /bin/sh -c '…'` so every step (not just the first) runs as root,
    /// exactly like the administrator prompt. Safe to single-quote: the commands contain no quote characters (tested).
    public var copyCommand: String { "sudo /bin/sh -c '" + shellCommand + "'" }

    /// The one AppleScript that runs `shellCommand` through the macOS administrator prompt. Fixed text per action.
    var appleScript: String { "do shell script \"" + shellCommand + "\" with administrator privileges" }

    static let osascript = URL(fileURLWithPath: "/usr/bin/osascript")

    /// The exact argv `/usr/bin/osascript` is started with.
    var argv: [String] { ["-e", appleScript] }
}

/// What a run came to. The password prompt being dismissed is not a failure.
public enum MaintenanceOutcome: Sendable, Equatable {
    case succeeded
    case cancelled
    case failed(exitStatus: Int32, message: String)
    case timedOut
}

/// Runs one `MaintenanceAction` after the caller's confirm sheet, and writes the audit trail around it: an `intent`
/// line before the prompt, an outcome line after. If the audit line cannot be written the command is not run.
public struct MaintenanceRunner: Sendable {
    private let runner: any ToolProcessRunning
    private let audit: AuditLog
    private let clock: @Sendable () -> Date
    private let timeout: Duration

    public init(runner: any ToolProcessRunning = ToolCommandRunner(), audit: AuditLog,
                clock: @escaping @Sendable () -> Date = Date.init, timeout: Duration = .seconds(120)) {
        self.runner = runner; self.audit = audit; self.clock = clock; self.timeout = timeout
    }

    public func run(_ action: MaintenanceAction) async throws -> MaintenanceOutcome {
        let flowID = UUID()
        func record(_ phase: String, _ result: String?, _ status: Int32? = nil, _ error: String? = nil) -> MaintenanceAuditRecord {
            MaintenanceAuditRecord(timestamp: clock(), flowID: flowID, action: action.rawValue, command: action.shellCommand,
                                   phase: phase, result: result, exitStatus: status, error: error)
        }
        try await audit.appendMaintenanceEvent(record("intent", nil))
        let outcome: MaintenanceOutcome
        do {
            let r = try await runner.run(executable: MaintenanceAction.osascript, arguments: action.argv,
                                         environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"],
                                         timeout: timeout, maxStdout: 4 << 10)
            if r.timedOut { outcome = .timedOut }
            else if r.exitStatus == 0 { outcome = .succeeded }
            // osascript reports a dismissed password prompt as error -128 "User canceled."
            else if r.stderrTail.contains("(-128)") { outcome = .cancelled }
            else { outcome = .failed(exitStatus: r.exitStatus, message: String(r.stderrTail.suffix(300))) }
        } catch is CancellationError {
            try? await audit.appendMaintenanceEvent(record("result", "cancelled"))
            throw CancellationError()
        }
        switch outcome {
        case .succeeded: try? await audit.appendMaintenanceEvent(record("result", "succeeded", 0))
        case .cancelled: try? await audit.appendMaintenanceEvent(record("result", "cancelled"))
        case .failed(let status, let message): try? await audit.appendMaintenanceEvent(record("result", "failed", status, message))
        case .timedOut: try? await audit.appendMaintenanceEvent(record("result", "timedOut"))
        }
        return outcome
    }
}
