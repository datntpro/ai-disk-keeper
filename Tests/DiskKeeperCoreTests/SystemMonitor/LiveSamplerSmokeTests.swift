import XCTest
@testable import DiskKeeperCore

/// Real, read-only samplers; safe on CI.
final class LiveSamplerSmokeTests: XCTestCase {
    func testCPUAfterTwoSamples() {
        var s = LiveCPUSampler()
        XCTAssertEqual(s.sample(perCore: true), .pending)
        // The second sample yields a value only once the host tick counters have advanced between the two reads.
        // A fixed CPU-burn loop does not guarantee that: under the parallel test run (#164) the burn can finish
        // inside a single ~10 ms tick, so `usage` sees a zero delta and stays `.pending`. Poll until a reading
        // appears (idle ticks alone advance the counters), bounded so it can never hang. This keeps every check
        // on the reading itself — it only drops the fragile assumption that one burn loop forces a tick delta.
        let deadline = Date().addingTimeInterval(5)
        var result = s.sample(perCore: true)
        while case .pending = result, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            result = s.sample(perCore: true)
        }
        guard case .value(let r) = result else { return XCTFail("no reading: \(result)") }
        XCTAssertTrue((0...1).contains(r.total))
        XCTAssertEqual(r.perCore.count, ProcessInfo.processInfo.processorCount)
    }

    func testMemory() {
        var s = LiveMemorySampler()
        guard case .value(let r) = s.sample() else { return XCTFail("no reading") }
        XCTAssertGreaterThan(r.usedBytes, 0)
        XCTAssertLessThan(r.usedBytes, r.totalBytes)
    }

    func testNetworkRatesNonNegative() {
        var s = LiveNetworkSampler()
        _ = s.sample()
        Thread.sleep(forTimeInterval: 0.05)
        if case .value(let r) = s.sample() {
            XCTAssertGreaterThanOrEqual(r.downBytesPerSecond, 0)
            XCTAssertGreaterThanOrEqual(r.upBytesPerSecond, 0)
        }
    }

    func testProcessSamplerSeesItself() {
        var s = LiveProcessUsageSampler()
        _ = s.sample()
        let me = s.sample().first { $0.pid == getpid() }
        XCTAssertNotNil(me)
        XCTAssertGreaterThan(me?.memoryBytes ?? 0, 0)
    }
}
