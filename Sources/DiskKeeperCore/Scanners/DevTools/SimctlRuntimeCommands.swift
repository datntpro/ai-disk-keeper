import Foundation

/// Specs and probes for simulator runtimes. Three allowlisted commands: `runtime list -j` and `list devices
/// --json` (read-only) and `runtime delete <UUID>` (one runtime, never `--all`/`-` flags).
extension SimctlToolCommands {
    public static let runtimeRuleID = "tool.devtools.simulator.runtime"
    public static let runtimeListSpecID = "simctl.runtime.list"
    public static let runtimeDeleteSpecID = "simctl.runtime.delete"
    public static let allDevicesSpecID = "simctl.list.devices"
    public static let runtimeListArguments = ["simctl", "runtime", "list", "-j"]
    public static let allDevicesArguments = ["simctl", "list", "devices", "--json"]
    public static let runtimeNamespace = "simctl"
    static let runtimeCacheKey = "simctl.runtime.list"
    static let allDevicesCacheKey = "simctl.list.devices"

    /// The virtual path of a runtime item (no file behind it).
    public static func runtimePath(_ identifier: String) -> String? {
        VirtualItemPath.build(namespace: runtimeNamespace, target: "runtimes", kind: "runtime", id: identifier)
    }

    static func runtimeSpecs(
        xcrunCandidates: [String], developer: SimctlEnvironment,
        executable: @escaping @Sendable (ToolCommandContext, ScanItem) -> ExecutableChoice,
        environment: @escaping @Sendable (ToolCommandContext, ScanItem) -> [String: String]?
    ) -> [ToolCommandSpec] {
        let target = ToolTarget.virtual(namespace: runtimeNamespace)
        let list = ToolCommandSpec(
            id: runtimeListSpecID, command: "xcrun", ruleIDs: [runtimeRuleID], target: target,
            template: runtimeListArguments.map { .literal($0) }, bind: { _ in runtimeListArguments },
            timeout: .seconds(30), executable: executable, environment: environment, isDestructive: false)
        let devices = ToolCommandSpec(
            id: allDevicesSpecID, command: "xcrun", ruleIDs: [runtimeRuleID], target: target,
            template: allDevicesArguments.map { .literal($0) }, bind: { _ in allDevicesArguments },
            timeout: .seconds(15), executable: executable, environment: environment, isDestructive: false)
        let delete = ToolCommandSpec(
            id: runtimeDeleteSpecID, command: "xcrun", ruleIDs: [runtimeRuleID], target: target,
            template: [.literal("simctl"), .literal("runtime"), .literal("delete"), .param(.uppercaseUUID)],
            bind: { item in
                guard let id = VirtualItemPath.parse(item.path)?.id, ArgPattern.uppercaseUUID.matches(id) else { return nil }
                return ["simctl", "runtime", "delete", id]
            },
            timeout: .seconds(300), executable: executable, environment: environment,
            revalidate: { ctx, item in
                guard let id = VirtualItemPath.parse(item.path)?.id else { return [.toolUnavailable(tool: "xcrun")] }
                let freshContext = ToolCommandContext(environment: ctx.environment, runner: ctx.runner)
                guard case .success(let runtimes) = try? await probeRuntimes(context: freshContext, candidates: xcrunCandidates, developer: developer),
                      case .success(let devices) = try? await probeAllDevices(context: freshContext, candidates: xcrunCandidates, developer: developer)
                else { return [.toolUnavailable(tool: "xcrun")] }
                guard let runtime = runtimes.first(where: { $0.identifier == id }), runtime.deletable, runtime.isReady else {
                    return [.inUseByTool(detail: "runtime is no longer installed, is being removed, or can't be removed")]
                }
                if devices.contains(where: { $0.runtimeID == runtime.runtimeIdentifier && $0.isRunning }) {
                    return [.inUseByTool(detail: "a simulator using this runtime is running")]
                }
                return []
            },
            verifyAfter: { ctx, item, _ in
                guard let id = VirtualItemPath.parse(item.path)?.id else { return nil }
                let freshContext = ToolCommandContext(environment: ctx.environment, runner: ctx.runner)
                return await verifyRemoved(id: id, context: freshContext, candidates: xcrunCandidates, developer: developer)
            })
        return [list, devices, delete]
    }

