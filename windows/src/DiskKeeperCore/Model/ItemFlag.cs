namespace DiskKeeperCore.Model;

/// <summary>
/// Annotations on a scan item. Stored as a set on <see cref="ScanItem"/>.
/// Port of the Swift <c>ItemFlag</c>; camelCase JSON values match the Swift raw values.
/// </summary>
public enum ItemFlag
{
    /// <summary>Sizing hit permission/IO errors: size is a lower bound.</summary>
    SizeIncomplete,
    /// <summary>Held open / owned by a running process.</summary>
    InUse,
    /// <summary>The item path itself is a symlink/reparse point (size reported as 0).</summary>
    Symlink,
    /// <summary>Contains mount points that were not crossed.</summary>
    OtherVolume,
    /// <summary>Some content was blocked by permissions.</summary>
    NeedsFullDiskAccess,
    /// <summary>Bytes may be shared with other items (hardlinks, clones, shared blobs).</summary>
    SharedStorage,
    /// <summary>Content is cloud-only placeholder (never read; sizes are metadata).</summary>
    Dataless,
    /// <summary>A folder item that holds protected files (.git, .env, keys, credentials).</summary>
    ContainsProtectedContent,
    /// <summary>Duplicate-group member the keep rule suggests keeping (UI hint only).</summary>
    SuggestedKeeper,
}
