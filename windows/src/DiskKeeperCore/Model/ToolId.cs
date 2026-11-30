using System.Text.Json;
using System.Text.Json.Serialization;

namespace DiskKeeperCore.Model;

/// <summary>
/// Identifier of a tool (open set, string-backed). Encoded as a bare JSON string.
/// Port of the Swift <c>ToolID</c>.
/// </summary>
[JsonConverter(typeof(ToolIdJsonConverter))]
public readonly struct ToolId : IEquatable<ToolId>, IComparable<ToolId>
{
    public string RawValue { get; }

    /// <summary>Non-validating (open set). Use <see cref="IsValid"/> to check a raw string.</summary>
    public ToolId(string rawValue) => RawValue = rawValue ?? throw new ArgumentNullException(nameof(rawValue));

    public override string ToString() => RawValue;

    public bool Equals(ToolId other) => string.Equals(RawValue, other.RawValue, StringComparison.Ordinal);
    public override bool Equals(object? obj) => obj is ToolId other && Equals(other);
    public override int GetHashCode() => RawValue is null ? 0 : StringComparer.Ordinal.GetHashCode(RawValue);
    public int CompareTo(ToolId other) => string.CompareOrdinal(RawValue, other.RawValue);

    public static bool operator ==(ToolId l, ToolId r) => l.Equals(r);
    public static bool operator !=(ToolId l, ToolId r) => !l.Equals(r);

    /// <summary><c>^[a-z0-9]+(-[a-z0-9]+)*$</c>, max 64 bytes.</summary>
    public static bool IsValid(string raw)
    {
        if (string.IsNullOrEmpty(raw) || global::System.Text.Encoding.UTF8.GetByteCount(raw) > 64)
            return false;
        var parts = raw.Split('-');
        foreach (var part in parts)
        {
            if (part.Length == 0) return false;
            foreach (var c in part)
            {
                var ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
                if (!ok) return false;
            }
        }
        return true;
    }

    public static readonly ToolId ClaudeCode = new("claude-code");
    public static readonly ToolId ClaudeDesktop = new("claude-desktop");
    public static readonly ToolId Cursor = new("cursor");
    public static readonly ToolId Codex = new("codex");
    public static readonly ToolId Gemini = new("gemini");
    public static readonly ToolId Kiro = new("kiro");
    public static readonly ToolId Windsurf = new("windsurf");
    public static readonly ToolId Copilot = new("copilot");
    public static readonly ToolId Aider = new("aider");
    public static readonly ToolId ContinueDev = new("continue");
    public static readonly ToolId Orca = new("orca");
    public static readonly ToolId Ollama = new("ollama");
    public static readonly ToolId HuggingFace = new("huggingface");
    public static readonly ToolId LmStudio = new("lmstudio");
    public static readonly ToolId Docker = new("docker");
    public static readonly ToolId Git = new("git");
    public static readonly ToolId System = new("system");
    public static readonly ToolId Files = new("files");
    public static readonly ToolId Apps = new("apps");

    public static readonly IReadOnlyList<ToolId> WellKnown = new[]
    {
        ClaudeCode, ClaudeDesktop, Cursor, Codex, Gemini, Kiro, Windsurf,
        Copilot, Aider, ContinueDev, Orca, Ollama, HuggingFace, LmStudio,
        Docker, Git, System, Files, Apps,
    };

    /// <summary>Built-in English name for well-known ids; null otherwise.</summary>
    public string? KnownDisplayName => RawValue switch
    {
        "claude-code" => "Claude Code",
        "claude-desktop" => "Claude Desktop",
        "cursor" => "Cursor",
        "codex" => "Codex",
        "gemini" => "Gemini",
        "kiro" => "Kiro",
        "windsurf" => "Windsurf",
        "copilot" => "GitHub Copilot",
        "aider" => "Aider",
        "continue" => "Continue",
        "orca" => "Orca",
        "ollama" => "Ollama",
        "huggingface" => "Hugging Face",
        "lmstudio" => "LM Studio",
        "docker" => "Docker",
        "git" => "Git",
        "system" => "System",
        "build-caches" => "Build caches",
        "files" => "Your files",
        "apps" => "Applications",
        _ => null,
    };
}

/// <summary>Reads/writes <see cref="ToolId"/> as a bare string; rejects ids that fail <see cref="ToolId.IsValid"/>.</summary>
public sealed class ToolIdJsonConverter : JsonConverter<ToolId>
{
    public override ToolId Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var raw = reader.GetString() ?? throw new JsonException("Tool id must be a string");
        if (!ToolId.IsValid(raw))
            throw new JsonException($"Invalid tool id: {raw}");
        return new ToolId(raw);
    }

    public override void Write(Utf8JsonWriter writer, ToolId value, JsonSerializerOptions options)
        => writer.WriteStringValue(value.RawValue);
}