    static func probeRuntimes(context: ToolCommandContext, candidates: [String], developer: SimctlEnvironment,
                              resolver: ToolExecutableResolver = ToolExecutableResolver(),
                              timeout: Duration = .seconds(30)) async throws -> Result<[SimctlRuntime], SimctlProbeFailure> {
        if let cached: [SimctlRuntime] = context.probes?.value(runtimeCacheKey) { return .success(cached) }
        switch try await runRead(context: context, arguments: runtimeListArguments, candidates: candidates,
                                 developer: developer, resolver: resolver, timeout: timeout) {
        case .failure(let f): return .failure(f)
        case .success(let data):
            guard let runtimes = try? SimctlRuntimeList.parse(data) else { return .failure(.badOutput) }
            context.probes?.store(runtimeCacheKey, runtimes)
            return .success(runtimes)
        }
    }

    static func probeAllDevices(context: ToolCommandContext, candidates: [String], developer: SimctlEnvironment,
                                resolver: ToolExecutableResolver = ToolExecutableResolver(),
                                timeout: Duration = .seconds(15)) async throws -> Result<[SimctlDevice], SimctlProbeFailure> {
        if let cached: [SimctlDevice] = context.probes?.value(allDevicesCacheKey) { return .success(cached) }
        switch try await runRead(context: context, arguments: allDevicesArguments, candidates: candidates,
                                 developer: developer, resolver: resolver, timeout: timeout) {
        case .failure(let f): return .failure(f)
        case .success(let data):
            guard let devices = try? SimctlDeviceList.parse(data) else { return .failure(.badOutput) }
            context.probes?.store(allDevicesCacheKey, devices)
            return .success(devices)
        }
    }

    private static func runRead(context: ToolCommandContext, arguments: [String], candidates: [String],
                                developer: SimctlEnvironment, resolver: ToolExecutableResolver,
                                timeout: Duration) async throws -> Result<Data, SimctlProbeFailure> {
        guard let dir = developer.developerDir() else { return .failure(.noDeveloperDir) }
        guard case .success(let exe) = resolver.resolve(candidates: candidates) else { return .failure(.noExecutable) }
        let env = context.baseEnvironment.merging(["DEVELOPER_DIR": dir]) { $1 }
        let result = try await context.runner.run(executable: exe, arguments: arguments, environment: env,
                                                  timeout: timeout, maxStdout: ToolCommandRunner.probeStdoutCap)
        if result.timedOut { return .failure(.timedOut) }
        guard result.exitStatus == 0 else { return .failure(.exited(result.exitStatus)) }
        return .success(result.stdout)
    }

    /// After a clean exit `simctl` lists the runtime as `Deleting` for up to about a minute: that is success. A runtime
    /// still `Ready` gets a bounded wait (it may take a moment to flip) before it counts as a failure. An unreadable
    /// list is not a failure either: the command itself succeeded.
    static func verifyRemoved(id: String, context: ToolCommandContext, candidates: [String], developer: SimctlEnvironment,
                              attempts: Int = 5, pause: Duration = .seconds(1)) async -> String? {
        for attempt in 0..<attempts {
            guard case .success(let runtimes) = try? await probeRuntimes(context: context, candidates: candidates, developer: developer)
            else { return nil }
            guard let runtime = runtimes.first(where: { $0.identifier == id }) else { return nil }
            if runtime.isDeleting { return nil }
            if attempt < attempts - 1 { try? await Task.sleep(for: pause) }
        }
        return "simctl reported success but the runtime is still installed"
    }
}
