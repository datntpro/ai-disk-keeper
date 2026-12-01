import Darwin
import Foundation

/// Allowlisted commands for removing provably finished linked worktrees (PLAN §7.8, invariant 19).
/// Orca-managed worktrees use `orca worktree rm`; all others use `git -C <main> worktree remove`.
/// Never passes `--force`, `--delete-branch`, or `--run-hooks`; never falls back from Orca to git; never uses Trash.
public enum WorktreeToolCommands {
    public static let ruleID = "tool.worktree.safe"
    public static let gitSpecID = "git.worktree.remove"
    public static let orcaSpecID = "orca.worktree.rm"

    private struct StateToken: Codable {
        let headOID: String
        let branch: String?
        let repoPath: String
    }

    public static func defaultGitCandidates() -> [String] {
        GitInspector.locateGit().map { [$0.path] } ?? []
    }

    public static func specs(prSource: (any PRStatusSource)? = nil,
                             settings: SettingsSnapshotProvider? = nil) -> [ToolCommandSpec] {
        if let settings {
            return makeSpecs(prSource: prSource ?? DisabledPRStatusSource(), settingsProvider: { _ in settings.settings })
        }
        return makeSpecs(prSource: prSource ?? DisabledPRStatusSource())
    }

    static func makeSpecs(
        gitCandidates: @escaping @Sendable (PathEnvironment) -> [String] = { _ in defaultGitCandidates() },
        orcaCandidates: @escaping @Sendable (PathEnvironment) -> [String] = { OrcaWorktreeSource.defaultCandidates(home: $0.home) },
        processes: any ProcessTableReading = LibprocProcessTable(),
        inUse: (any ProcessUsageSource)? = LibprocUsageSource(),
        prSource: any PRStatusSource = DisabledPRStatusSource(),
        settingsProvider: @escaping @Sendable (PathEnvironment) -> AppSettings = {
            SettingsStore(environment: $0).load().0
        },
        protectedPathsProvider: @escaping @Sendable (PathEnvironment) -> ProtectedPaths? = { defaultProtectedPaths($0) },
        ownCWDs: @escaping @Sendable () -> [String] = { [FileManager.default.currentDirectoryPath, Bundle.main.bundlePath] },
        userID: uid_t = getuid(),
        now: @escaping @Sendable () -> Date = { Date() },
        skipRevalidate: Bool = false
    ) -> [ToolCommandSpec] {
        let envDeps = RevalidationDeps(
            gitCandidates: gitCandidates,
            processes: processes,
            inUse: inUse,
            prSource: prSource,
            settingsProvider: settingsProvider,
            protectedPathsProvider: protectedPathsProvider,
            ownCWDs: ownCWDs,
            userID: userID,
            now: now,
            skipRevalidate: skipRevalidate
        )

        let gitSpec = ToolCommandSpec(
            id: gitSpecID,
            command: "git",
            ruleIDs: [ruleID],
            target: .worktree,
            template: [.literal("-C"), .param(.worktreePath), .literal("worktree"), .literal("remove"), .param(.worktreePath)],
            bind: { item in
                guard let mainRepo = item.project?.id,
                      ArgPattern.worktreePath.matches(mainRepo),
                      ArgPattern.worktreePath.matches(item.path) else { return nil }
                return ["-C", mainRepo, "worktree", "remove", item.path]
            },
            timeout: .seconds(60),
            executable: { ctx, _ in ExecutableChoice(candidates: gitCandidates(ctx.environment)) },
            environment: { ctx, _ in ctx.baseEnvironment.merging(["GIT_OPTIONAL_LOCKS": "0"]) { $1 } },
            revalidateState: { ctx, item in await envDeps.revalidate(ctx, item) },
            verifySnapshot: { ctx, item, snapshot, result in
                await envDeps.verifyAfter(ctx, item, snapshot, result, isOrca: false)
            },
            refusalBlocker: { result in Self.gitRefusalBlocker(result) }
        )

        let orcaSpec = ToolCommandSpec(
            id: orcaSpecID,
            command: "orca",
            ruleIDs: [ruleID],
            target: .worktree,
            template: [.literal("worktree"), .literal("rm"), .literal("--worktree"), .param(.orcaPathSelector), .literal("--json")],
            bind: { item in
                let selector = "path:" + item.path
                guard ArgPattern.orcaPathSelector.matches(selector) else { return nil }
                return ["worktree", "rm", "--worktree", selector, "--json"]
            },
            timeout: .seconds(60),
            executable: { ctx, _ in ExecutableChoice(candidates: orcaCandidates(ctx.environment)) },
            environment: { ctx, _ in ctx.baseEnvironment },
            revalidateState: { ctx, item in await envDeps.revalidate(ctx, item) },
            verifySnapshot: { ctx, item, snapshot, result in
                await envDeps.verifyAfter(ctx, item, snapshot, result, isOrca: true)
            }
        )

        return [gitSpec, orcaSpec]
    }

