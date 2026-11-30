using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Git;

/// <summary>
/// Read-only git probe for the Windows worktree scanner. Every call runs the git CLI with
/// <c>GIT_OPTIONAL_LOCKS=0</c> and no prompts, uses only plumbing / reporting commands, and never fetches,
/// writes, prunes or locks anything (invariant 1). Port of the macOS <c>GitInspector</c>, reduced to the
/// four facts the v3 classifier needs. git is cross-platform, so the only Windows-specific part is locating
/// <c>git.exe</c> (<see cref="GitExecutable"/>).
/// </summary>
public sealed class GitInspector
{
    private readonly IProcessRunner _runner;
    private readonly string _gitExecutable;
    private readonly TimeSpan _timeout;

    private static readonly IReadOnlyDictionary<string, string> GitEnvironment = new Dictionary<string, string>
    {
        ["GIT_OPTIONAL_LOCKS"] = "0",
        ["GIT_TERMINAL_PROMPT"] = "0",
        ["GIT_PAGER"] = "cat",
    };

    public GitInspector(string? gitExecutable = null, IProcessRunner? runner = null, TimeSpan? timeout = null)
    {
        _gitExecutable = gitExecutable ?? GitExecutable.Resolve();
        _runner = runner ?? DefaultProcessRunner.Instance;
        _timeout = timeout ?? TimeSpan.FromSeconds(30);
    }

    private ProcessResult Run(string directory, CancellationToken ct, params string[] args)
    {
        var full = new List<string> { "-C", directory };
        full.AddRange(args);
        return _runner.Run(_gitExecutable, full, directory, GitEnvironment, _timeout, ct);
    }

    /// <summary>
    /// Lists the worktrees of the repository that contains <paramref name="directory"/>. Returns an empty
    /// list when the directory is not a git repository or git is unavailable.
    /// </summary>
    public IReadOnlyList<GitWorktreeEntry> ListWorktrees(string directory, CancellationToken ct = default)
    {
        var result = Run(directory, ct, "worktree", "list", "--porcelain");
        if (!result.Succeeded) return Array.Empty<GitWorktreeEntry>();
        return ParseWorktreePorcelain(result.Stdout);
    }

    public static IReadOnlyList<GitWorktreeEntry> ParseWorktreePorcelain(string stdout)
    {
        var entries = new List<GitWorktreeEntry>();
        string? path = null, head = null, branch = null, lockReason = null;
        bool detached = false, bare = false, locked = false, prunable = false;

        void Flush()
        {
            if (path is null) return;
            entries.Add(new GitWorktreeEntry
            {
                Path = path,
                Head = head,
                Branch = branch,
                IsDetached = detached,
                IsBare = bare,
                IsLocked = locked,
                LockReason = lockReason,
                IsPrunable = prunable,
                IsMain = entries.Count == 0,
            });
            path = head = branch = lockReason = null;
            detached = bare = locked = prunable = false;
        }

        foreach (var raw in stdout.Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.TrimEnd();
            if (line.Length == 0) { Flush(); continue; }

            if (line.StartsWith("worktree ", StringComparison.Ordinal)) { Flush(); path = line.Substring("worktree ".Length); }
            else if (line.StartsWith("HEAD ", StringComparison.Ordinal)) head = line.Substring("HEAD ".Length);
            else if (line.StartsWith("branch ", StringComparison.Ordinal)) branch = line.Substring("branch ".Length);
            else if (line == "detached") detached = true;
            else if (line == "bare") bare = true;
            else if (line == "locked") locked = true;
            else if (line.StartsWith("locked ", StringComparison.Ordinal)) { locked = true; lockReason = line.Substring("locked ".Length); }
            else if (line == "prunable" || line.StartsWith("prunable ", StringComparison.Ordinal)) prunable = true;
        }
        Flush();
        return entries;
    }

