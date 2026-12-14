using System.Text.Json;
using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Lists locally cached model weights from Ollama, the Hugging Face hub cache and LM Studio, one item per
/// model. Read-only: it lists directories, reads Ollama manifest JSON (metadata only, never a blob) and
/// sizes the Hugging Face / LM Studio model folders. Model weights are personal, expensive to re-download
/// and never auto-selectable, so every item is tier <see cref="RiskTier.Review"/> and category
/// <see cref="ItemCategory.ModelWeights"/> (which <see cref="ItemCategoryExtensions.IsNeverBulkSelectable"/>
/// marks never-bulk). v3 attaches no cleanup path (<see cref="CleanupMethod.None"/>). Port of the macOS
/// Ollama / Hugging Face / LM Studio scanners, Windows paths.
/// Ollama sizes are summed from each manifest's layer sizes; a blob shared by several models is shown in full
/// on every row but counted once in totals (<see cref="ScanItem.CountedBytes"/>, on the first model by name).
/// </summary>
public sealed class ModelWeightsScanner : IScanner
{
    public string Id => "models";

    public Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
        => RunAsync(context, sink, ct);

    private static async Task RunAsync(ScanContext context, IScanSink sink, CancellationToken ct)
    {
        int found = 0;
        long bytes = 0;

        async Task Emit(ScanItem item, long size)
        {
            found++;
            bytes += size;
            await sink.ItemAsync(item, ct);
        }

        await ScanOllama(context, ct, Emit);
        await ScanHuggingFace(context, ct, Emit);
        await ScanLmStudio(context, ct, Emit);

        await sink.ProgressAsync(
            new ScannerProgress(CandidatesFound: found, CandidatesSized: found, BytesFound: bytes), ct);
    }

    // MARK: Ollama

    private static async Task ScanOllama(ScanContext context, CancellationToken ct, Func<ScanItem, long, Task> emit)
    {
        string modelsDir = Variable(context, "OLLAMA_MODELS")
            ?? Path.Combine(context.Environment.UserProfile, ".ollama", "models");
        string manifests = Path.Combine(modelsDir, "manifests");
        if (!Directory.Exists(manifests)) return;

        var models = new List<(string Path, string File, string Name, IReadOnlyList<(string Key, long Size)> Blobs)>();
        foreach (var manifest in SafeEnumerateFiles(manifests))
        {
            ct.ThrowIfCancellationRequested();
            string path = WindowsPath.Lexical(manifest);
            if (!context.Guard.Check(path).IsAllowed) continue;
            models.Add((path, manifest, OllamaModelName(manifests, manifest), OllamaBlobs(manifest)));
        }

        // Count each blob once, on the first model by sorted name (ordinal, so the choice is stable).
        var blobUsers = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var m in models)
            foreach (var key in m.Blobs.Select(b => b.Key).Distinct(StringComparer.Ordinal))
                blobUsers[key] = blobUsers.GetValueOrDefault(key) + 1;

