import XCTest
@testable import DiskKeeperCore

/// The command path is deliberately tiny: these tests pin it. Changing a command or adding one must change this file.
final class MaintenanceActionTests: XCTestCase {
    /// The allowlist: exactly these two strings may ever run as administrator.
    private static let allowed: Set<String> = [
        "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder",
        "/usr/bin/mdutil -E /",
    ]

    func testAllowlistIsExactlyTwoFixedStrings() {
        XCTAssertEqual(MaintenanceAction.allCases.count, 2)
        XCTAssertEqual(Set(MaintenanceAction.allCases.map(\.shellCommand)), Self.allowed)
        XCTAssertEqual(MaintenanceAction.flushDNS.shellCommand, "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder")
        XCTAssertEqual(MaintenanceAction.reindexSpotlight.shellCommand, "/usr/bin/mdutil -E /")
    }

    func testCopyCommandRunsTheWholeCommandAsRoot() {
        for a in MaintenanceAction.allCases { XCTAssertEqual(a.copyCommand, "sudo /bin/sh -c '" + a.shellCommand + "'") }
        XCTAssertEqual(MaintenanceAction.flushDNS.copyCommand,
                       "sudo /bin/sh -c '/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder'")
    }

    func testArgvIsExactlyOsascriptWithTheFixedScript() {
        for a in MaintenanceAction.allCases {
            XCTAssertEqual(a.argv, ["-e", "do shell script \"" + a.shellCommand + "\" with administrator privileges"])
            XCTAssertEqual(MaintenanceAction.osascript.path, "/usr/bin/osascript")
        }
    }

    func testEveryCommandUsesAbsoluteExecutablesAndNoShellMetacharactersBeyondTheFixedAnd() {
        for a in MaintenanceAction.allCases {
            let c = a.shellCommand
            for banned in ["`", "$", ";", "|", ">", "<", "\\", "\"", "'", "\n", "~", "*"] {
                XCTAssertFalse(c.contains(banned), "\(c) contains \(banned)")
            }
            XCTAssertEqual(c.components(separatedBy: " && ").count, a == .flushDNS ? 2 : 1)
            for step in c.components(separatedBy: " && ") { XCTAssertTrue(step.hasPrefix("/usr/"), step) }
        }
    }

    /// Every executable named in a command exists on this Mac (the wrong mdutil path once passed all other tests).
    func testEveryNamedExecutableExists() {
        for a in MaintenanceAction.allCases {
            for step in a.shellCommand.components(separatedBy: " && ") {
                let exe = String(step.split(separator: " ")[0])
                XCTAssertTrue(FileManager.default.isExecutableFile(atPath: exe), "\(exe) is not an executable on this system")
            }
        }
    }

    /// The enum has no way to carry text: no raw-value initializer from outside the two cases is usable as a command.
    func testUnknownRawValueDoesNotProduceAnAction() {
        XCTAssertNil(MaintenanceAction(rawValue: "rm -rf /"))
        XCTAssertNil(MaintenanceAction(rawValue: "/usr/bin/mdutil -E /"))
    }

    /// Argv-ban: nothing in the maintenance sources interpolates, spawns a shell, or builds a Process itself.
    func testMaintenanceSourceHasNoInterpolationShellOrProcess() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/DiskKeeperCore/Maintenance")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "path resolution broke")
        for url in files {
            let code = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                // The one allowed mention: the Terminal text from Copy command (never executed by the app).
                .filter { !$0.contains("public var copyCommand") }.joined(separator: "\n")
            for banned in ["\\(", "Process(", "NSTask", "posix_spawn", "/bin/sh", "/bin/zsh", "/bin/bash", "system(", "execv", "AuthorizationExecute", "SMJobBless", "SMAppService"] {
                XCTAssertFalse(code.contains(banned), "\(url.lastPathComponent) contains \(banned)")
            }
        }
    }
}

final class MaintenanceRunnerTests: XCTestCase {
    private func makeRunner(_ tool: FakeToolRunner, log: URL) -> (MaintenanceRunner, AuditLog) {
        let audit = AuditLog(fileURL: log)
        return (MaintenanceRunner(runner: tool, audit: audit, clock: { Date(timeIntervalSince1970: 1_000) }), audit)
    }

