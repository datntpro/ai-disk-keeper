import Foundation

/// Offers installed simulator runtimes (the multi-GB "iOS 17.5" downloads). Read-only: it asks `simctl` which
/// runtimes are installed and which simulators are running. A runtime a running simulator uses is Keep; the rest
/// are Review. Cleanup is the per-identifier `simctl runtime delete` (a tool command), never a file delete.
public struct SimulatorRuntimeScanner: Scanner {
    public let id = "dev-tools.simulator-runtimes"
    /// Runtime items are virtual; without this the engine drops them.
    public var virtualNamespace: String? { SimctlToolCommands.runtimeNamespace }

    /// `displayName` carries the number of simulators after this marker (the app names the row in the app language).
    public static let countSuffix = " · simulators: "

    private let candidates: [String]
    private let developer: SimctlEnvironment
    private let runner: any ToolProcessRunning
    private let timeout: Duration

    public init(candidates: [String] = SimctlToolCommands.defaultCandidates, developer: SimctlEnvironment = .live,
                runner: any ToolProcessRunning = ToolCommandRunner(), timeout: Duration = .seconds(30)) {
        self.candidates = candidates
        self.developer = developer
        self.runner = runner
        self.timeout = timeout
    }

    public func scan(context: ScanContext, sink: ScanSink) async throws {
        // No developer tools = no process, no installer dialog.
        guard developer.developerDir() != nil else { return }
        let toolContext = ToolCommandContext(environment: context.environment, runner: runner)
        let runtimes: [SimctlRuntime]
        switch try await SimctlToolCommands.probeRuntimes(context: toolContext, candidates: candidates,
                                                          developer: developer, timeout: timeout) {
        case .success(let r): runtimes = r
        case .failure(.noDeveloperDir), .failure(.noExecutable): return
        case .failure(let failure):
            await sink.warning(ScanWarning(kind: .scannerFailed, message: "Couldn't list simulator runtimes (\(failure)).",
                                           code: .scannerFailed(scannerID: id)))
            return
        }
        // If the device list can't be read, nothing is offered as Review: we can't tell what is running.
        guard case .success(let devices) = try await SimctlToolCommands.probeAllDevices(context: toolContext, candidates: candidates,
                                                                                         developer: developer, timeout: timeout) else {
            await sink.warning(ScanWarning(kind: .scannerFailed, message: "Couldn't list simulators to check which runtimes are in use.",
                                           code: .scannerFailed(scannerID: id)))
            return
        }
        for runtime in runtimes where runtime.deletable && runtime.isReady && !runtime.kind.lowercased().contains("bundled") {
            try Task.checkCancellation()
            guard ArgPattern.uppercaseUUID.matches(runtime.identifier),
                  let path = SimctlToolCommands.runtimePath(runtime.identifier) else { continue }
            let users = devices.filter { $0.runtimeID == runtime.runtimeIdentifier }
            // Anything but Shutdown (Booting, Shutting Down, Creating...) is in use. Shut-down simulators don't block:
            // the row stays Review and says how many simulators will become unavailable.
            let inUse = users.contains { $0.isRunning }
            let label = "\(runtime.platformName) \(runtime.version)"
            let countText = users.isEmpty ? "" : Self.countSuffix + String(users.count)
            await sink.item(ScanItem(
                url: URL(fileURLWithPath: path), displayName: runtime.displayName + " simulator runtime" + countText,
                tool: "dev-caches", category: .systemJunk,
                sizeAllocated: runtime.sizeBytes, sizeLogical: runtime.sizeBytes, fileCount: 0, lastModified: nil,
                tier: inUse ? .keep : .review,
                explanation: inUse
                    ? "A simulator using \(label) is running, so this runtime is kept."
                    : "The simulator runtime for \(label). Removing it frees the download; "
                        + (users.isEmpty ? "" : "the \(users.count) simulator(s) that use it become unavailable and can't start until you download it again in Xcode. ")
                        + "Removing it can't be undone from here.",
                ruleID: SimctlToolCommands.runtimeRuleID,
                cleanupMethod: .toolCommand(command: "xcrun", arguments: ["simctl", "runtime", "delete", runtime.identifier]),
                requiresAppQuit: "com.apple.iphonesimulator"))
        }
    }
}
