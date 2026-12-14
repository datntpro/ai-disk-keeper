using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Cleanup;

/// <summary>
/// What an executed plan does to an item. Windows v5b has one action: move to the Recycle Bin (undoable).
/// Permanent delete is deliberately out of scope (off by default; it needs a Settings switch and a second
/// confirmation the UI owns, neither of which exists yet). Port of the macOS <c>CleanupAction</c>, trimmed.
/// </summary>
public enum CleanupAction
{
    /// <summary>Move to the Recycle Bin via <c>IFileOperation</c> (FOF_ALLOWUNDO): recoverable.</summary>
    Trash,
}

/// <summary>Kind of the filesystem object behind an item, from its attributes.</summary>
public enum ItemKind
{
    File,
    Directory,
    Other,
}

/// <summary>
/// Identity of a filesystem object taken at plan time and compared again right before the move. The Windows
/// equivalent of the macOS <c>(device, inode)</c> fingerprint is <c>(VolumeSerialNumber, FileIndex)</c> from
/// <c>GetFileInformationByHandle</c> (via <see cref="DiskKeeperCore.FS.IFileProbe"/>). <see cref="HasIdentity"/>
/// is false when the probe could not read the id (off Windows, or a volume that does not report a file index);
/// identity is then compared on <see cref="Kind"/> alone.
/// </summary>
public readonly record struct ItemFingerprint(ItemKind Kind, ulong VolumeSerial, ulong FileIndex, bool HasIdentity)
{
    public static ItemFingerprint OfKind(ItemKind kind) => new(kind, 0, 0, false);
}

/// <summary>How much an item may change between scan and cleanup before it is refused.</summary>
public readonly record struct ChangeTolerance(double MtimeSlackSeconds, long SizeSlackBytes, double SizeSlackFraction)
{
    /// <summary>Newest mtime at most 2 s later than scanned; |Δ size| within max(1 MiB, 5 %).</summary>
    public static readonly ChangeTolerance Default = new(2, 1 << 20, 0.05);
}

/// <summary>What the scan recorded vs. what a fresh re-measure found (for the audit line and UI).</summary>
public readonly record struct ChangeDetail(
    long ScannedBytes, long CurrentBytes, DateTimeOffset? ScannedModified, DateTimeOffset? CurrentModified);

/// <summary>Stable machine code for a blocker; written to the audit log and pinned by tests.</summary>
public enum BlockerCode
{
    KeepTier,
    NotActionable,
    MethodNotSupported,
    ToolCommandUnavailable,
    NotBulkSelectable,
    ProtectedPath,
    Missing,
    IsReparsePoint,
    SymlinkInParentChain,
    IdentityChanged,
    ChangedSinceScan,
    InUse,
    InUseUnknown,
    Duplicate,
    NestedInAnotherItem,
    SizingFailed,
    ContainsProtectedContent,
    ProtectedContentScanIncomplete,
    TrashFailed,
    TrashUnsupported,
}

/// <summary>
/// A reason an item will not be moved to the Recycle Bin. Carries a stable <see cref="Code"/> (for the audit
/// log and tests) and user-facing English. A subset of the macOS <c>CleanupBlocker</c>: only the reasons the
/// Trash-only Windows v5b engine can produce.
/// </summary>
public sealed record CleanupBlocker
{
    public BlockerCode Code { get; }
    public string Message { get; }
    /// <summary>Extra machine detail kept distinct in the audit reason (e.g. the denial reason or a nested item id).</summary>
    public string? Detail { get; }

    private CleanupBlocker(BlockerCode code, string message, string? detail = null)
    {
        Code = code;
        Message = message;
        Detail = detail;
    }

    /// <summary>The token written to the audit log's <c>reasons</c> list.</summary>
    public string AuditReason => Detail is null ? CodeString : $"{CodeString}:{Detail}";

    public string CodeString => CodeStringFor(Code);

    /// <summary>The stable audit token for a code (the inverse of <see cref="TryParseCode"/>).</summary>
    public static string CodeStringFor(BlockerCode code) => code switch
    {
        BlockerCode.KeepTier => "keepTier",
        BlockerCode.NotActionable => "notActionable",
        BlockerCode.MethodNotSupported => "methodNotSupported",
        BlockerCode.ToolCommandUnavailable => "toolCommandUnavailable",
        BlockerCode.NotBulkSelectable => "notBulkSelectable",
        BlockerCode.ProtectedPath => "protectedPath",
        BlockerCode.Missing => "missing",
        BlockerCode.IsReparsePoint => "isReparsePoint",
        BlockerCode.SymlinkInParentChain => "symlinkInParentChain",
        BlockerCode.IdentityChanged => "identityChanged",
        BlockerCode.ChangedSinceScan => "changedSinceScan",
        BlockerCode.InUse => "inUse",
        BlockerCode.InUseUnknown => "inUseUnknown",
        BlockerCode.Duplicate => "duplicate",
        BlockerCode.NestedInAnotherItem => "nestedInAnotherItem",
        BlockerCode.SizingFailed => "sizingFailed",
        BlockerCode.ContainsProtectedContent => "containsProtectedContent",
        BlockerCode.ProtectedContentScanIncomplete => "protectedContentScanIncomplete",
        BlockerCode.TrashFailed => "trashFailed",
        BlockerCode.TrashUnsupported => "trashUnsupported",
        _ => code.ToString(),
    };

