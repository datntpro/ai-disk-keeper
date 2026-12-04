import Foundation

/// One-shot `nettop` reads through the tool-command runner (timeout, kill, capped output). Per-process byte counters
/// only; stderr is ignored and nothing is stored.
public actor AppNetworkSampler {
    public static let executable = URL(fileURLWithPath: "/usr/bin/nettop")
    /// Per process, one sample, raw numbers, bytes in and out only.
    public static let arguments = ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
    public static let timeout: Duration = .seconds(3)
    public static let maxOutput = 1 << 20

    private let runner: any ToolProcessRunning
    private var running = false

    public init(runner: any ToolProcessRunning = ToolCommandRunner()) {
        self.runner = runner
    }

    /// `nil` when there is nothing to use: a run is still in flight, or it failed, timed out or was cancelled.
    public func sample() async -> [NettopRow]? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        let result = try? await runner.run(executable: Self.executable, arguments: Self.arguments,
                                           environment: ToolCommandRunner.baseEnvironment(home: NSHomeDirectory()),
                                           timeout: Self.timeout, maxStdout: Self.maxOutput)
        guard let result, !result.timedOut, result.exitStatus == 0 else { return nil }
        return NettopParser.parse(result.stdout)
    }
}
