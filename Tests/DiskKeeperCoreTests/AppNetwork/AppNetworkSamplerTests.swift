import XCTest
@testable import DiskKeeperCore

private actor FakeRunner: ToolProcessRunning {
    private(set) var calls: [(path: String, arguments: [String], timeout: Duration)] = []
    private var result: ToolCommandResult
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holding: Bool

    init(_ result: ToolCommandResult, holding: Bool = false) {
        self.result = result
        self.holding = holding
    }

    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration,
             maxStdout: Int) async throws -> ToolCommandResult {
        calls.append((executable.path, arguments, timeout))
        if holding { await withCheckedContinuation { held.append($0) } }
        return result
    }

    func release() {
        holding = false
        held.forEach { $0.resume() }
        held = []
    }
}

final class AppNetworkSamplerTests: XCTestCase {
    private let ok = ToolCommandResult(exitStatus: 0, stdout: Data(",bytes_in,bytes_out,\ncurl.5,1,2,\n".utf8))

    func testRunsNettopWithExactArguments() async {
        let runner = FakeRunner(ok)
        let rows = await AppNetworkSampler(runner: runner).sample()
        XCTAssertEqual(rows, [NettopRow(pid: 5, name: "curl", bytesIn: 1, bytesOut: 2)])
        let calls = await runner.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.path, "/usr/bin/nettop")
        XCTAssertEqual(calls.first?.arguments, ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"])
        XCTAssertEqual(calls.first?.timeout, .seconds(3))
    }

    func testTimeoutAndNonZeroExitGiveNothing() async {
        for result in [ToolCommandResult(exitStatus: -1, timedOut: true),
                       ToolCommandResult(exitStatus: 1, stdout: ok.stdout)] {
            let rows = await AppNetworkSampler(runner: FakeRunner(result)).sample()
            XCTAssertNil(rows)
        }
    }

    func testRunsNeverOverlap() async {
        let runner = FakeRunner(ok, holding: true)
        let sampler = AppNetworkSampler(runner: runner)
        let first = Task { await sampler.sample() }
        while await runner.calls.isEmpty { await Task.yield() }
        let second = await sampler.sample()
        XCTAssertNil(second)
        await runner.release()
        let done = await first.value
        XCTAssertEqual(done?.count, 1)
        let count = await runner.calls.count
        XCTAssertEqual(count, 1)
    }
}