    /// <summary>Parses an audit reason token (<c>code</c> or <c>code:detail</c>) back to its code and detail.</summary>
    public static bool TryParseCode(string auditReason, out BlockerCode code, out string? detail)
    {
        if (auditReason is null) { code = default; detail = null; return false; }
        int colon = auditReason.IndexOf(':');
        string token = colon < 0 ? auditReason : auditReason[..colon];
        detail = colon < 0 ? null : auditReason[(colon + 1)..];
        foreach (var c in Enum.GetValues<BlockerCode>())
        {
            if (string.Equals(CodeStringFor(c), token, StringComparison.Ordinal)) { code = c; return true; }
        }
        code = default;
        return false;
    }

    // MARK: Factories

    public static readonly CleanupBlocker KeepTier =
        new(BlockerCode.KeepTier, "Marked Keep: this is never cleaned.");
    public static readonly CleanupBlocker NotActionable =
        new(BlockerCode.NotActionable, "Report only: there is no cleanup action for this item.");
    public static readonly CleanupBlocker ToolCommandUnavailable =
        new(BlockerCode.ToolCommandUnavailable, "Cleaning this item with its own tool isn't available here.");
    public static readonly CleanupBlocker NotBulkSelectable =
        new(BlockerCode.NotBulkSelectable, "Only Safe items can be selected in bulk. Select this one on its own to review it.");
    public static readonly CleanupBlocker Missing =
        new(BlockerCode.Missing, "The item no longer exists.");
    public static readonly CleanupBlocker IsReparsePoint =
        new(BlockerCode.IsReparsePoint, "The item is now a symbolic link, junction or mount point.");
    public static readonly CleanupBlocker IdentityChanged =
        new(BlockerCode.IdentityChanged, "The item was replaced after it was scanned.");
    public static readonly CleanupBlocker InUseUnknown =
        new(BlockerCode.InUseUnknown, "Could not tell whether something is using this (it may hold too many files or folders to check), so it was left alone.");
    public static readonly CleanupBlocker Duplicate =
        new(BlockerCode.Duplicate, "The item was selected more than once.");

    public static CleanupBlocker MethodNotSupported(string method) =>
        new(BlockerCode.MethodNotSupported, $"Cleanup method '{method}' is not supported yet.", method);

    public static CleanupBlocker ProtectedPath(PathDenial denial) =>
        new(BlockerCode.ProtectedPath,
            $"Protected location ({denial.Why ?? denial.Reason.ToString()}), so it was left alone.",
            denial.Reason.ToString());

    public static CleanupBlocker SymlinkInParentChain(string resolvedParent) =>
        new(BlockerCode.SymlinkInParentChain, $"A parent folder is a link (resolves to {resolvedParent}).");

    public static CleanupBlocker ChangedSinceScan(ChangeDetail detail) =>
        new(BlockerCode.ChangedSinceScan, "The item changed after it was scanned. Rescan to review it again.",
            $"{detail.ScannedBytes}->{detail.CurrentBytes}");

    public static CleanupBlocker InUse(string process, int pid) =>
        new(BlockerCode.InUse, $"In use by {process} (pid {pid}).", process);

    public static CleanupBlocker NestedInAnotherItem(string otherItemId) =>
        new(BlockerCode.NestedInAnotherItem, "The item overlaps another selected item.", otherItemId);

    public static CleanupBlocker SizingFailed(string why) =>
        new(BlockerCode.SizingFailed, $"Could not re-measure the item: {why}");

    public static CleanupBlocker ContainsProtectedContent(IReadOnlyList<string> names) =>
        new(BlockerCode.ContainsProtectedContent,
            $"Contains protected files ({string.Join(", ", names)}), so it was left alone.",
            string.Join("|", names));

    public static CleanupBlocker ProtectedContentScanIncomplete(int scanned) =>
        new(BlockerCode.ProtectedContentScanIncomplete,
            $"Could not finish checking this folder for protected files (it has more than {scanned} items), so it was left alone.",
            scanned.ToString());

    public static CleanupBlocker TrashFailed(string error) =>
        new(BlockerCode.TrashFailed, $"Could not move to the Recycle Bin: {error}", error);

    /// <summary>The bin cannot take this item (#214): carries the clear reason; never a silent permanent delete.</summary>
    public static CleanupBlocker TrashUnsupportedBecause(string reason) =>
        new(BlockerCode.TrashUnsupported, reason);

    public static CleanupBlocker ParentChanged(string why) =>
        new(BlockerCode.SymlinkInParentChain, $"The parent folder changed or could not be pinned ({why}), so it was left alone.", why);

    public static readonly CleanupBlocker TrashUnsupported =
        new(BlockerCode.TrashUnsupported, "The Recycle Bin is not available on this volume or platform.");
}
