namespace DiskKeeperCore.Safety;

public sealed class ProtectedPathsException : Exception
{
    public ProtectedPathsException(string message) : base(message) { }
}

/// <summary>
/// Immutable, non-overridable protected-path policy for Windows. Single gate used by scan and cleanup.
/// A path is denied if either its lexical form or its resolved (reparse-free) form is denied.
/// <see cref="Check(string)"/> never writes and never throws. Port of the macOS <c>ProtectedPaths</c>;
/// the table follows docs/windows-port-plan.md (§2.5, §3) and docs/protected-paths.md semantics.
/// </summary>
public sealed class ProtectedPaths
{
    private sealed record Compiled(string Template, string Why, IReadOnlyList<string> Components);

    private readonly IPathResolver _resolver;
    private readonly List<IReadOnlyList<string>> _roots;
    private readonly List<Compiled> _anchored;
    private readonly List<Compiled> _exactOnly;
    private readonly List<Compiled> _basenames;
    private readonly List<Compiled> _systemRoots;

    public ProtectedPaths(WindowsEnvironment env, IEnumerable<string>? additionalPatterns = null, IPathResolver? resolver = null)
    {
        _resolver = resolver ?? IdentityPathResolver.Instance;

        string home = ValidRoot(env.UserProfile);
        string temp = ValidRoot(env.Temp);

        var driveLetter = home.Length >= 2 && home[1] == ':' ? home.Substring(0, 2) : "C:";
        _systemRoots = SystemRootTemplates(driveLetter)
            .Select(t => new Compiled(t, "system", WindowsPath.KeyComponents(t)))
            .ToList();

        var homeKey = WindowsPath.KeyComponents(home);
        var tempKey = WindowsPath.KeyComponents(temp);
        RejectBadRoot(env.UserProfile, homeKey);
        RejectBadRoot(env.Temp, tempKey);
        _roots = new List<IReadOnlyList<string>> { homeKey, tempKey };

        _anchored = BuiltInAnchored.SelectMany(p => CompileAnchored(env, p.Template, p.Why)).ToList();
        if (additionalPatterns is not null)
            foreach (var pat in additionalPatterns)
                _anchored.Add(CompileAdditional(pat));

        _exactOnly = BuiltInExactOnly.SelectMany(t => Compile(env, t, "protected folder")).ToList();

        _basenames = BuiltInBasenames
            .Select(p => new Compiled(p.Template, p.Why, new[] { WindowsPath.Fold(p.Template) }))
            .ToList();
    }

    // MARK: Public API

    public PathVerdict Check(string path)
    {
        if (!WindowsPath.IsAbsolute(path) || WindowsPath.ContainsNul(path))
            return PathVerdict.Denied(new PathDenial(path, DenialReason.InvalidPath));
        if (WindowsPath.ContainsParentReference(path))
            return PathVerdict.Denied(new PathDenial(path, DenialReason.ParentTraversal));

        var lexKey = WindowsPath.KeyComponents(path);
        var lexHit = DenyReason(lexKey);
        if (lexHit is not null && lexHit.Reason.IsHard())
            return Deny(path, lexHit, viaSymlink: false, resolved: null);

        var resolution = _resolver.Resolve(path);
        if (resolution.CouldNotResolve)
            return Deny(path, new Hit(DenialReason.Unresolvable, null, "real location could not be read"),
                viaSymlink: true, resolved: null);

        string resolved = resolution.Path;
        Hit? physHit = null;
        bool resolvedDiffers = WindowsPath.IsAbsolute(resolved)
            && !KeyEquals(WindowsPath.KeyComponents(resolved), lexKey);
        if (resolvedDiffers)
        {
            physHit = DenyReason(WindowsPath.KeyComponents(resolved));
            if (physHit is not null && physHit.Reason.IsHard())
                return Deny(path, physHit, viaSymlink: true, resolved: resolved);
        }

        if (lexHit is not null) return Deny(path, lexHit, viaSymlink: false, resolved: resolvedDiffers ? resolved : null);
        if (physHit is not null) return Deny(path, physHit, viaSymlink: true, resolved: resolved);
        return PathVerdict.Allowed;
    }

