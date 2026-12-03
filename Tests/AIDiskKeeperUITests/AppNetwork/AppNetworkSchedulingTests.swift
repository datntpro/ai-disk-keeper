import AppKit
import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

/// Stands in for `nettop`: counts launches and reports counters that grow on every one.
private final class CountingNettop: ToolProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _spawns = 0
    var fail = false
    var spawns: Int { lock.withLock { _spawns } }

    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration,
             maxStdout: Int) async throws -> ToolCommandResult {
        let n = lock.withLock { _spawns += 1; return _spawns }
        let out = "Helper.10,\(n * 40_000),\(n * 4_000),\nHelper (GPU).11,\(n * 40_000),0,\ncurl.12,\(n * 400),0,\n"
        return ToolCommandResult(exitStatus: fail ? 1 : 0, stdout: Data(out.utf8))
    }
}

@MainActor
private final class FakeIdentities: AppIdentityResolving {
    private(set) var resets = 0
    func identity(pid: Int32, name: String) -> AppIdentity {
        name.hasPrefix("Helper") ? AppIdentity(id: "/Applications/Browser.app", name: "Browser") : AppIdentity(id: name, name: name)
    }
    func reset() { resets += 1 }
}

@MainActor
private struct Rig {
    let base = MonitorRig()
    let nettop = CountingNettop()
    let identities = FakeIdentities()
    let time = VirtualTime()
    let model: AppNetworkModel
    let scheduler: MonitorScheduler

    init() {
        let time = self.time
        // The loop's own sleep never ends by itself, so tests drive further readings with `tick`.
        model = AppNetworkModel(sampler: AppNetworkSampler(runner: nettop), resolver: identities, clock: { time.now },
                                sleeper: { _ in try? await Task.sleep(for: .seconds(3600)) })
        scheduler = MonitorScheduler(monitor: base.monitor, menuBar: base.menuBar, settings: base.settings,
                                     appNetwork: model, clock: { time.now }, sleeper: { _ in })
        base.monitor.onDemandChange = { [scheduler] in scheduler.demandChanged() }
    }

    func open() { base.monitor.setPopoverOpen(true) }

    /// Lets the model's task run until `n` launches happened (bounded, so a missing one fails instead of hanging).
    func waitForSpawns(_ n: Int) async {
        for _ in 0..<500 where nettop.spawns < n { try? await Task.sleep(for: .milliseconds(2)) }
        for _ in 0..<20 { await Task.yield() }
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(30)) }
}

@MainActor
final class AppNetworkSchedulingTests: XCTestCase {
    func testNothingRunsWhileThePopoverIsClosed() async {
        let r = Rig()
        r.scheduler.demandChanged()
        await r.settle()
        XCTAssertFalse(r.model.isActive)
        XCTAssertEqual(r.nettop.spawns, 0)
    }

    func testOpenSamplesAndCloseStopsAndForgets() async {
        let r = Rig()
        r.open()
        await r.waitForSpawns(1)
        XCTAssertEqual(r.nettop.spawns, 1)
        XCTAssertTrue(r.model.rows.isEmpty, "the first reading is only the baseline")
        r.time.now += .seconds(4)
        await r.model.tick()
        XCTAssertEqual(r.model.rows.map(\.usage.name), ["Browser"], "helpers grouped; curl is under 1 KB/s")
        XCTAssertEqual(r.model.rows.first?.usage.down, 20_000)
        XCTAssertEqual(r.model.rows.first?.usage.up, 1_000)
        r.base.monitor.setPopoverOpen(false)
        XCTAssertFalse(r.model.isActive)
        XCTAssertTrue(r.model.rows.isEmpty)
        XCTAssertEqual(r.identities.resets, 1)
        await r.settle()
        XCTAssertEqual(r.nettop.spawns, 2)
    }

    func testAFailedReadingHidesTheRows() async {
        let r = Rig()
        r.open()
        await r.waitForSpawns(1)
        r.time.now += .seconds(4)
        await r.model.tick()
        XCTAssertFalse(r.model.rows.isEmpty)
        r.nettop.fail = true
        await r.model.tick()
        XCTAssertTrue(r.model.rows.isEmpty)
        r.model.setActive(false)
    }

    func testSettingOffNeverSpawns() async {
        let r = Rig()
        r.base.settings.setShowsAppNetwork(false)
        r.open()
        r.scheduler.demandChanged()
        r.scheduler.wake { $0.monitor.setDisplayAsleep(false) }
        await r.settle()
        XCTAssertFalse(r.model.isActive)
        XCTAssertEqual(r.nettop.spawns, 0)
    }

    func testSleepDisabledMetricAndSettingStopIt() async {
        let r = Rig()
        r.open()
        XCTAssertTrue(r.model.isActive, "on by default")
        for (stop, resume) in [
            ({ r.base.monitor.setDisplayAsleep(true) }, { r.base.monitor.setDisplayAsleep(false) }),
            ({ r.base.monitor.setSystemAsleep(true) }, { r.base.monitor.setSystemAsleep(false) }),
            ({ r.base.settings.setMetric(.network, monitored: false) }, { r.base.settings.setMetric(.network, monitored: true) }),
            ({ r.base.settings.setShowsAppNetwork(false) }, { r.base.settings.setShowsAppNetwork(true) }),
        ] as [(() -> Void, () -> Void)] {
            stop()
            r.scheduler.demandChanged()   // settings changes reach a started scheduler through its observation
            XCTAssertFalse(r.model.isActive)
            resume()
            r.scheduler.demandChanged()
            XCTAssertTrue(r.model.isActive)
        }
        r.scheduler.stop()
        XCTAssertFalse(r.model.isActive)
    }

    func testOutermostApp() {
        XCTAssertEqual(LiveAppIdentityResolver.outermostApp(of:
            "/Applications/Google Chrome.app/Contents/Frameworks/H.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"),
            "/Applications/Google Chrome.app")
        XCTAssertNil(LiveAppIdentityResolver.outermostApp(of: "/usr/bin/curl"))
        XCTAssertNil(LiveAppIdentityResolver.outermostApp(of: "/tmp/tool.app"), "the executable itself is not a bundle")
    }
}
