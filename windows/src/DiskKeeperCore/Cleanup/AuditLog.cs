using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Cleanup;

/// <summary>
/// One line of <c>audit.jsonl</c>: everything needed to see what the engine did to one item. Fields follow
/// the macOS audit record, trimmed to the Windows v5b Trash-only engine. The task's required fields are all
/// present: <see cref="Timestamp"/>, <see cref="Path"/>, <see cref="Bytes"/>, <see cref="Method"/> (always
/// <c>recycleBin</c>), <see cref="RecycledPath"/> (where in the Recycle Bin), <see cref="RuleId"/> and
/// <see cref="Result"/>.
/// </summary>
public sealed class AuditRecord
{
    [JsonPropertyName("schemaVersion")] public int SchemaVersion { get; set; } = 1;
    [JsonPropertyName("timestamp")] public DateTimeOffset Timestamp { get; set; }
    [JsonPropertyName("runID")] public Guid RunId { get; set; }
    [JsonPropertyName("itemID")] public string ItemId { get; set; } = string.Empty;
    [JsonPropertyName("path")] public string Path { get; set; } = string.Empty;
    [JsonPropertyName("bytes")] public long Bytes { get; set; }
    [JsonPropertyName("action")] public CleanupAction Action { get; set; }
    /// <summary>How the item was removed. Always <c>recycleBin</c> in v5b.</summary>
    [JsonPropertyName("method")] public string Method { get; set; } = "recycleBin";
    /// <summary><c>trashed</c> | <c>skipped</c> | <c>failed</c>.</summary>
    [JsonPropertyName("result")] public string Result { get; set; } = string.Empty;
    /// <summary>Where the item landed in the Recycle Bin, when the shell reported it.</summary>
    [JsonPropertyName("recycledPath")] public string? RecycledPath { get; set; }
    [JsonPropertyName("ruleID")] public string RuleId { get; set; } = string.Empty;
    [JsonPropertyName("tool")] public ToolId Tool { get; set; }
    /// <summary>Blocker codes for a skipped item.</summary>
    [JsonPropertyName("reasons")] public IReadOnlyList<string> Reasons { get; set; } = Array.Empty<string>();
    [JsonPropertyName("error")] public string? Error { get; set; }
}

public enum AuditLogErrorKind
{
    NotOpen,
    UnsafePath,
    Io,
}

public sealed class AuditLogException : Exception
{
    public AuditLogErrorKind Kind { get; }
    public AuditLogException(AuditLogErrorKind kind, string message, Exception? inner = null) : base(message, inner) => Kind = kind;
}

/// <summary>
/// Append-only JSON Lines audit log. One record per line, flushed to disk after each append. Open/close are
/// reference-counted so one run cannot close the file under another. Port of the macOS <c>AuditLog</c>; the
/// default location is <c>%LOCALAPPDATA%\AIDiskKeeper\audit.jsonl</c>.
/// shortcut: the file is opened in append mode but not with an explicit O_NOFOLLOW equivalent; a pre-seeded
/// symlink at the audit path is not caught here. The directory is created 0700-equivalent (user-only) on
/// Windows via its default ACL, and the whole AIDiskKeeper folder is in the protected-path denylist. Harden
/// with a reparse-point check before open if the audit dir can be attacker-controlled.
/// </summary>
public sealed class AuditLog
{
    private readonly string _filePath;
    private readonly object _lock = new();
    private FileStream? _stream;
    private int _openCount;

    public AuditLog(string filePath) => _filePath = filePath;

    public string FilePath => _filePath;

    /// <summary><c>%LOCALAPPDATA%\AIDiskKeeper\audit.jsonl</c>.</summary>
    public static string DefaultPath(WindowsEnvironment env) =>
        WindowsPath.Lexical(env.LocalAppData + @"\AIDiskKeeper\audit.jsonl");

    /// <summary>Opens the log (ref-counted), creating the directory if needed. Throws before any write if it cannot.</summary>
    public void Open()
    {
        lock (_lock)
        {
            if (_stream is not null) { _openCount++; return; }
            string? parent = System.IO.Path.GetDirectoryName(_filePath);
            if (string.IsNullOrEmpty(parent)) throw new AuditLogException(AuditLogErrorKind.UnsafePath, $"no parent dir: {_filePath}");
            try
            {
                Directory.CreateDirectory(parent);
                if (File.Exists(parent) || (Directory.Exists(_filePath)))
                    throw new AuditLogException(AuditLogErrorKind.UnsafePath, $"audit path is not a regular file: {_filePath}");
                _stream = new FileStream(_filePath, FileMode.Append, FileAccess.Write, FileShare.Read);
                _openCount = 1;
            }
            catch (AuditLogException) { throw; }
            catch (Exception ex)
            {
                throw new AuditLogException(AuditLogErrorKind.Io, $"could not open {_filePath}: {ex.Message}", ex);
            }
        }
    }

    public void Append(AuditRecord record)
    {
        lock (_lock)
        {
            if (_stream is null) throw new AuditLogException(AuditLogErrorKind.NotOpen, "audit log is not open");
            try
            {
                byte[] line = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(record, DiskKeeperJson.Options) + "\n");
                _stream.Write(line, 0, line.Length);
                _stream.Flush(flushToDisk: true);
            }
            catch (Exception ex)
            {
                throw new AuditLogException(AuditLogErrorKind.Io, $"could not append to {_filePath}: {ex.Message}", ex);
            }
        }
    }

    public void Close()
    {
        lock (_lock)
        {
            if (_stream is null) return;
            _openCount = Math.Max(0, _openCount - 1);
            if (_openCount > 0) return;
            _stream.Dispose();
            _stream = null;
        }
    }

    /// <summary>Reads all records, skipping malformed lines.</summary>
    public static IReadOnlyList<AuditRecord> Read(string filePath)
    {
        var result = new List<AuditRecord>();
        foreach (var line in File.ReadAllLines(filePath))
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            try
            {
                var rec = JsonSerializer.Deserialize<AuditRecord>(line, DiskKeeperJson.Options);
                if (rec is not null) result.Add(rec);
            }
            catch (JsonException) { /* skip malformed */ }
        }
        return result;
    }
}