    public static string EscapeGlob(string path)
    {
        var sb = new System.Text.StringBuilder(path.Length);
        foreach (var c in path)
        {
            if (c is '*' or '?' or '[' or ']') sb.Append('\\');
            sb.Append(c);
        }
        return sb.ToString();
    }

    // MARK: Pure core

    private sealed record Hit(DenialReason Reason, string? Pattern, string? Why);

    private static PathVerdict Deny(string raw, Hit h, bool viaSymlink, string? resolved)
        => PathVerdict.Denied(new PathDenial(raw, h.Reason, h.Pattern, h.Why, viaSymlink, resolved));

    private Hit? DenyReason(IReadOnlyList<string> kc)
    {
        if (kc.Count == 0) return new Hit(DenialReason.SystemLocation, "\\", "filesystem root");

        var containing = _roots.Where(r => IsPrefix(r, kc)).ToList();
        if (containing.Count == 0)
        {
            var sys = _systemRoots.FirstOrDefault(s => IsPrefix(s.Components, kc));
            if (sys is not null) return new Hit(DenialReason.SystemLocation, sys.Template, sys.Why);
            return new Hit(DenialReason.OutsideAllowedRoots, null, null);
        }

        // The allowed root itself is a container.
        if (containing.Any(r => r.Count == kc.Count))
            return new Hit(DenialReason.ProtectedLocation, null, "allowed root");

        var root = containing.OrderByDescending(r => r.Count).First();

        Hit? pending = null;
        var exact = _exactOnly.FirstOrDefault(e => KeyEquals(e.Components, kc));
        if (exact is not null) pending = new Hit(DenialReason.ProtectedLocation, exact.Template, exact.Why);

        Hit? ancestorHit = null;
        foreach (var p in _anchored)
        {
            int n = kc.Count, m = p.Components.Count, common = Math.Min(n, m);
            bool prefixMatches = true;
            for (int i = 0; i < common; i++)
            {
                if (!GlobMatcher.Matches(p.Components[i], kc[i])) { prefixMatches = false; break; }
            }
            if (!prefixMatches) continue;
            if (n >= m) return new Hit(DenialReason.ProtectedPath, p.Template, p.Why);
            ancestorHit ??= new Hit(DenialReason.ContainsProtectedPath, p.Template, p.Why);
        }

        for (int i = root.Count; i < kc.Count; i++)
        {
            foreach (var b in _basenames)
                if (GlobMatcher.Matches(b.Components[0], kc[i]))
                    return new Hit(DenialReason.ProtectedName, b.Template, b.Why);
        }

        return pending ?? ancestorHit;
    }

    private static bool IsPrefix(IReadOnlyList<string> prefix, IReadOnlyList<string> of)
    {
        if (prefix.Count > of.Count) return false;
        for (int i = 0; i < prefix.Count; i++)
            if (!string.Equals(prefix[i], of[i], StringComparison.Ordinal)) return false;
        return true;
    }

    private static bool KeyEquals(IReadOnlyList<string> a, IReadOnlyList<string> b)
    {
        if (a.Count != b.Count) return false;
        for (int i = 0; i < a.Count; i++)
            if (!string.Equals(a[i], b[i], StringComparison.Ordinal)) return false;
        return true;
    }

    // MARK: Compilation / templates

    private static string ValidRoot(string r)
    {
        if (!WindowsPath.IsAbsolute(r) || WindowsPath.ContainsNul(r) || WindowsPath.ContainsParentReference(r)
            || WindowsPath.Components(r).Count == 0)
            throw new ProtectedPathsException($"Invalid root: {r}");
        return WindowsPath.Lexical(r);
    }

