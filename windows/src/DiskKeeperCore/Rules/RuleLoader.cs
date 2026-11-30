using System.Text.Json;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Rules;

/// <summary>
/// Loads scanner rules from JSON (schema v1, docs/rules.md), expanding path templates against a Windows
/// environment and checking each path against the protected-path guard. The loader is the validator of
/// record. v1 (foundation) covers the common cases; see the shortcut notes for what is deferred.
/// </summary>
public sealed class RuleLoader
{
    private readonly WindowsEnvironment _env;
    private readonly ProtectedPaths _guard;

    public RuleLoader(WindowsEnvironment env, ProtectedPaths guard)
    {
        _env = env;
        _guard = guard;
    }

    /// <summary>Directory the bundled rule JSON files are copied to, next to the assembly.</summary>
    public static string BundledRulesDirectory => Path.Combine(AppContext.BaseDirectory, "Rules");

    private static readonly JsonDocumentOptions DocOptions = new()
    {
        CommentHandling = JsonCommentHandling.Disallow,
        AllowTrailingCommas = false,
    };

    private static readonly HashSet<string> FileKeys = new(StringComparer.Ordinal)
        { "schemaVersion", "tool", "protect", "rules" };
    private static readonly HashSet<string> ToolKeys = new(StringComparer.Ordinal) { "id", "name", "docs" };
    private static readonly HashSet<string> RuleKeys = new(StringComparer.Ordinal)
        { "id", "title", "category", "paths", "match", "project", "tier", "tierWhen", "explanation", "cleanup", "localized" };

    /// <summary>Loads every <c>*.json</c> in <paramref name="directory"/> (file-name order), de-duplicating rule ids.</summary>
    public RuleLoadResult LoadDirectory(string directory)
    {
        if (!Directory.Exists(directory))
            return new RuleLoadResult { Errors = new[] { new RuleLoadError(directory, "", "unreadableDirectory") } };

        var rules = new List<LoadedRule>();
        var protect = new List<string>();
        var warnings = new List<string>();
        var errors = new List<RuleLoadError>();
        var seenIds = new HashSet<string>(StringComparer.Ordinal);

        foreach (var file in Directory.GetFiles(directory, "*.json").OrderBy(f => Path.GetFileName(f), StringComparer.Ordinal))
        {
            string text;
            try { text = File.ReadAllText(file); }
            catch { errors.Add(new RuleLoadError(Path.GetFileName(file), "", "unreadableFile")); continue; }

            var one = LoadText(Path.GetFileName(file), text);
            protect.AddRange(one.ProtectPatterns);
            warnings.AddRange(one.Warnings);
            errors.AddRange(one.Errors);
            foreach (var r in one.Rules)
            {
                if (!seenIds.Add(r.Id))
                {
                    errors.Add(new RuleLoadError(Path.GetFileName(file), $"rules[{r.Id}]", $"duplicateRuleID: {r.Id}"));
                    continue;
                }
                rules.Add(r);
            }
        }

        return new RuleLoadResult { Rules = rules, ProtectPatterns = protect, Warnings = warnings, Errors = errors };
    }

    /// <summary>Loads one rule file's JSON text. On any error the file contributes no rules (but valid protect patterns are kept).</summary>
    public RuleLoadResult LoadText(string file, string json)
    {
        var warnings = new List<string>();
        var errors = new List<RuleLoadError>();
        var protect = new List<string>();
        var rules = new List<LoadedRule>();

        JsonDocument doc;
        try { doc = JsonDocument.Parse(json, DocOptions); }
        catch (JsonException ex) { return Fail(file, "", $"invalidJSON: {ex.Message}"); }

        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
                return Fail(file, "", "typeMismatch: top level must be an object");

            DuplicateOrUnknown(root, FileKeys, "", errors);

            if (!root.TryGetProperty("schemaVersion", out var sv) || sv.ValueKind != JsonValueKind.Number || sv.GetInt32() != 1)
                errors.Add(new RuleLoadError(file, "schemaVersion", "unsupportedSchemaVersion: must be 1"));

            ToolId tool = default;
            if (!root.TryGetProperty("tool", out var toolEl) || toolEl.ValueKind != JsonValueKind.Object)
                errors.Add(new RuleLoadError(file, "tool", "missingKey: tool"));
            else
            {
                DuplicateOrUnknown(toolEl, ToolKeys, "tool", errors);
                var rawId = toolEl.TryGetProperty("id", out var idEl) ? idEl.GetString() : null;
                if (rawId is null || !ToolId.IsValid(rawId))
                    errors.Add(new RuleLoadError(file, "tool.id", $"invalidValue: tool id '{rawId}'"));
                else
                    tool = new ToolId(rawId);
            }

            // protect patterns: expanded; kept even if rules are later rejected.
            if (root.TryGetProperty("protect", out var protEl) && protEl.ValueKind == JsonValueKind.Array)
            {
                foreach (var p in protEl.EnumerateArray())
                {
                    var t = p.GetString();
                    if (t is null) continue;
                    var expanded = RulePathExpander.ExpandProtect(_env, t);
                    if (expanded is not null) protect.Add(expanded);
                }
            }

            if (!root.TryGetProperty("rules", out var rulesEl) || rulesEl.ValueKind != JsonValueKind.Array || rulesEl.GetArrayLength() == 0)
                errors.Add(new RuleLoadError(file, "rules", "missingKey: rules (1..200)"));
            else if (tool.RawValue is not null)
            {
                int i = 0;
                foreach (var ruleEl in rulesEl.EnumerateArray())
                {
                    ParseRule(file, $"rules[{i}]", ruleEl, tool, rules, warnings, errors);
                    i++;
                }
            }
        }