    private func lines(_ url: URL) throws -> [[String: Any]] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    func testRunsOnlyOsascriptWithTheFixedArgvAndAuditsIntentThenResult() async throws {
        let dir = try TemporaryDirectory()
        let log = dir.url.appendingPathComponent("audit.jsonl")
        let tool = FakeToolRunner()
        let (runner, _) = makeRunner(tool, log: log)
        for action in MaintenanceAction.allCases {
            let outcome = try await runner.run(action)
            XCTAssertEqual(outcome, .succeeded)
        }
        XCTAssertEqual(tool.calls.map(\.executable), ["/usr/bin/osascript", "/usr/bin/osascript"])
        XCTAssertEqual(tool.calls.map(\.arguments), MaintenanceAction.allCases.map(\.argv))
        for c in tool.calls { XCTAssertEqual(c.environment["PATH"], "/usr/bin:/bin:/usr/sbin:/sbin") }
        let l = try lines(log)
        XCTAssertEqual(l.map { $0["phase"] as? String }, ["intent", "result", "intent", "result"])
        XCTAssertEqual(l.map { $0["kind"] as? String }, Array(repeating: "maintenance", count: 4))
        XCTAssertEqual(l[0]["flowID"] as? String, l[1]["flowID"] as? String)
        XCTAssertNotEqual(l[0]["flowID"] as? String, l[2]["flowID"] as? String)
        XCTAssertEqual(l[0]["command"] as? String, MaintenanceAction.flushDNS.shellCommand)
        XCTAssertEqual(l[1]["result"] as? String, "succeeded")
        XCTAssertEqual(l[3]["command"] as? String, MaintenanceAction.reindexSpotlight.shellCommand)
    }

    func testDismissedPasswordPromptIsCancelledNotFailed() async throws {
        let dir = try TemporaryDirectory()
        let log = dir.url.appendingPathComponent("audit.jsonl")
        let tool = FakeToolRunner()
        tool.result = ToolCommandResult(exitStatus: 1, stderrTail: "execution error: User canceled. (-128)")
        let (runner, _) = makeRunner(tool, log: log)
        let outcome = try await runner.run(.flushDNS)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(try lines(log).last?["result"] as? String, "cancelled")
    }

    func testFailureAndTimeoutAreReportedAndAudited() async throws {
        let dir = try TemporaryDirectory()
        let log = dir.url.appendingPathComponent("audit.jsonl")
        let tool = FakeToolRunner()
        tool.result = ToolCommandResult(exitStatus: 3, stderrTail: "boom")
        let (runner, _) = makeRunner(tool, log: log)
        let failed = try await runner.run(.reindexSpotlight)
        XCTAssertEqual(failed, .failed(exitStatus: 3, message: "boom"))
        tool.result = ToolCommandResult(exitStatus: -1, timedOut: true)
        let timedOut = try await runner.run(.reindexSpotlight)
        XCTAssertEqual(timedOut, .timedOut)
        let l = try lines(log)
        XCTAssertEqual(l.compactMap { $0["result"] as? String }, ["failed", "timedOut"])
        XCTAssertEqual(l[1]["exitStatus"] as? Int, 3)
    }

    func testNothingRunsWhenTheIntentLineCannotBeWritten() async throws {
        let dir = try TemporaryDirectory()
        let log = dir.url.appendingPathComponent("audit.jsonl")
        let tool = FakeToolRunner()
        let (runner, audit) = makeRunner(tool, log: log)
        await audit._failAfter(0)
        do {
            _ = try await runner.run(.flushDNS)
            XCTFail("expected the audit failure to stop the run")
        } catch is AuditLogError {}
        XCTAssertTrue(tool.calls.isEmpty)
    }

    func testAuditHistoryAndReadSkipMaintenanceLines() async throws {
        let dir = try TemporaryDirectory()
        let log = dir.url.appendingPathComponent("audit.jsonl")
        let (runner, _) = makeRunner(FakeToolRunner(), log: log)
        _ = try await runner.run(.flushDNS)
        XCTAssertTrue(try AuditLog.read(log).isEmpty)
    }
}
