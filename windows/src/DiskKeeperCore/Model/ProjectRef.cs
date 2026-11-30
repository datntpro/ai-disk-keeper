namespace DiskKeeperCore.Model;

/// <summary>
/// The project/repo an item belongs to. Equality and hashing use <see cref="Id"/> ONLY, so a different
/// <see cref="DisplayName"/> never splits a project bucket. Port of the Swift <c>ProjectRef</c>.
/// </summary>
public sealed class ProjectRef : IEquatable<ProjectRef>
{
    /// <summary>Canonical key: lexically normalized absolute repo path, or <c>name:&lt;name&gt;</c> when unknown.</summary>
    public string Id { get; }
    public string DisplayName { get; }

    public ProjectRef(string id, string displayName)
    {
        Id = id ?? throw new ArgumentNullException(nameof(id));
        DisplayName = displayName ?? throw new ArgumentNullException(nameof(displayName));
    }

    public bool Equals(ProjectRef? other) => other is not null && string.Equals(Id, other.Id, StringComparison.Ordinal);
    public override bool Equals(object? obj) => Equals(obj as ProjectRef);
    public override int GetHashCode() => StringComparer.Ordinal.GetHashCode(Id);
}
