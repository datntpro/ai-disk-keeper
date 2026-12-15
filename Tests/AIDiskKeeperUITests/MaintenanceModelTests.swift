import AppKit
import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

private final class RunLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _actions: [MaintenanceAction] = []
    var actions: [MaintenanceAction] { lock.lock(); defer { lock.unlock() }; return _actions }
    func add(_ a: MaintenanceAction) { lock.lock(); _actions.append(a); lock.unlock() }
}

private final class FakeBattery: BatteryHealthReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _reads = 0
    let health: BatteryHealth?
    init(_ h: BatteryHealth?) { health = h }
    var reads: Int { lock.lock(); defer { lock.unlock() }; return _reads }
    func read() -> BatteryHealth? { lock.lock(); _reads += 1; lock.unlock(); return health }
}

@MainActor
final class MaintenanceModelTests: XCTestCase {
    private func model(_ log: RunLog, outcome: MaintenanceOutcome = .succeeded) -> (MaintenanceModel, NSPasteboard) {
        let pb = NSPasteboard(name: NSPasteboard.Name("adk.test." + UUID().uuidString))
        return (MaintenanceModel(run: { log.add($0); return outcome }, pasteboard: pb), pb)
    }

    func testNothingRunsUntilConfirm() async {
        let log = RunLog()
        let (m, _) = model(log)
        m.confirm()
        XCTAssertEqual(m.phase, .idle)
        m.requestRun(.flushDNS)
        XCTAssertEqual(m.phase, .confirming(.flushDNS))
        XCTAssertTrue(log.actions.isEmpty)
        m.cancelConfirm()
        m.confirm()
        await m.settle()
        XCTAssertTrue(log.actions.isEmpty)
        XCTAssertEqual(m.phase, .idle)
    }

    func testConfirmRunsExactlyTheConfirmedActionOnce() async {
        let log = RunLog()
        let (m, _) = model(log)
        m.requestRun(.reindexSpotlight)
        m.confirm()
        m.confirm()
        await m.settle()
        XCTAssertEqual(log.actions, [.reindexSpotlight])
        XCTAssertEqual(m.phase, .finished(.reindexSpotlight, .succeeded))
        m.dismissResult()
        XCTAssertEqual(m.phase, .idle)
    }

    func testCancelledPromptIsAFinishedOutcome() async {
        let (m, _) = model(RunLog(), outcome: .cancelled)
        m.requestRun(.flushDNS)
        m.confirm()
        await m.settle()
        XCTAssertEqual(m.phase, .finished(.flushDNS, .cancelled))
    }

    func testAuditFailureShowsNothingWasRun() async {
        let m = MaintenanceModel(run: { _ in throw AuditLogError.notOpen })
        m.requestRun(.flushDNS)
        m.confirm()
        await m.settle()
        XCTAssertEqual(m.phase, .auditUnavailable(.flushDNS))
    }

    func testCopyPutsExactlyTheSudoCommandOnThePasteboardAndRunsNothing() {
        let log = RunLog()
        let (m, pb) = model(log)
        for a in MaintenanceAction.allCases {
            m.copyCommand(a)
            XCTAssertEqual(pb.string(forType: .string), a.copyCommand)
        }
        XCTAssertTrue(log.actions.isEmpty)
        XCTAssertEqual(m.phase, .idle)
    }

    func testModelWithoutRunnerCannotRun() {
        let m = MaintenanceModel()
        XCTAssertFalse(m.canRun)
        m.requestRun(.flushDNS)
        XCTAssertEqual(m.phase, .idle)
    }
}

@MainActor
final class BatteryHealthModelTests: XCTestCase {
    private let sample = BatteryHealth(cycleCount: 200, maximumCapacityPercent: 90, chargePercent: 50, isCharging: false,
                                       isPluggedIn: false, temperatureCelsius: 30)

    func testNoBatteryIsUnavailable() async {
        let m = BatteryHealthModel(reader: FakeBattery(nil))
        m.refreshIfNeeded()
        await m.settle()
        XCTAssertEqual(m.state, .unavailable)
    }

    func testReadyAndCachedForFiveMinutes() async {
        var now = Date(timeIntervalSince1970: 1_000)
        let reader = FakeBattery(sample)
        let m = BatteryHealthModel(reader: reader, clock: { now })
        m.refreshIfNeeded()
        await m.settle()
        XCTAssertEqual(m.state, .ready(sample))
        now += 299
        m.refreshIfNeeded()
        await m.settle()
        XCTAssertEqual(reader.reads, 1)
        now += 2
        m.refreshIfNeeded()
        await m.settle()
        XCTAssertEqual(reader.reads, 2)
    }

    func testMenuBarRowText() {
        XCTAssertEqual(BatteryCopy.menuBarRow(sample), "Battery 50% · capacity 90% · 200 cycles")
    }
}