    private void RejectBadRoot(string original, IReadOnlyList<string> key)
    {
        // A root must be at least drive + one component, and must not be, contain or lie under a system root.
        if (key.Count < 2)
            throw new ProtectedPathsException($"Invalid root (too shallow): {original}");
        foreach (var sys in _systemRoots)
        {
            if (IsPrefix(sys.Components, key) || IsPrefix(key, sys.Components))
                throw new ProtectedPathsException($"Invalid root (system location): {original}");
        }
    }

    /// <summary>
    /// Compiles an exact-only template. These are matched by literal component equality (never
    /// <see cref="GlobMatcher"/>), so the machine-supplied base dir already matches literally and no
    /// glob escaping is needed.
    /// </summary>
    private static IEnumerable<Compiled> Compile(WindowsEnvironment env, string template, string why)
    {
        string? expanded = ExpandTemplate(env, template);
        if (expanded is null) yield break;
        yield return new Compiled(template, why, WindowsPath.KeyComponents(expanded));
    }

    /// <summary>
    /// Compiles an anchored template. Anchored templates are matched component-by-component with
    /// <see cref="GlobMatcher"/>, so glob metacharacters in the machine-supplied base dir (home / AppData /
    /// ...) are escaped per component; the template's own suffix keeps its glob meaning. This fixes
    /// issue #176: a profile path containing '[', ']', '*' or '?' used to be read as a glob (e.g. the
    /// component <c>da[t]</c> as the class <c>[t]</c>), so an anchored rule like <c>~/.aws</c> failed to
    /// match and the secret was left unprotected. Escaping is fail-closed: it can only make the gate match
    /// the literal path, never less.
    /// </summary>
    private static IEnumerable<Compiled> CompileAnchored(WindowsEnvironment env, string template, string why)
    {
        var components = ExpandAnchoredComponents(env, template);
        if (components is null) yield break;
        yield return new Compiled(template, why, components);
    }

    private static string? ExpandTemplate(WindowsEnvironment env, string template)
    {
        if (SplitTemplate(env, template) is not { } split) return null;
        return split.BaseDir + split.Suffix;
    }

    /// <summary>Key components for an anchored template: the literal base dir glob-escaped per component,
    /// followed by the template suffix (which keeps its glob metacharacters).</summary>
    private static IReadOnlyList<string>? ExpandAnchoredComponents(WindowsEnvironment env, string template)
    {
        if (SplitTemplate(env, template) is not { } split) return null;
        var comps = WindowsPath.KeyComponents(split.BaseDir).Select(EscapeGlob).ToList();
        comps.AddRange(WindowsPath.KeyComponents(split.Suffix));
        return comps;
    }

    /// <summary>Splits a template into its machine-supplied base dir and the literal suffix after the root
    /// token. Returns null when the root token is unavailable on this machine.</summary>
    private static (string BaseDir, string Suffix)? SplitTemplate(WindowsEnvironment env, string template)
    {
        (string token, string baseDir)[] roots =
        {
            ("%USERPROFILE%", env.UserProfile),
            ("~", env.UserProfile),
            ("%APPDATA%", env.AppData),
            ("%LOCALAPPDATA%", env.LocalAppData),
            ("%PROGRAMDATA%", env.ProgramData),
            ("%TEMP%", env.Temp),
            ("%TMP%", env.Temp),
        };
        foreach (var (token, baseDir) in roots)
        {
            if (template == token)
                return (baseDir, "");
            if (template.StartsWith(token + "\\", StringComparison.Ordinal)
                || template.StartsWith(token + "/", StringComparison.Ordinal))
                return (baseDir, template.Substring(token.Length));
        }
        // An absolute literal template (already a real path).
        if (WindowsPath.IsAbsolute(template)) return (template, "");
        return null; // unknown token: unavailable on this machine
    }

