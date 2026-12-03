import XCTest
@testable import DiskKeeperCore

final class AppNetworkRankingTests: XCTestCase {
    private func row(_ pid: Int32, _ name: String, _ i: UInt64, _ o: UInt64) -> NettopRow {
        NettopRow(pid: pid, name: name, bytesIn: i, bytesOut: o)
    }
    private func rate(_ pid: Int32, _ name: String, _ down: Double, _ up: Double = 0) -> AppNetworkProcessRate {
        AppNetworkProcessRate(pid: pid, name: name, down: down, up: up)
    }
    private func byName(_ r: AppNetworkProcessRate) -> AppNetworkOwner { AppNetworkOwner(id: r.name, name: r.name) }

    func testDeltaOverElapsedTime() {
        let r = AppNetworkRanking.rates(previous: [row(1, "a", 1000, 500)], current: [row(1, "a", 9000, 2500)], elapsed: .seconds(4))
        XCTAssertEqual(r, [rate(1, "a", 2000, 500)])
    }

    func testReusedPidAndNewProcessesHaveNoRateYet() {
        let r = AppNetworkRanking.rates(previous: [row(1, "old", 10, 10)],
                                        current: [row(1, "new", 9000, 9000), row(2, "x", 9000, 0)], elapsed: .seconds(1))
        XCTAssertEqual(r, [])
    }

    func testCounterGoingDownIsZeroAndIdleIsEmpty() {
        let prev = [row(1, "a", 5000, 100), row(2, "b", 7, 7)]
        let r = AppNetworkRanking.rates(previous: prev, current: [row(1, "a", 100, 4100), row(2, "b", 7, 7)], elapsed: .seconds(4))
        XCTAssertEqual(r, [rate(1, "a", 0, 1000)])
        XCTAssertEqual(AppNetworkRanking.top([], owner: byName), [])
        XCTAssertEqual(AppNetworkRanking.rates(previous: prev, current: prev, elapsed: .zero), [])
    }

    func testProcessesOfOneOwnerAreSummed() {
        let top = AppNetworkRanking.top([rate(9, "Helper", 600, 100), rate(4, "Helper (GPU)", 500, 0)]) { _ in
            AppNetworkOwner(id: "/Applications/Chrome.app", name: "Chrome")
        }
        XCTAssertEqual(top, [AppNetworkUsage(id: "/Applications/Chrome.app", name: "Chrome", pid: 4, down: 1100, up: 100)])
    }

    func testTopFiveOrderTiesAndMinimum() {
        let rates = [rate(1, "f", 2000), rate(2, "b", 5000), rate(3, "a", 4000, 1000), rate(4, "c", 9000),
                     rate(5, "d", 3000), rate(6, "e", 2500), rate(7, "small", 999)]
        XCTAssertEqual(AppNetworkRanking.top(rates, owner: byName).map(\.name), ["c", "a", "b", "d", "e"])
        XCTAssertEqual(AppNetworkRanking.top([rate(7, "small", 999)], owner: byName), [])
        XCTAssertEqual(AppNetworkRanking.top([rate(8, "edge", 400, 600)], owner: byName).count, 1)
        let same = AppNetworkRanking.top([rate(2, "x", 2000), rate(1, "x", 2000)]) { AppNetworkOwner(id: "\($0.pid)", name: $0.name) }
        XCTAssertEqual(same.map(\.pid), [1, 2])
    }
}
