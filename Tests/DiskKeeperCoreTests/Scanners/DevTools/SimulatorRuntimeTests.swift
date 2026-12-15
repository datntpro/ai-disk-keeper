import XCTest
@testable import DiskKeeperCore

final class SimulatorRuntimeTests: XCTestCase {
    private typealias F = SimctlFixture
    private let rt17 = "com.apple.CoreSimulator.SimRuntime.iOS-17-5"
    private let rt18 = "com.apple.CoreSimulator.SimRuntime.iOS-18-0"

    private func fixture(devices: [(String, Bool, String, String?)] = [], deletes: Bool = true) throws -> SimctlFixture {
        let fx = try SimctlFixture()
        let runtimes = fx.runtimeJSON([
            (F.runtimeA, rt17, "17.5", true, "Disk Image"),
            (F.runtimeB, rt18, "18.0", false, "Bundled with Xcode"),
        ])
        try fx.installXcrun(listJSON: fx.listJSON(devices), runtimeJSON: runtimes, runtimeDeletes: deletes)
        return fx
    }

    // MARK: Parsing

    func testParseIsLenient() throws {
        let fx = try SimctlFixture()
        let json = fx.runtimeJSON([(F.runtimeA, rt17, "17.5", true, "Disk Image")])
            .dropLast() + #","BAD":{"identifier":"BAD"},"X":5}"#
        let list = try SimctlRuntimeList.parse(Data(json.utf8))
        XCTAssertEqual(list.map(\.identifier), [F.runtimeA])
        XCTAssertEqual(list.first?.displayName, "iOS 17.5 (21F79)")
        XCTAssertEqual(list.first?.sizeBytes, 7_000_000_000)
        XCTAssertThrowsError(try SimctlRuntimeList.parse(Data("[]".utf8)))
    }

    // MARK: Scanner

    func testOffersOnlyDeletableNonBundledRuntimesAsReviewWithVirtualPath() async throws {
        let fx = try fixture()
        let (items, warnings) = try await fx.runtimeScan()
        XCTAssertTrue(warnings.isEmpty)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(item.tier, .review)
        XCTAssertTrue(item.isVirtual)
        XCTAssertEqual(item.ruleID, SimctlToolCommands.runtimeRuleID)
        XCTAssertEqual(item.sizeAllocated, 7_000_000_000)
        XCTAssertEqual(item.cleanupMethod, .toolCommand(command: "xcrun", arguments: ["simctl", "runtime", "delete", F.runtimeA]))
        XCTAssertEqual(fx.argvLog, ["simctl runtime list -j", "simctl list devices --json"], "two read subcommands, once each")
    }

    func testRuntimeWithRunningSimulatorIsKept() async throws {
        let fx = try fixture(devices: [(F.udidA, true, "Booted", nil)])
        let scanned = try await fx.runtimeScan().items
        let item = try XCTUnwrap(scanned.first)
        XCTAssertEqual(item.tier, .keep)
    }

    func testRuntimeWithAnyNonShutdownSimulatorIsKept() async throws {
        for state in ["Booting", "Shutting Down", "Creating"] {
            let fx = try fixture(devices: [(F.udidA, true, state, nil)])
            let scanned = try await fx.runtimeScan().items
            XCTAssertEqual(scanned.first?.tier, .keep, state)
        }
        let blocked = try fixture(devices: [(F.udidA, true, "Shutting Down", nil)])
        let blockedResult = try await plan(blocked, item())
        XCTAssertNil(blockedResult, "revalidate blocks on any non-Shutdown state")
    }

    func testShutDownSimulatorsKeepReviewAndAreCounted() async throws {
        let fx = try fixture(devices: [(F.udidA, true, "Shutdown", nil), (F.udidB, true, "Shutdown", nil)])
        let scanned = try await fx.runtimeScan().items
        let item = try XCTUnwrap(scanned.first)
        XCTAssertEqual(item.tier, .review)
        XCTAssertNotEqual(item.tier, .safe)
        XCTAssertTrue(item.displayName.hasSuffix(SimulatorRuntimeScanner.countSuffix + "2"), item.displayName)
        XCTAssertTrue(item.explanation.contains("2 simulator"), item.explanation)
        XCTAssertTrue(item.explanation.contains("unavailable"))
    }

