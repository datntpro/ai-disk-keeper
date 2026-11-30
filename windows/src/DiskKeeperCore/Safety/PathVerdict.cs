namespace DiskKeeperCore.Safety;

/// <summary>Why a path was denied. Port of the macOS <c>PathDenial.Reason</c>, adapted to Windows.</summary>
public enum DenialReason
{
    InvalidPath,
    ParentTraversal,
    OutsideAllowedRoots,
    SystemLocation,
    /// <summary>The path exists but its real (reparse-free) location could not be read, so it is denied (fail closed).</summary>
    Unresolvable,
    /// <summary>The path is, or is inside, a protected (credential/config) location.</summary>
    ProtectedPath,
    /// <summary>A component matches a protected basename (<c>.env</c>, <c>*.pem</c>, <c>.git</c>, ...).</summary>
    ProtectedName,
    /// <summary>Container: the path itself must never be an item (allowed root, known folder), but may be scanned inside.</summary>
    ProtectedLocation,
    /// <summary>Container: an ancestor of protected data (e.g. <c>%USERPROFILE%\.docker</c> above <c>config.json</c>).</summary>
    ContainsProtectedPath,
}

public static class DenialReasonExtensions
{
    /// <summary>Hard reasons block cleanup outright; container reasons only forbid the path itself as an item.</summary>
    public static bool IsHard(this DenialReason reason) => reason switch
    {
        DenialReason.ProtectedLocation or DenialReason.ContainsProtectedPath => false,
        _ => true,
    };
}

/// <summary>A denial with the pattern and reason that produced it.</summary>
public sealed record PathDenial(
    string Path,
    DenialReason Reason,
    string? MatchedPattern = null,
    string? Why = null,
    bool ViaSymlink = false,
    string? ResolvedPath = null);

/// <summary>The result of <see cref="ProtectedPaths.Check(string)"/>: allowed, or a denial.</summary>
public sealed class PathVerdict
{
    public bool IsAllowed { get; }
    public PathDenial? Denial { get; }

    private PathVerdict(bool allowed, PathDenial? denial)
    {
        IsAllowed = allowed;
        Denial = denial;
    }

    public static readonly PathVerdict Allowed = new(true, null);
    public static PathVerdict Denied(PathDenial denial) => new(false, denial);
}
