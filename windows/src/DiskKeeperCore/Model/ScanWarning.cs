namespace DiskKeeperCore.Model;

/// <summary>
/// A non-fatal problem encountered during a scan. Port of the Swift <c>ScanWarning</c>.
/// shortcut: the Swift structured <c>Code</c> payload is not ported in v1 (foundation); add it when the
/// Windows scanners that emit those codes land. <see cref="Message"/> carries the English text meanwhile.
/// </summary>
public sealed class ScanWarning
{
    public enum Kind
    {
        PermissionDenied,
        NeedsFullDiskAccess,
        NotFound,
        RuleError,
        ScannerFailed,
        Timeout,
        Other,
    }

    [System.Text.Json.Serialization.JsonPropertyName("kind")]
    public Kind WarningKind { get; init; }
    public string? Path { get; init; }
    public string? RuleId { get; init; }
    /// <summary>English text (CLI, logs).</summary>
    public string Message { get; init; } = string.Empty;

    public ScanWarning() { }

    public ScanWarning(Kind kind, string message, string? path = null, string? ruleId = null)
    {
        WarningKind = kind;
        Message = message;
        Path = path;
        RuleId = ruleId;
    }
}