    private static func defaultProtectedPaths(_ env: PathEnvironment) -> ProtectedPaths? {
        let loaded = RuleLoader(
            environment: env, bundledRulesDirectory: CoreResources.rulesDirectoryURL, userRulesDirectory: nil,
            guardFactory: ScanGuard.loaderFactory(environment: env)).load()
        return try? ScanGuard(environment: env, protectPatterns: loaded.protectPatterns).protectedPaths
    }

    private static func gitRefusalBlocker(_ result: ToolCommandResult) -> CleanupBlocker? {
        let text = result.stderrTail
        let lower = text.lowercased()
        guard lower.contains("use --force") || lower.contains("modified or untracked")
                || lower.contains("locked working tree") || lower.contains("is locked") else {
            return nil
        }
        let line = text.split(whereSeparator: \.isNewline).map(String.init).first(where: { !$0.isEmpty })
            ?? "exit \(result.exitStatus)"
        return .toolRefused(tool: "git", reason: String(line.prefix(200)))
    }

    private static func encodeToken(_ token: StateToken) -> String? {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        guard let data = try? enc.encode(token) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeToken(_ raw: String?) -> StateToken? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StateToken.self, from: data)
    }

    // MARK: - Revalidation & post-run verification

    private struct RevalidationDeps: Sendable {
        let gitCandidates: @Sendable (PathEnvironment) -> [String]
        let processes: any ProcessTableReading
        let inUse: (any ProcessUsageSource)?
        let prSource: any PRStatusSource
        let settingsProvider: @Sendable (PathEnvironment) -> AppSettings
        let protectedPathsProvider: @Sendable (PathEnvironment) -> ProtectedPaths?
        let ownCWDs: @Sendable () -> [String]
        let userID: uid_t
        let now: @Sendable () -> Date
        let skipRevalidate: Bool

        private func makeGit(_ ctx: ToolCommandContext) -> GitInspector? {
            let candidates = gitCandidates(ctx.environment)
            guard case .success(let gitURL) = ToolExecutableResolver(userID: userID).resolve(candidates: candidates, toolName: "git") else {
                return nil
            }
            return GitInspector(configuration: .init(homeDirectory: ctx.environment.home, gitExecutable: gitURL))
        }

        func revalidate(_ ctx: ToolCommandContext, _ item: ScanItem) async -> ToolRevalidation {
            var st = stat()
            if lstat(item.path, &st) != 0 {
                let code = errno
                if code == ENOENT || code == ENOTDIR { return .blocked([.missing]) }
                return .blocked([.sizingFailed("lstat failed (errno \(code))")])
            }
            if (st.st_mode & S_IFMT) == S_IFLNK { return .blocked([.isSymlink]) }
            guard (st.st_mode & S_IFMT) == S_IFDIR else {
                return .blocked([.worktreeNotSafe(reason: "Not a directory")])
            }
            let real = WorktreeDiscovery.real(item.path)
            guard PathCanonicalizer.key(real) == PathCanonicalizer.key(item.path) else {
                return .blocked([.identityChanged])
            }
            guard let git = makeGit(ctx) else {
                return .blocked([.toolUnavailable(tool: "git")])
            }

            let discovery = WorktreeDiscovery(configuration: .init(home: ctx.environment.home, projectRoots: []), git: git)
            guard let linked = discovery.linked(real), !linked.orphan, let repoPath = linked.repoPath else {
                return .blocked([.worktreeNotSafe(reason: "Not a valid linked git worktree")])
            }
            if let expectedRepo = item.project?.id,
               PathCanonicalizer.key(WorktreeDiscovery.real(expectedRepo)) != PathCanonicalizer.key(repoPath) {
                return .blocked([.identityChanged])
            }

            if skipRevalidate {
                guard let state = try? await git.inspect(URL(fileURLWithPath: real)),
                      let (headOID, branch) = headParts(state.head) else {
                    return .blocked([.worktreeNotSafe(reason: "Could not read git state")])
                }
                return .ok(targetState: encodeToken(StateToken(headOID: headOID, branch: branch, repoPath: repoPath)),
                           targetLabel: branch)
            }

            // Fresh process table and T20 open-file index: nil fails closed.
            guard let table = processes.snapshot() else { return .blocked([.inUseUnknown]) }
            guard let holds = inUse?.snapshot(userID: userID) else { return .blocked([.inUseUnknown]) }
            let index = InUseIndex(holds, currentUID: userID)
            if let holder = index.holder(of: real) {
                return .blocked([.inUse(process: holder.name, pid: holder.pid)])
            }
            let procs = WorktreeInventory.processes(in: real, table: table)
            if let first = procs.first {
                return .blocked([.inUse(process: first.name, pid: first.pid)])
            }

            // Fresh inventory membership: path must equal a non-main, non-bare entry in git worktree list.
            let entries: [GitWorktreeEntry]
            do {
                entries = try await git.listWorktrees(of: URL(fileURLWithPath: repoPath))
            } catch is CancellationError {
                return .blocked([.worktreeNotSafe(reason: "Cancelled")])
            } catch {
                return .blocked([.worktreeNotSafe(reason: "Could not list worktrees")])
            }
            guard entries.contains(where: {
                !$0.isMain && !$0.isBare && PathCanonicalizer.key(WorktreeDiscovery.real($0.path)) == PathCanonicalizer.key(real)
            }) else {
                return .blocked([.worktreeNotSafe(reason: "Worktree is no longer registered in git")])
            }

            let url = URL(fileURLWithPath: real)
            let w = DiscoveredWorktree(path: real, repoPath: repoPath, sources: [.git])
            var facts = WorktreeFacts(worktree: w)
            facts.pathAllowed = protectedPathsProvider(ctx.environment).map { $0.check(real).isAllowed }
            facts.containsOwnCWD = ownCWDs().map(WorktreeDiscovery.real).contains { WorktreeInventory.isInside($0, root: real) }
            facts.processes = procs
            facts.openFileHolders = 0

            var newest: Date?
            if let report = try? await FileSizer().size(of: url) {
                facts.allocatedBytes = report.allocatedBytes
                newest = report.newestModification
            }

            let gitState: GitState
            do {
                gitState = try await git.inspect(url)
            } catch is CancellationError {
                return .blocked([.worktreeNotSafe(reason: "Cancelled")])
            } catch {
                facts.gitError = "\(error)"
                let verdict = WorktreeClassifier.verdict(facts, now: now(), settings: settingsProvider(ctx.environment))
                return .blocked([blocker(for: verdict)])
            }
            facts.git = gitState
            if let base = gitState.defaultBranch?.ref, gitState.head != nil {
                facts.baseRef = base
                facts.cherryAllApplied = (try? await git.cherryAllApplied(base: base, in: url)) ?? nil
                facts.mergeTreeMatchesBase = (try? await git.mergeTreeMatchesBase(base: base, in: url)) ?? nil
            }
            if case .detached = gitState.head {
                facts.commitsNotOnAnyRef = (try? await git.commitsNotOnAnyRef(in: url)) ?? nil
            }

            let settings = settingsProvider(ctx.environment)
            if settings.useGitHubCLIForPRs {
                let remote = try? await git.originURL(in: URL(fileURLWithPath: repoPath))
                if let lookup = await prSource.cachedLookup(repository: repoPath, remoteURL: remote) {
                    switch lookup {
                    case .unavailable(let why):
                        facts.pr = .unknown(reason: why)
                    case .records(let records):
                        var branch: String?
                        if case .branch(let name, _) = gitState.head { branch = name }
                        facts.pr = PRMatcher.state(branch: branch, records: records)
                        if case .merged(_, let oid, _) = facts.pr {
                            facts.headCoveredByMergedPR = WorktreeInventory.isHex(oid)
                                ? ((try? await git.isAncestor("HEAD", of: oid, in: url)) ?? nil) : nil
                        }
                    }
                } else {
                    facts.pr = .unknown(reason: "no cached PR lookup")
                }
            } else {
                facts.pr = .disabled
            }

            facts.lastActivity = WorktreeInventory.activity(for: w, newestFileChange: newest)
            let verdict = WorktreeClassifier.verdict(facts, now: now(), settings: settings)
            guard verdict.eligible else {
                return .blocked([blocker(for: verdict)])
            }
            guard let (headOID, branch) = headParts(gitState.head) else {
                return .blocked([.worktreeNotSafe(reason: "HEAD is unknown")])
            }
            return .ok(targetState: encodeToken(StateToken(headOID: headOID, branch: branch, repoPath: repoPath)),
                       targetLabel: branch)
        }

        func verifyAfter(_ ctx: ToolCommandContext, _ item: ScanItem, _ snapshot: ToolCommandSnapshot,
                         _ result: ToolCommandResult, isOrca: Bool) async -> String? {
            if isOrca {
                guard let obj = (try? JSONSerialization.jsonObject(with: result.stdout)) as? [String: Any],
                      (obj["ok"] as? Bool) == true else {
                    let msg = ((try? JSONSerialization.jsonObject(with: result.stdout)) as? [String: Any])?["error"] as? String
                    return msg.map { "orca failed: \($0)" } ?? "orca did not report ok: true"
                }
            }
            var st = stat()
            if lstat(item.path, &st) == 0 || errno != ENOENT {
                return "\(isOrca ? "orca" : "git") reported success but the worktree folder is still there"
            }
            guard let state = decodeToken(snapshot.targetState) else {
                return "Could not verify worktree removal state"
            }
            guard let git = makeGit(ctx) else {
                return "git unavailable for post-removal verification"
            }
            let repoURL = URL(fileURLWithPath: state.repoPath)
            let entries: [GitWorktreeEntry]
            do {
                entries = try await git.listWorktrees(of: repoURL)
            } catch {
                return "Could not verify worktree list: \(error)"
            }
            if entries.contains(where: { PathCanonicalizer.key(WorktreeDiscovery.real($0.path)) == PathCanonicalizer.key(item.path) }) {
                return "\(isOrca ? "orca" : "git") reported success but git still lists the worktree"
            }
            if let branch = state.branch {
                do {
                    let r = try await git.runGit(["rev-parse", "--verify", "refs/heads/\(branch)^{commit}"], in: repoURL)
                    if r.exitStatus != 0 || r.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let err = r.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                        return err.isEmpty
                            ? "Branch missing after removal: \(branch)"
                            : "Branch missing after removal: \(branch) (\(err))"
                    }
                } catch {
                    return "Could not verify branch \(branch): \(error)"
                }
            }
            return nil
        }

        private func headParts(_ head: GitState.Head?) -> (String, String?)? {
            switch head {
            case .branch(let name, let oid): return (oid, name)
            case .detached(let oid): return (oid, nil)
            case .unborn, nil: return nil
            }
        }

        private func blocker(for verdict: SafeCleanVerdict) -> CleanupBlocker {
            if verdict.check(.notMain)?.evidence == .protectedPath {
                return .protectedPath(.protectedPath, message: "This folder is protected.")
            }
            if verdict.check(.noProcess)?.passed == nil {
                return .inUseUnknown
            }
            let reason = verdict.firstBlocker?.evidence.description ?? "Worktree is not eligible for safe removal"
            return .worktreeNotSafe(reason: reason)
        }
    }
}