    func testRuntimesThatAreNotReadyAreNotOffered() async throws {
        let fx = try SimctlFixture()
        try fx.installXcrun(listJSON: fx.listJSON([]),
                            runtimeJSON: fx.runtimeJSON([(F.runtimeA, rt17, "17.5", true, "Disk Image")], state: "Deleting"))
        let items = try await fx.runtimeScan().items
        XCTAssertTrue(items.isEmpty)
        let blocked = try await plan(fx, item())
        XCTAssertNil(blocked, "a runtime that is already being deleted is not deleted again")
    }

    /// The runtime scanner owns the `simctl` virtual namespace: the engine must keep its items (it dropped them before).
    func testItemsSurviveTheScanEngine() async throws {
        let fx = try fixture()
        let engine = try ScanEngine.makeDefault(environment: fx.env, bundledRulesDirectory: nil, extraScanners: [fx.runtimeScanner()])
        var found: [ScanItem] = []
        for await event in try await engine.scan() {
            if case .itemFound(let i) = event, i.ruleID == SimctlToolCommands.runtimeRuleID { found.append(i) }
            if case .finished = event { break }
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(SimulatorRuntimeScanner().virtualNamespace, SimctlToolCommands.runtimeNamespace)
    }

    func testNoDeveloperDirectoryLaunchesNothing() async throws {
        let fx = try fixture()
        fx.hasDeveloperDir = false
        let (items, warnings) = try await fx.runtimeScan()
        XCTAssertTrue(items.isEmpty); XCTAssertTrue(warnings.isEmpty)
        XCTAssertFalse(fx.launched)
    }

    func testBadOutputBecomesOneWarning() async throws {
        let fx = try SimctlFixture()
        try fx.installXcrun(listJSON: "{}", runtimeJSON: "not json")
        let (items, warnings) = try await fx.runtimeScan()
        XCTAssertTrue(items.isEmpty)
        XCTAssertEqual(warnings.count, 1)
    }

    // MARK: Allowlist (argv ban)

    private func item(_ id: String = F.runtimeA, args: [String]? = nil, rule: String = SimctlToolCommands.runtimeRuleID,
                      path: String? = nil) -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: path ?? SimctlToolCommands.runtimePath(id)!), displayName: "iOS 17.5", tool: "dev-caches",
                 category: .systemJunk, sizeAllocated: 1, sizeLogical: 1, fileCount: 0, lastModified: nil, tier: .review,
                 explanation: "x", ruleID: rule,
                 cleanupMethod: .toolCommand(command: "xcrun", arguments: args ?? ["simctl", "runtime", "delete", id]))
    }

    func testExactBindingMatches() throws {
        let fx = try fixture()
        let m = try fx.registry().match(item(), environment: fx.env).get()
        XCTAssertEqual(m.argv, ["simctl", "runtime", "delete", F.runtimeA])
        XCTAssertEqual(m.spec.id, "simctl.runtime.delete")
    }

    func testRuntimeDeleteRefusals() throws {
        let fx = try fixture()
        let reg = fx.registry()
        func refused(_ i: ScanItem, _ why: String) {
            if case .success = reg.match(i, environment: fx.env) { XCTFail("accepted: \(why)") }
        }
        refused(item(args: ["simctl", "runtime", "delete", "all"]), "delete all")
        refused(item(args: ["simctl", "runtime", "delete", "--all"]), "flag")
        refused(item(args: ["simctl", "runtime", "delete", "-d", "1d"]), "age flags")
        refused(item(args: ["simctl", "runtime", "delete", F.runtimeA, F.runtimeB]), "two ids")
        refused(item(args: ["simctl", "runtime", "delete", F.runtimeB]), "id != item")
        refused(item(args: ["simctl", "runtime", "delete", F.runtimeA.lowercased()]), "lowercase")
        refused(item(args: ["simctl", "runtime", "add", F.runtimeA]), "add")
        refused(item(args: ["simctl", "runtime", "dyld_shared_cache", "update"]), "other runtime subcommand")
        refused(item(args: ["simctl", "erase", "all"]), "erase all")
        refused(item(rule: "dev-tools.simulator.runtime"), "non-reserved ruleID")
        refused(item(rule: SimctlToolCommands.ruleID), "device rule on a runtime path")
        refused(item(path: fx.home.abs("Library/Developer/CoreSimulator/\(F.runtimeA)")), "real path instead of virtual")
        refused(item(path: "/.aidiskkeeper-virtual/docker/runtimes/runtime/\(F.runtimeA)"), "wrong namespace")
    }

    func testReadSpecsAreNeverMatchedForCleanup() throws {
        let fx = try fixture()
        for args in [SimctlToolCommands.runtimeListArguments, SimctlToolCommands.allDevicesArguments] {
            if case .success = fx.registry().match(item(args: args), environment: fx.env) { XCTFail("matched read spec \(args)") }
        }
    }

    // MARK: Delete through the performer

    private func plan(_ fx: SimctlFixture, _ i: ScanItem) async throws -> ToolCommandResult? {
        let context = ToolCommandContext(environment: fx.env, runner: ToolCommandRunner())
        let spec = try fx.registry().match(i, environment: fx.env).get().spec
        let blockers = await spec.revalidate(context, i)
        guard blockers.isEmpty else { return nil }
        return ToolCommandResult(exitStatus: 0)
    }

    func testRevalidateBlocksWhenSimulatorRunsOrRuntimeGone() async throws {
        let booted = try fixture(devices: [(F.udidA, true, "Booted", nil)])
        let blocked = try await plan(booted, item())
        XCTAssertNil(blocked, "a running simulator blocks the delete")
        let free = try fixture()
        let ok = try await plan(free, item())
        XCTAssertNotNil(ok)
        let gone = try SimctlFixture()
        try gone.installXcrun(listJSON: "{}", runtimeJSON: "{}")
        let missing = try await plan(gone, item())
        XCTAssertNil(missing, "a runtime that is no longer installed is not deleted")
    }

    /// Real `simctl runtime delete` exits 0 and leaves the runtime listed as `Deleting` for a while: that is success.
    func testVerifyTreatsDeletingAsSuccessAndStuckReadyAsFailure() async throws {
        let fx = try fixtureDeleting()
        let context = ToolCommandContext(environment: fx.env, runner: ToolCommandRunner())
        _ = try await ToolCommandRunner().run(executable: URL(fileURLWithPath: fx.xcrun), arguments: ["simctl", "runtime", "delete", F.runtimeA],
                                              environment: context.baseEnvironment, timeout: .seconds(10), maxStdout: 1024)
        let result = await SimctlToolCommands.verifyRemoved(id: F.runtimeA, context: context, candidates: [fx.xcrun],
                                                            developer: fx.developer, attempts: 3, pause: .milliseconds(10))
        XCTAssertNil(result, "Deleting means the delete went through")
        let stuck = try fixture(deletes: true)
        let stuckContext = ToolCommandContext(environment: stuck.env, runner: ToolCommandRunner())
        let failure = await SimctlToolCommands.verifyRemoved(id: F.runtimeA, context: stuckContext, candidates: [stuck.xcrun],
                                                             developer: stuck.developer, attempts: 3, pause: .milliseconds(10))
        XCTAssertNotNil(failure, "still Ready after the bounded wait is a failure")
    }

    private func fixtureDeleting() throws -> SimctlFixture {
        let fx = try SimctlFixture()
        let ready = fx.runtimeJSON([(F.runtimeA, rt17, "17.5", true, "Disk Image")])
        let deleting = fx.runtimeJSON([(F.runtimeA, rt17, "17.5", true, "Disk Image")], state: "Deleting")
        try fx.installXcrun(listJSON: fx.listJSON([]), runtimeJSON: ready, afterDeleteJSON: deleting)
        return fx
    }

    func testPerformerDeletesAndVerifies() async throws {
        let fx = try fixture()
        let i = item()
        let spec = try fx.registry().match(i, environment: fx.env).get().spec
        let context = ToolCommandContext(environment: fx.env, runner: ToolCommandRunner())
        let run = try await ToolCommandRunner().run(executable: URL(fileURLWithPath: fx.xcrun),
                                                    arguments: ["simctl", "runtime", "delete", F.runtimeA],
                                                    environment: context.baseEnvironment, timeout: .seconds(10), maxStdout: 1024)
        XCTAssertEqual(run.exitStatus, 0)
        let after = await spec.verifyAfter?(context, i, run)
        XCTAssertNil(after, "the runtime is gone from the list")
        let stuck = try fixture(deletes: true)
        try stuck.installXcrun(listJSON: "{}", runtimeJSON: stuck.runtimeJSON([(F.runtimeA, rt17, "17.5", true, "Disk Image")]),
                               runtimeDeletes: false)
        let stuckSpec = try stuck.registry().match(i, environment: stuck.env).get().spec
        let ctx2 = ToolCommandContext(environment: stuck.env, runner: ToolCommandRunner())
        let failure = await stuckSpec.verifyAfter?(ctx2, i, run)
        XCTAssertNotNil(failure, "still listed after a clean exit is a failure")
    }
}
