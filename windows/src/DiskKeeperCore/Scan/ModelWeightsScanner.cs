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
/// shortcut: Ollama sizes are summed from each manifest's layer sizes, so blobs shared between models are
/// counted under every model that references them; refine with blob dedup when the reclaimable-space work lands.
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

        foreach (var manifest in SafeEnumerateFiles(manifests))
        {
            ct.ThrowIfCancellationRequested();
            string path = WindowsPath.Lexical(manifest);
            if (!context.Guard.Check(path).IsAllowed) continue;

            long size = OllamaManifestSize(manifest);
            string name = OllamaModelName(manifests, manifest);
            var item = ScanItem.Create(
                path: path,
                displayName: name,
                tool: ToolId.Ollama,
                category: ItemCategory.ModelWeights,
                sizeAllocated: size,
                sizeLogical: size,
                fileCount: 1,
                lastModified: SafeLastWrite(manifest),
                tier: RiskTier.Review,
                explanation: $"Ollama model {name}. Re-downloading needs network and time.",
                ruleId: "model.ollama",
                cleanup: CleanupMethod.None);
            await emit(item, size);
        }
    }

    private static long OllamaManifestSize(string manifestFile)
    {
        try
        {
            using var doc = JsonDocument.Parse(File.ReadAllText(manifestFile));
            long total = 0;
            var root = doc.RootElement;
            if (root.TryGetProperty("config", out var config) && config.TryGetProperty("size", out var cs) && cs.TryGetInt64(out long c))
                total += c;
            if (root.TryGetProperty("layers", out var layers) && layers.ValueKind == JsonValueKind.Array)
                foreach (var layer in layers.EnumerateArray())
                    if (layer.TryGetProperty("size", out var ls) && ls.TryGetInt64(out long l)) total += l;
            return total;
        }
        catch { return 0; }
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