        // A file is accepted or rejected as a whole: on any error, drop its rules but keep protect patterns.
        if (errors.Count > 0) rules.Clear();

        return new RuleLoadResult { Rules = rules, ProtectPatterns = protect, Warnings = warnings, Errors = errors };

        RuleLoadResult Fail(string f, string path, string msg)
            => new() { Errors = new[] { new RuleLoadError(f, path, msg) } };
    }

    private void ParseRule(string file, string jp, JsonElement el, ToolId tool,
        List<LoadedRule> rules, List<string> warnings, List<RuleLoadError> errors)
    {
        if (el.ValueKind != JsonValueKind.Object) { errors.Add(new(file, jp, "typeMismatch: rule must be an object")); return; }
        DuplicateOrUnknown(el, RuleKeys, jp, errors);

        string? id = Str(el, "id");
        string? title = Str(el, "title");
        string? categoryRaw = Str(el, "category");
        string? explanation = Str(el, "explanation");
        string? tierRaw = Str(el, "tier");

        if (id is null || !id.StartsWith(tool.RawValue + ".", StringComparison.Ordinal))
            errors.Add(new(file, $"{jp}.id", $"invalidRuleID: '{id}' must start with '{tool.RawValue}.'"));
        if (title is null || title.Length is < 1 or > 80)
            errors.Add(new(file, $"{jp}.title", "invalidValue: title 1..80 chars"));
        if (explanation is null || explanation.Length is < 1 or > 1000)
            errors.Add(new(file, $"{jp}.explanation", "invalidValue: explanation 1..1000 chars"));

        if (!TryParseCategory(categoryRaw, out var category))
            errors.Add(new(file, $"{jp}.category", $"invalidValue: category '{categoryRaw}'"));

        if (!TryParseTier(tierRaw, out var tier))
            errors.Add(new(file, $"{jp}.tier", $"invalidValue: tier '{tierRaw}'"));

        // model weights can never be safe
        if (category == ItemCategory.ModelWeights && tier == RiskTier.Safe)
            errors.Add(new(file, $"{jp}.tier", "invalidValue: model weights are always Review"));

        var match = ParseMatch(file, $"{jp}.match", el, errors);

        var paths = new List<string>();
        if (!el.TryGetProperty("paths", out var pathsEl) || pathsEl.ValueKind != JsonValueKind.Array || pathsEl.GetArrayLength() == 0)
            errors.Add(new(file, $"{jp}.paths", "missingKey: paths (1..16)"));
        else
        {
            foreach (var pe in pathsEl.EnumerateArray())
            {
                var template = pe.GetString();
                if (template is null) continue;
                var expanded = RulePathExpander.ExpandPath(_env, template);
                if (expanded is null) continue; // unavailable on this machine: skipped, not an error
                if (!RulePathExpander.IsInsideAllowedRoots(_env, expanded))
                {
                    errors.Add(new(file, $"{jp}.paths", $"pathOutsideAllowedRoots: {expanded}"));
                    continue;
                }
                var verdict = _guard.Check(expanded);
                if (!verdict.IsAllowed)
                {
                    bool containerOk = match is not null && match.Kind != MatchKind.Self
                        && verdict.Denial is { Reason: DenialReason.ContainsProtectedPath or DenialReason.ProtectedLocation };
                    if (!containerOk)
                    {
                        warnings.Add($"{file}: {jp}.paths: protectedPathTarget: {expanded} ({verdict.Denial?.Why})");
                        continue;
                    }
                }
                paths.Add(expanded);
            }
        }

        var tierWhen = ParseTierWhen(file, $"{jp}.tierWhen", el, category, errors);
        var (cleanup, requiresAppQuit) = ParseCleanup(file, $"{jp}.cleanup", el, errors);
        var localized = ParseLocalized(file, $"{jp}.localized", el, errors);

        if (errors.Count > 0) return; // whole-file rejection happens in LoadText; avoid half-built rules
        if (paths.Count == 0) return; // all paths dropped/unavailable: emit no rule

        rules.Add(new LoadedRule
        {
            Tool = tool,
            Id = id!,
            Title = title!,
            Category = category,
            Paths = paths,
            Match = match!,
            Tier = tier,
            TierWhen = tierWhen,
            Explanation = explanation!,
            Cleanup = cleanup,
            RequiresAppQuit = requiresAppQuit,
            Localized = localized,
        });
    }

    private static RuleMatch? ParseMatch(string file, string jp, JsonElement rule, List<RuleLoadError> errors)
    {
        if (!rule.TryGetProperty("match", out var m) || m.ValueKind != JsonValueKind.Object)
        {
            errors.Add(new(file, jp, "missingKey: match"));
            return null;
        }
        var kindRaw = Str(m, "kind");
        switch (kindRaw)
        {
            case "self":
                DuplicateOrUnknown(m, new HashSet<string>(StringComparer.Ordinal) { "kind" }, jp, errors);
                return new RuleMatch { Kind = MatchKind.Self };
            case "children":
                DuplicateOrUnknown(m, new HashSet<string>(StringComparer.Ordinal)
                    { "kind", "glob", "type", "depth", "includeHidden", "exclude" }, jp, errors);
                return new RuleMatch
                {
                    Kind = MatchKind.Children,
                    Glob = Str(m, "glob") ?? "*",
                    Type = Str(m, "type") ?? "any",
                    Depth = Int(m, "depth", 1),
                    IncludeHidden = Bool(m, "includeHidden", false),
                    Exclude = StrArray(m, "exclude"),
                };
            case "find":
                DuplicateOrUnknown(m, new HashSet<string>(StringComparer.Ordinal)
                    { "kind", "name", "marker", "type", "maxDepth", "prune", "exclude" }, jp, errors);
                var name = Str(m, "name");
                var marker = Str(m, "marker");
                if (name is null) errors.Add(new(file, $"{jp}.name", "missingKey: name"));
                if (marker is null) errors.Add(new(file, $"{jp}.marker", "missingKey: marker"));
                return new RuleMatch
                {
                    Kind = MatchKind.Find,
                    Name = name,
                    Marker = marker,
                    Type = Str(m, "type") ?? "directory",
                    MaxDepth = Int(m, "maxDepth", 1),
                    Prune = Bool(m, "prune", true),
                    Exclude = StrArray(m, "exclude"),
                };
            default:
                errors.Add(new(file, $"{jp}.kind", $"invalidValue: match kind '{kindRaw}'"));
                return null;
        }
    }

    private static IReadOnlyList<TierWhenEntry> ParseTierWhen(string file, string jp, JsonElement rule,
        ItemCategory category, List<RuleLoadError> errors)
    {
        if (!rule.TryGetProperty("tierWhen", out var tw) || tw.ValueKind != JsonValueKind.Array)
            return Array.Empty<TierWhenEntry>();
        var list = new List<TierWhenEntry>();
        int i = 0;
        foreach (var e in tw.EnumerateArray())
        {
            var ip = $"{jp}[{i}]";
            i++;
            if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty("if", out var ifEl)
                || !e.TryGetProperty("tier", out var tierEl))
            {
                errors.Add(new(file, ip, "invalidValue: tierWhen entry needs 'if' and 'tier'"));
                continue;
            }
            if (!TryParseTier(tierEl.GetString(), out var tier))
            {
                errors.Add(new(file, $"{ip}.tier", "invalidValue: tier"));
                continue;
            }
            if (category == ItemCategory.ModelWeights && tier == RiskTier.Safe)
                errors.Add(new(file, $"{ip}.tier", "invalidValue: model weights are always Review"));
            var cond = new TierCondition
            {
                OlderThanDays = Num(ifEl, "olderThanDays"),
                NewerThanDays = Num(ifEl, "newerThanDays"),
                SizeOverMB = Num(ifEl, "sizeOverMB"),
                MarkerExists = Str(ifEl, "markerExists"),
            };
            list.Add(new TierWhenEntry { If = cond, Tier = tier });
        }
        return list;
    }

    private static (CleanupMethod, string?) ParseCleanup(string file, string jp, JsonElement rule, List<RuleLoadError> errors)
    {
        if (!rule.TryGetProperty("cleanup", out var c) || c.ValueKind != JsonValueKind.Object)
            return (CleanupMethod.Trash, null);
        var method = Str(c, "method") ?? "trash";
        string? requiresAppQuit = Str(c, "requiresAppQuit");
        switch (method)
        {
            case "trash":
                return (CleanupMethod.Trash, requiresAppQuit);
            case "none":
                return (CleanupMethod.None, requiresAppQuit);
            case "toolCommand":
                var cmd = Str(c, "command") ?? "";
                var args = StrArray(c, "arguments");
                return (CleanupMethod.ToolCommand(cmd, args), requiresAppQuit);
            default:
                errors.Add(new(file, $"{jp}.method", $"invalidValue: cleanup method '{method}'"));
                return (CleanupMethod.Trash, requiresAppQuit);
        }
    }

    private static IReadOnlyDictionary<string, LocalizedText> ParseLocalized(string file, string jp, JsonElement rule, List<RuleLoadError> errors)
    {
        var map = new Dictionary<string, LocalizedText>(StringComparer.Ordinal);
        if (!rule.TryGetProperty("localized", out var loc) || loc.ValueKind != JsonValueKind.Object)
            return map;
        foreach (var lang in loc.EnumerateObject())
        {
            if (string.Equals(lang.Name, "en", StringComparison.Ordinal))
            {
                errors.Add(new(file, $"{jp}.en", "invalidValue: localizedBaseLanguage ('en' is the base field)"));
                continue;
            }
            map[lang.Name] = new LocalizedText
            {
                Title = Str(lang.Value, "title"),
                Explanation = Str(lang.Value, "explanation"),
            };
        }
        return map;
    }

    // MARK: helpers

    private static bool DuplicateOrUnknown(JsonElement obj, HashSet<string> allowed, string jp, List<RuleLoadError> errors)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        bool bad = false;
        foreach (var prop in obj.EnumerateObject())
        {
            if (!seen.Add(prop.Name))
            {
                errors.Add(new("", jp, $"duplicateKey: '{prop.Name}'"));
                bad = true;
            }
            if (!allowed.Contains(prop.Name))
            {
                errors.Add(new("", jp, $"unknownKey: '{prop.Name}'"));
                bad = true;
            }
        }
        return bad;
    }

    private static string? Str(JsonElement obj, string name)
        => obj.TryGetProperty(name, out var p) && p.ValueKind == JsonValueKind.String ? p.GetString() : null;

    private static double? Num(JsonElement obj, string name)
        => obj.TryGetProperty(name, out var p) && p.ValueKind == JsonValueKind.Number ? p.GetDouble() : null;

    private static int Int(JsonElement obj, string name, int fallback)
        => obj.TryGetProperty(name, out var p) && p.ValueKind == JsonValueKind.Number ? p.GetInt32() : fallback;

    private static bool Bool(JsonElement obj, string name, bool fallback)
        => obj.TryGetProperty(name, out var p) && (p.ValueKind == JsonValueKind.True || p.ValueKind == JsonValueKind.False)
            ? p.GetBoolean() : fallback;

    private static IReadOnlyList<string> StrArray(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var p) || p.ValueKind != JsonValueKind.Array) return Array.Empty<string>();
        var list = new List<string>();
        foreach (var e in p.EnumerateArray())
            if (e.ValueKind == JsonValueKind.String) list.Add(e.GetString()!);
        return list;
    }

    private static bool TryParseCategory(string? raw, out ItemCategory category)
    {
        category = ItemCategory.AiToolData;
        switch (raw)
        {
            case "aiToolData": category = ItemCategory.AiToolData; return true;
            case "worktree": category = ItemCategory.Worktree; return true;
            case "buildArtifact": category = ItemCategory.BuildArtifact; return true;
            case "modelWeights": category = ItemCategory.ModelWeights; return true;
            case "systemJunk": category = ItemCategory.SystemJunk; return true;
            case "docker": category = ItemCategory.Docker; return true;
            // built-in-only categories are rejected for rules
            default: return false;
        }
    }

    private static bool TryParseTier(string? raw, out RiskTier tier)
    {
        switch (raw)
        {
            case "safe": tier = RiskTier.Safe; return true;
            case "review": tier = RiskTier.Review; return true;
            case "keep": tier = RiskTier.Keep; return true;
            default: tier = RiskTier.Review; return false;
        }
    }
}