    /// <summary>Gathers the v3 facts for one working tree. Never throws for a git-level problem; records it in <see cref="GitState.Error"/>.</summary>
    public GitState Inspect(string worktreePath, CancellationToken ct = default)
    {
        string lexical = WindowsPath.Lexical(worktreePath);

        // HEAD: branch (even if unborn) vs detached.
        var symbolic = Run(worktreePath, ct, "symbolic-ref", "--quiet", "--short", "HEAD");
        GitState.HeadKind headKind;
        string? branchName = null;
        bool hasCommit = Run(worktreePath, ct, "rev-parse", "--verify", "--quiet", "HEAD^{commit}").Succeeded;

        if (symbolic.Succeeded)
        {
            branchName = symbolic.Stdout.Trim();
            headKind = hasCommit ? GitState.HeadKind.Branch : GitState.HeadKind.Unborn;
        }
        else if (hasCommit)
        {
            headKind = GitState.HeadKind.Detached;
        }
        else
        {
            // Not a git working tree at all (or git missing): report an error and stop probing.
            return new GitState { Path = lexical, Head = GitState.HeadKind.Unborn, Error = Trim(symbolic.Stderr) };
        }

        // Clean.
        bool? isClean = null;
        int dirtyCount = 0;
        var status = Run(worktreePath, ct, "status", "--porcelain");
        if (status.Succeeded)
        {
            dirtyCount = CountNonEmptyLines(status.Stdout);
            isClean = dirtyCount == 0;
        }

        // Stash (repo-wide).
        int? stashCount = null;
        var stash = Run(worktreePath, ct, "stash", "list");
        if (stash.Succeeded) stashCount = CountNonEmptyLines(stash.Stdout);

        // Unpushed commits (only meaningful once HEAD has a commit).
        int? unpushed = null;
        if (hasCommit)
        {
            var revlist = Run(worktreePath, ct, "rev-list", "--count", "HEAD", "--not", "--remotes");
            if (revlist.Succeeded && int.TryParse(revlist.Stdout.Trim(), out int n)) unpushed = n;
        }

        // Merged into the remote default branch.
        string? defaultRef = ResolveDefaultBranchRef(worktreePath, ct);
        bool? merged = null;
        if (defaultRef is not null && hasCommit)
        {
            var ancestor = Run(worktreePath, ct, "merge-base", "--is-ancestor", "HEAD", defaultRef);
            if (!ancestor.TimedOut)
            {
                if (ancestor.ExitCode == 0) merged = true;
                else if (ancestor.ExitCode == 1) merged = false;
            }
        }

        // Precious ignored files (secrets/data git would not restore after the worktree is removed).
        var (noPrecious, preciousExample) = InspectPreciousIgnored(worktreePath, ct);

        return new GitState
        {
            Path = lexical,
            Head = headKind,
            BranchName = branchName,
            IsClean = isClean,
            DirtyCount = dirtyCount,
            StashCount = stashCount,
            CommitsNotOnAnyRemote = unpushed,
            DefaultBranchRef = defaultRef,
            IsMergedIntoDefault = merged,
            NoPreciousIgnored = noPrecious,
            PreciousIgnoredExample = preciousExample,
        };
    }

    /// <summary>
    /// Git pathspecs that match precious ignored files (credentials, keys, secret stores, local databases) at
    /// any depth, case-insensitively. Mirrors the macOS <c>GitPorcelain.preciousPatterns</c>. The query targets
    /// only these patterns, so its output stays tiny even in a tree with a huge ignored set (node_modules), and
    /// it still finds a secret nested inside an ignored directory (e.g. <c>dist/prod.pem</c>).
    /// </summary>
    private static readonly string[] PreciousIgnoredPathspecs =
    {
        ".env", ".env.*", "*.pem", "*.key", "*.p12", "*.pfx", "*.jks", "*.keystore", "*.kdbx",
        "id_rsa*", "id_dsa*", "id_ecdsa*", "id_ed25519*", ".npmrc", ".netrc", ".pypirc", ".htpasswd",
        "credentials*", "secrets*", "*.secret", "*.secrets", "*.sqlite", "*.sqlite3", "*.db",
    };

    /// <summary>
    /// Asks git for ignored files matching a precious pattern. Returns (true, null) when none exist,
    /// (false, example-name) when one is found, and (null, null) when the list could not be read (fail closed).
    /// </summary>
    private (bool? NoPrecious, string? Example) InspectPreciousIgnored(string worktreePath, CancellationToken ct)
    {
        var args = new List<string> { "-c", "core.quotepath=false", "ls-files", "--others", "--ignored", "--exclude-standard", "--" };
        foreach (var pat in PreciousIgnoredPathspecs) args.Add(":(glob,icase)**/" + pat);

        var result = Run(worktreePath, ct, args.ToArray());
        if (!result.Succeeded) return (null, null);

        foreach (var line in result.Stdout.Replace("\r\n", "\n").Split('\n'))
        {
            var entry = line.Trim();
            if (entry.Length == 0) continue;
            return (false, Basename(entry));
        }
        return (true, null);
    }

    private static string Basename(string path)
    {
        int cut = path.LastIndexOfAny(new[] { '/', '\\' });
        return cut >= 0 ? path.Substring(cut + 1) : path;
    }

    private string? ResolveDefaultBranchRef(string worktreePath, CancellationToken ct)
    {
        var originHead = Run(worktreePath, ct, "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD");
        if (originHead.Succeeded)
        {
            var reference = originHead.Stdout.Trim();
            if (reference.Length > 0) return reference;
        }
        foreach (var candidate in new[] { "refs/remotes/origin/main", "refs/remotes/origin/master" })
        {
            if (Run(worktreePath, ct, "rev-parse", "--verify", "--quiet", candidate).Succeeded)
                return candidate;
        }
        return null;
    }

    private static int CountNonEmptyLines(string text)
    {
        int count = 0;
        foreach (var line in text.Replace("\r\n", "\n").Split('\n'))
            if (line.Trim().Length > 0) count++;
        return count;
    }

    private static string? Trim(string s)
    {
        s = s.Trim();
        return s.Length == 0 ? null : s;
    }
}