    private Compiled CompileAdditional(string pattern)
    {
        ProtectedPathsException Bad(string why) => new($"Invalid protect pattern '{pattern}': {why}");
        if (!WindowsPath.IsAbsolute(pattern)) throw Bad("pattern must be absolute");
        if (WindowsPath.ContainsNul(pattern)) throw Bad("pattern contains NUL");
        if (WindowsPath.ContainsParentReference(pattern)) throw Bad("pattern contains \"..\"");
        var comps = WindowsPath.KeyComponents(pattern).ToList();
        if (comps.Count > 0 && comps[^1] == "**") comps.RemoveAt(comps.Count - 1);
        if (comps.Count == 0) throw Bad("pattern would match everything");
        // Must not cover, equal or be an ancestor of an allowed root.
        foreach (var r in _roots)
            if (KeyEquals(comps, r) || IsPrefix(comps, r))
                throw Bad("pattern would protect a whole root");
        return new Compiled(pattern, "protected by rule", comps);
    }

    private static string[] SystemRootTemplates(string drive) => new[]
    {
        drive + @"\Windows",
        drive + @"\Program Files",
        drive + @"\Program Files (x86)",
        drive + @"\ProgramData",
    };

    // MARK: Built-in table (documented in docs/windows-port-plan.md)

    public static readonly (string Template, string Why)[] BuiltInAnchored =
    {
        // Dev credentials / config
        ("~/.ssh", "credentials"),
        ("~/.aws", "credentials"),
        ("~/.gnupg", "credentials"),
        ("~/.azure", "credentials"),
        ("~/.kube", "credentials"),
        ("~/.docker/config.json", "Docker credentials"),
        ("~/.config/gh", "GitHub CLI credentials"),
        ("~/.config/gcloud", "Google Cloud credentials"),
        ("~/.config/git", "git config"),
        ("~/.gitconfig", "git config"),
        ("~/.git-credentials", "credentials"),
        ("~/.netrc", "credentials"),
        ("~/.npmrc", "npm credentials"),
        ("~/.pypirc", "PyPI credentials"),
        ("~/.cargo/credentials*", "Cargo credentials"),
        ("~/.vault-token", "Vault token"),
        ("~/.terraform.d/credentials*", "Terraform credentials"),
        ("~/.gem/credentials", "RubyGems credentials"),
        ("~/.m2/settings*.xml", "Maven credentials"),
        ("~/.password-store", "password store"),
        // AI tools
        ("~/.claude.json*", "Claude Code account/config"),
        ("~/.claude/settings*.json", "Claude Code settings"),
        ("~/.claude/.credentials.json", "Claude Code credentials"),
        ("~/.claude/CLAUDE.md", "Claude Code instructions"),
        ("~/.claude/skills", "Claude Code skills"),
        ("~/.claude/agents", "Claude Code agents"),
        ("~/.claude/commands", "Claude Code commands"),
        ("~/.claude/hooks", "Claude Code hooks"),
        ("~/.claude/keybindings.json", "Claude Code keybindings"),
        ("~/.codex/auth.json", "Codex credentials"),
        ("~/.codex/config.*", "Codex config"),
        ("~/.codex/AGENTS.md", "Codex instructions"),
        ("~/.gemini/oauth_creds.json", "Gemini credentials"),
        ("~/.gemini/settings.json", "Gemini settings"),
        ("~/.gemini/google_accounts.json", "Gemini accounts"),
        ("~/.gemini/GEMINI.md", "Gemini instructions"),
        ("~/.cursor/mcp.json", "Cursor MCP config"),
        ("%APPDATA%/Cursor/User/settings.json", "Cursor settings"),
        ("%APPDATA%/Cursor/User/keybindings.json", "Cursor keybindings"),
        ("%APPDATA%/Cursor/User/snippets", "Cursor snippets"),
        ("%APPDATA%/Claude/claude_desktop_config.json", "Claude desktop MCP config"),
        ("%LOCALAPPDATA%/github-copilot", "Copilot credentials"),
        // Windows credential stores (new; high risk)
        ("%APPDATA%/Microsoft/Credentials", "Windows Credential Manager"),
        ("%LOCALAPPDATA%/Microsoft/Credentials", "Windows Credential Manager"),
        ("%APPDATA%/Microsoft/Protect", "DPAPI master keys"),
        ("%LOCALAPPDATA%/Microsoft/Protect", "DPAPI master keys"),
        ("%APPDATA%/Microsoft/Vault", "Windows Vault"),
        ("%LOCALAPPDATA%/Microsoft/Vault", "Windows Vault"),
        ("%APPDATA%/Microsoft/Crypto", "cryptographic keys"),
        ("%LOCALAPPDATA%/Microsoft/Crypto", "cryptographic keys"),
        ("%APPDATA%/Microsoft/SystemCertificates", "certificates"),
        // Shell config and history
        ("~/.bashrc", "shell config"),
        ("~/.bash_profile", "shell config"),
        ("~/.profile", "shell config"),
        ("~/.bash_history", "shell history"),
        ("~/.zsh_history", "shell history"),
        ("%APPDATA%/Microsoft/Windows/PowerShell/PSReadLine/ConsoleHost_history.txt", "PowerShell history"),
        // Browsers
        ("%LOCALAPPDATA%/Google/Chrome/User Data/*/Login Data*", "browser passwords"),
        ("%LOCALAPPDATA%/Google/Chrome/User Data/*/Cookies*", "browser cookies"),
        ("%LOCALAPPDATA%/Microsoft/Edge/User Data/*/Login Data*", "browser passwords"),
        ("%LOCALAPPDATA%/Microsoft/Edge/User Data/*/Cookies*", "browser cookies"),
        ("%APPDATA%/Mozilla/Firefox/Profiles/*/logins.json", "browser passwords"),
        ("%APPDATA%/Mozilla/Firefox/Profiles/*/key4.db", "browser password key"),
        ("%APPDATA%/Mozilla/Firefox/Profiles/*/cookies.sqlite", "browser cookies"),
        // Mail
        ("%LOCALAPPDATA%/Microsoft/Outlook", "Outlook data"),
        ("%APPDATA%/Microsoft/Outlook", "Outlook data"),
        // Self (settings in Roaming; audit log + rules cache in Local)
        ("%APPDATA%/AIDiskKeeper", "AI Disk Keeper settings and rules"),
        ("%LOCALAPPDATA%/AIDiskKeeper", "AI Disk Keeper audit log and cache"),
    };