        var counted = new HashSet<string>(StringComparer.Ordinal);
        foreach (var m in models.OrderBy(m => m.Name, StringComparer.Ordinal).ThenBy(m => m.Path, StringComparer.Ordinal))
        {
            long size = 0, countedBytes = 0;
            bool shared = false;
            var seenHere = new HashSet<string>(StringComparer.Ordinal);
            foreach (var (key, blobSize) in m.Blobs)
            {
                size += blobSize;
                if (!seenHere.Add(key)) { continue; } // a repeated digest inside one manifest is the same blob
                if (blobUsers[key] > 1) shared = true;
                if (counted.Add(key)) countedBytes += blobSize;
            }
            // A blob repeated inside one manifest still shows in the row's full size but counts once.
            var item = ScanItem.Create(
                path: m.Path,
                displayName: m.Name,
                tool: ToolId.Ollama,
                category: ItemCategory.ModelWeights,
                sizeAllocated: size,
                sizeLogical: size,
                fileCount: 1,
                lastModified: SafeLastWrite(m.File),
                tier: RiskTier.Review,
                explanation: $"Ollama model {m.Name}. Re-downloading needs network and time.",
                ruleId: "model.ollama",
                cleanup: CleanupMethod.None,
                flags: shared ? new[] { ItemFlag.SharedStorage } : null,
                countedBytes: countedBytes);
            await emit(item, countedBytes);
        }
    }

    /// <summary>The manifest's config + layers as (digest-or-unique key, size). Unparseable = empty.</summary>
    internal static IReadOnlyList<(string Key, long Size)> OllamaBlobs(string manifestFile)
    {
        var result = new List<(string, long)>();
        try
        {
            using var doc = JsonDocument.Parse(File.ReadAllText(manifestFile));
            var root = doc.RootElement;
            int n = 0;
            void Add(JsonElement el)
            {
                if (!el.TryGetProperty("size", out var sz) || !sz.TryGetInt64(out long bytes) || bytes < 0) { n++; return; }
                string key = el.TryGetProperty("digest", out var d) && d.ValueKind == JsonValueKind.String
                    && !string.IsNullOrEmpty(d.GetString())
                    ? d.GetString()!
                    : $"{manifestFile}#{n}"; // no digest: never shared
                n++;
                result.Add((key, bytes));
            }
            if (root.TryGetProperty("config", out var config) && config.ValueKind == JsonValueKind.Object) Add(config);
            if (root.TryGetProperty("layers", out var layers) && layers.ValueKind == JsonValueKind.Array)
                foreach (var layer in layers.EnumerateArray())
                    if (layer.ValueKind == JsonValueKind.Object) Add(layer);
        }
        catch { return Array.Empty<(string, long)>(); }
        return result;
    }

    private static string OllamaModelName(string manifestsRoot, string manifestFile)
    {
        // Layout: manifests/<registry>/<namespace>/<repo>/<tag>
        string rel = Path.GetRelativePath(manifestsRoot, manifestFile);
        var parts = rel.Split(new[] { '\\', '/' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 2) return rel;
        string tag = parts[^1];
        string repo = parts[^2];
        string ns = parts.Length >= 3 ? parts[^3] : "";
        string prefix = ns.Length == 0 || ns.Equals("library", StringComparison.OrdinalIgnoreCase) ? "" : ns + "/";
        return $"{prefix}{repo}:{tag}";
    }

    // MARK: Hugging Face

    private static async Task ScanHuggingFace(ScanContext context, CancellationToken ct, Func<ScanItem, long, Task> emit)
    {
        string hub = Variable(context, "HF_HUB_CACHE")
            ?? Path.Combine(
                Variable(context, "HF_HOME") ?? Path.Combine(context.Environment.UserProfile, ".cache", "huggingface"),
                "hub");
        if (!Directory.Exists(hub)) return;

        foreach (var dir in SafeEnumerateDirectories(hub))
        {
            ct.ThrowIfCancellationRequested();
            string folder = Path.GetFileName(dir);
            if (!folder.StartsWith("models--", StringComparison.Ordinal)) continue;
            if (IsReparsePoint(dir)) continue;

            string path = WindowsPath.Lexical(dir);
            if (!context.Guard.Check(path).IsAllowed) continue;

            SizeReport report;
            try { report = context.Sizer.Size(path, ct); }
            catch (FileSizerException) { continue; }

            string name = folder.Substring("models--".Length).Replace("--", "/");
            var item = ScanItem.Create(
                path: path,
                displayName: name,
                tool: ToolId.HuggingFace,
                category: ItemCategory.ModelWeights,
                sizeAllocated: report.AllocatedBytes,
                sizeLogical: report.LogicalBytes,
                fileCount: report.FileCount,
                lastModified: report.NewestModification,
                tier: RiskTier.Review,
                explanation: $"Hugging Face model {name}. Re-downloading needs network and time.",
                ruleId: "model.huggingface",
                cleanup: CleanupMethod.None,
                flags: report.Flags);
            await emit(item, report.AllocatedBytes);
        }
    }

    // MARK: LM Studio

    private static async Task ScanLmStudio(ScanContext context, CancellationToken ct, Func<ScanItem, long, Task> emit)
    {
        string modelsDir = Path.Combine(context.Environment.UserProfile, ".lmstudio", "models");
        if (!Directory.Exists(modelsDir)) return;

        // Layout: models/<publisher>/<repo>/<file>.gguf — one item per <publisher>/<repo>.
        foreach (var publisher in SafeEnumerateDirectories(modelsDir))
        {
            if (IsReparsePoint(publisher)) continue;
            foreach (var repo in SafeEnumerateDirectories(publisher))
            {
                ct.ThrowIfCancellationRequested();
                if (IsReparsePoint(repo)) continue;

                string path = WindowsPath.Lexical(repo);
                if (!context.Guard.Check(path).IsAllowed) continue;

                SizeReport report;
                try { report = context.Sizer.Size(path, ct); }
                catch (FileSizerException) { continue; }

                string name = $"{Path.GetFileName(publisher)}/{Path.GetFileName(repo)}";
                var item = ScanItem.Create(
                    path: path,
                    displayName: name,
                    tool: ToolId.LmStudio,
                    category: ItemCategory.ModelWeights,
                    sizeAllocated: report.AllocatedBytes,
                    sizeLogical: report.LogicalBytes,
                    fileCount: report.FileCount,
                    lastModified: report.NewestModification,
                    tier: RiskTier.Review,
                    explanation: $"LM Studio model {name}. Re-downloading needs network and time.",
                    ruleId: "model.lmstudio",
                    cleanup: CleanupMethod.None,
                    flags: report.Flags);
                await emit(item, report.AllocatedBytes);
            }
        }
    }

    // MARK: helpers

    private static string? Variable(ScanContext context, string name)
    {
        foreach (var (k, v) in context.Environment.Variables)
            if (string.Equals(k, name, StringComparison.OrdinalIgnoreCase) && !string.IsNullOrEmpty(v))
                return v;
        return null;
    }

    private static IReadOnlyList<string> SafeEnumerateFiles(string dir)
    {
        var options = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, AttributesToSkip = 0 };
        try { return Directory.EnumerateFiles(dir, "*", options).ToList(); }
        catch { return Array.Empty<string>(); }
    }

    private static IReadOnlyList<string> SafeEnumerateDirectories(string dir)
    {
        var options = new EnumerationOptions { IgnoreInaccessible = true, AttributesToSkip = 0 };
        try { return Directory.EnumerateDirectories(dir, "*", options).ToList(); }
        catch { return Array.Empty<string>(); }
    }

    private static bool IsReparsePoint(string dir)
    {
        try { return (File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0; }
        catch { return false; }
    }

    private static DateTimeOffset? SafeLastWrite(string path)
    {
        try { return new DateTimeOffset(File.GetLastWriteTimeUtc(path), TimeSpan.Zero); }
        catch { return null; }
    }
}
