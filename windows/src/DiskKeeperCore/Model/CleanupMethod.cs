using System.Text.Json;
using System.Text.Json.Serialization;

namespace DiskKeeperCore.Model;

public enum CleanupKind
{
    /// <summary>Move to the Recycle Bin (default).</summary>
    Trash,
    /// <summary>Trash the worktree dir, then prune in <see cref="CleanupMethod.MainRepoPath"/>.</summary>
    TrashWorktree,
    /// <summary>Run the tool's own CLI. Executable resolution happens at cleanup time, not here.</summary>
    ToolCommand,
    /// <summary>Report only; never cleanable.</summary>
    None,
}

/// <summary>
/// How an item is cleaned. Encoded with a <c>kind</c> discriminator, matching the Swift <c>CleanupMethod</c>.
/// Windows drops the macOS <c>trashApplication</c> case (no app bundle; v1 never runs an uninstaller).
/// </summary>
[JsonConverter(typeof(CleanupMethodJsonConverter))]
public sealed class CleanupMethod : IEquatable<CleanupMethod>
{
    public CleanupKind Kind { get; }
    /// <summary>Set only for <see cref="CleanupKind.TrashWorktree"/>.</summary>
    public string? MainRepoPath { get; }
    /// <summary>Set only for <see cref="CleanupKind.ToolCommand"/>.</summary>
    public string? Command { get; }
    /// <summary>Set only for <see cref="CleanupKind.ToolCommand"/>.</summary>
    public IReadOnlyList<string>? Arguments { get; }

    private CleanupMethod(CleanupKind kind, string? mainRepoPath, string? command, IReadOnlyList<string>? arguments)
    {
        Kind = kind;
        MainRepoPath = mainRepoPath;
        Command = command;
        Arguments = arguments;
    }

    public static readonly CleanupMethod Trash = new(CleanupKind.Trash, null, null, null);
    public static readonly CleanupMethod None = new(CleanupKind.None, null, null, null);

    public static CleanupMethod TrashWorktree(string mainRepoPath)
        => new(CleanupKind.TrashWorktree, mainRepoPath, null, null);

    public static CleanupMethod ToolCommand(string command, IReadOnlyList<string> arguments)
        => new(CleanupKind.ToolCommand, null, command, arguments);

    /// <summary>What a virtual item may declare.</summary>
    public bool IsToolCommandOrNone => Kind is CleanupKind.ToolCommand or CleanupKind.None;

    public bool IsActionable => Kind != CleanupKind.None;

    public bool Equals(CleanupMethod? other)
    {
        if (other is null) return false;
        if (Kind != other.Kind) return false;
        if (!string.Equals(MainRepoPath, other.MainRepoPath, StringComparison.Ordinal)) return false;
        if (!string.Equals(Command, other.Command, StringComparison.Ordinal)) return false;
        if (Arguments is null != (other.Arguments is null)) return false;
        if (Arguments is not null && other.Arguments is not null && !Arguments.SequenceEqual(other.Arguments))
            return false;
        return true;
    }

    public override bool Equals(object? obj) => Equals(obj as CleanupMethod);

    public override int GetHashCode()
    {
        var hc = new HashCode();
        hc.Add(Kind);
        hc.Add(MainRepoPath, StringComparer.Ordinal);
        hc.Add(Command, StringComparer.Ordinal);
        if (Arguments is not null)
            foreach (var a in Arguments) hc.Add(a, StringComparer.Ordinal);
        return hc.ToHashCode();
    }
}

public sealed class CleanupMethodJsonConverter : JsonConverter<CleanupMethod>
{
    public override CleanupMethod Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var root = doc.RootElement;
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("kind", out var kindProp))
            throw new JsonException("CleanupMethod requires a \"kind\" field");
        var kind = kindProp.GetString();
        switch (kind)
        {
            case "trash":
                return CleanupMethod.Trash;
            case "none":
                return CleanupMethod.None;
            case "trashWorktree":
                return CleanupMethod.TrashWorktree(RequireString(root, "mainRepoPath"));
            case "toolCommand":
                var args = new List<string>();
                if (root.TryGetProperty("arguments", out var argsProp) && argsProp.ValueKind == JsonValueKind.Array)
                    foreach (var a in argsProp.EnumerateArray())
                        args.Add(a.GetString() ?? throw new JsonException("argument must be a string"));
                return CleanupMethod.ToolCommand(RequireString(root, "command"), args);
            default:
                throw new JsonException($"Unknown cleanup kind: {kind}");
        }
    }

    private static string RequireString(JsonElement obj, string name)
    {
        if (!obj.TryGetProperty(name, out var prop) || prop.ValueKind != JsonValueKind.String)
            throw new JsonException($"CleanupMethod \"{name}\" is required");
        return prop.GetString()!;
    }

    public override void Write(Utf8JsonWriter writer, CleanupMethod value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        switch (value.Kind)
        {
            case CleanupKind.Trash:
                writer.WriteString("kind", "trash");
                break;
            case CleanupKind.None:
                writer.WriteString("kind", "none");
                break;
            case CleanupKind.TrashWorktree:
                writer.WriteString("kind", "trashWorktree");
                writer.WriteString("mainRepoPath", value.MainRepoPath);
                break;
            case CleanupKind.ToolCommand:
                writer.WriteString("kind", "toolCommand");
                writer.WriteString("command", value.Command);
                writer.WritePropertyName("arguments");
                writer.WriteStartArray();
                if (value.Arguments is not null)
                    foreach (var a in value.Arguments) writer.WriteStringValue(a);
                writer.WriteEndArray();
                break;
        }
        writer.WriteEndObject();
    }
}