    public static readonly string[] BuiltInExactOnly =
    {
        "~",
        "~/AppData",
        "~/AppData/Roaming",
        "~/AppData/Local",
        "~/AppData/LocalLow",
        "~/Documents",
        "~/Desktop",
        "~/Downloads",
        "~/Pictures",
        "~/Music",
        "~/Videos",
        "~/Favorites",
        "~/Contacts",
        "~/Links",
        "~/Saved Games",
        "~/.cache",
        "~/.config",
        "~/.local",
    };

    public static readonly (string Template, string Why)[] BuiltInBasenames =
    {
        (".env", "environment secrets"),
        (".env.*", "environment secrets"),
        ("*.pem", "private key"),
        ("*.key", "private key"),
        ("*.p12", "certificate bundle"),
        ("*.pfx", "certificate bundle"),
        ("*.ppk", "PuTTY private key"),
        ("id_rsa*", "SSH key"),
        ("id_ed25519*", "SSH key"),
        ("id_ecdsa*", "SSH key"),
        ("id_dsa*", "SSH key"),
        ("CLAUDE.md", "agent instructions"),
        ("AGENTS.md", "agent instructions"),
        ("GEMINI.md", "agent instructions"),
        (".credentials.json", "credentials"),
        (".git", "git repository data"),
    };
}
