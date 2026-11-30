using DiskKeeperCore.Model;

namespace DiskKeeperCore.Rules;

public enum MatchKind { Self, Children, Find }

/// <summary>The <c>match</c> block of a rule. Only the keys for the chosen <see cref="Kind"/> are meaningful.</summary>
public sealed class RuleMatch
{
    public MatchKind Kind { get; init; }
    public string Glob { get; init; } = "*";
    public string Type { get; init; } = "any"; // directory | file | any
    public int Depth { get; init; } = 1;
    public bool IncludeHidden { get; init; }
    public IReadOnlyList<string> Exclude { get; init; } = Array.Empty<string>();
    public string? Name { get; init; }
    public string? Marker { get; init; }
    public int MaxDepth { get; init; }
    public bool Prune { get; init; } = true;
}

/// <summary>One <c>tierWhen[].if</c> condition. All present keys must hold (AND).</summary>
public sealed class TierCondition
{
    public double? OlderThanDays { get; init; }
    public double? NewerThanDays { get; init; }
    public double? SizeOverMB { get; init; }
    public string? MarkerExists { get; init; }
}

public sealed class TierWhenEntry
{
    public required TierCondition If { get; init; }
    public RiskTier Tier { get; init; }
}

/// <summary>A localized title/explanation pair.</summary>
public sealed class LocalizedText
{
    public string? Title { get; init; }
    public string? Explanation { get; init; }
}

/// <summary>A fully loaded, path-expanded rule ready for a scanner. Port of the Swift loaded-rule shape.</summary>
public sealed class LoadedRule
{
    public required ToolId Tool { get; init; }
    public required string Id { get; init; }
    public required string Title { get; init; }
    public required ItemCategory Category { get; init; }
    /// <summary>Absolute Windows paths, templates already expanded; guard-refused paths already dropped.</summary>
    public required IReadOnlyList<string> Paths { get; init; }
    public required RuleMatch Match { get; init; }
    public RiskTier Tier { get; init; }
    public IReadOnlyList<TierWhenEntry> TierWhen { get; init; } = Array.Empty<TierWhenEntry>();
    public required string Explanation { get; init; }
    public CleanupMethod Cleanup { get; init; } = CleanupMethod.Trash;
    public string? RequiresAppQuit { get; init; }
    public IReadOnlyDictionary<string, LocalizedText> Localized { get; init; } =
        new Dictionary<string, LocalizedText>();
}

/// <summary>A file-level validation error, rendered as <c>&lt;file&gt;: &lt;jsonPath&gt;: &lt;message&gt;</c>.</summary>
public sealed record RuleLoadError(string File, string JsonPath, string Message)
{
    public override string ToString() => $"{File}: {JsonPath}: {Message}";
}

/// <summary>The outcome of loading one or more rule files.</summary>
public sealed class RuleLoadResult
{
    public IReadOnlyList<LoadedRule> Rules { get; init; } = Array.Empty<LoadedRule>();
    /// <summary>Expanded absolute protect patterns to hand to <see cref="Safety.ProtectedPaths"/>.</summary>
    public IReadOnlyList<string> ProtectPatterns { get; init; } = Array.Empty<string>();
    public IReadOnlyList<string> Warnings { get; init; } = Array.Empty<string>();
    public IReadOnlyList<RuleLoadError> Errors { get; init; } = Array.Empty<RuleLoadError>();
}
