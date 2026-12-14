using DiskKeeperCore.FS;
using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Lists what Docker Desktop (WSL2) is using, read-only. It stats the WSL data disk(s) under
/// <c>%LOCALAPPDATA%\Docker</c> for their size and, when the <c>docker</c> CLI and engine pipe are present,
/// reads <c>docker system df -v</c> to list reclaimable images, volumes and build cache. It never starts,
/// stops, compacts, opens or deletes anything: every item is report-only (<see cref="CleanupMethod.None"/>)
/// in this round. The CLI objects have no file behind them, so they are virtual items
/// (<see cref="VirtualItemPath"/>) in the <c>docker</c> namespace. Port of the macOS <c>DockerScanner</c>,
/// narrowed to Docker Desktop / WSL2; OrbStack and Colima are macOS-only and not detected.
/// </summary>
public sealed class DockerScanner : IScanner
{
    public string Id => "docker";
    public string? VirtualNamespace => "docker";

    private const string Namespace = "docker";
    private static readonly string[] DfArguments = { "system", "df", "-v", "--format", "{{json .}}" };

    private readonly Func<ScanContext, DockerWindowsLayout> _layout;
    private readonly IProcessRunner _runner;
    private readonly IFileProbe _probe;
    private readonly TimeSpan _commandTimeout;

    public DockerScanner(
        Func<ScanContext, DockerWindowsLayout>? layout = null,
        IProcessRunner? runner = null,
        IFileProbe? probe = null,
        TimeSpan? commandTimeout = null)
    {
        _layout = layout ?? DockerWindowsLayout.Detect;
        _runner = runner ?? DefaultProcessRunner.Instance;
        _probe = probe ?? WindowsFileProbe.Default;
        _commandTimeout = commandTimeout ?? TimeSpan.FromSeconds(30);
    }

    public async Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
    {
        var layout = _layout(context);
        int found = 0;
        long bytes = 0;

        async Task Emit(ScanItem item, long size)
        {
            found++;
            bytes += size;
            await sink.ItemAsync(item, ct);
        }

        // 1. The WSL data disk(s): real files, report-only. Removing Docker objects frees space inside the
        //    disk; the .vhdx shrinks only when Docker compacts it, which this app never does.
        foreach (var raw in layout.DiskImageCandidates)
        {
            ct.ThrowIfCancellationRequested();
            long size = DiskImageSize(raw);
            if (size < 0) continue; // vanished or unreadable
            string path = WindowsPath.Lexical(raw);
            if (!context.Guard.Check(path).IsAllowed) continue;
            await Emit(DiskImageItem(path, size), size);
        }

        // 2. Images / volumes / build cache via the CLI, only when the engine is actually reachable. A
        //    missing pipe launches no process, matching the macOS invariant.
        if (layout.CliExecutable is string cli && layout.EnginePipeAvailable)
        {
            ProcessResult result;
            try
            {
                result = _runner.Run(cli, DfArguments, workingDirectory: null, extraEnvironment: null, _commandTimeout, ct);
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception)
            {
                await sink.WarningAsync(ReadFailure(), ct);
                await sink.ProgressAsync(new ScannerProgress(found, found, bytes), ct);
                return;
            }

            var usage = result.Succeeded ? DockerDiskUsage.Parse(result.Stdout) : null;
            if (usage is null)
            {
                await sink.WarningAsync(result.TimedOut ? Timeout() : ReadFailure(), ct);
            }
            else
            {
                foreach (var item in BuildCliItems(usage, context.Now))
                {
                    ct.ThrowIfCancellationRequested();
                    await Emit(item, item.SizeAllocated);
                }
            }
        }

        await sink.ProgressAsync(new ScannerProgress(found, found, bytes), ct);
    }

    // MARK: disk image

    private long DiskImageSize(string raw)
    {
        try
        {
            if (!File.Exists(raw)) return -1;
            long logical = new FileInfo(raw).Length;
            return _probe.AllocatedSize(raw) ?? logical;
        }
        catch { return -1; }
    }

    internal const string DiskTitleVi = "Ổ dữ liệu Docker Desktop";
    internal const string BuildCacheTitleVi = "Cache build Docker";

    private static Dictionary<string, string> Vi(string text) => new() { ["vi"] = text };

    private static ScanItem DiskImageItem(string path, long size)
        => ScanItem.Create(
            path: path,
            displayName: "Docker Desktop data disk",
            tool: ToolId.Docker,
            category: ItemCategory.Docker,
            sizeAllocated: size,
            sizeLogical: size,
            fileCount: 1,
            lastModified: SafeLastWrite(path),
            tier: RiskTier.Keep,
            explanation: "Docker keeps all images, containers and volumes in this virtual disk. Removing Docker "
                + "objects frees space inside it; the file on disk shrinks only when Docker compacts it. AI Disk "
                + "Keeper never opens, compacts or deletes it.",
            ruleId: "docker.disk",
            cleanup: CleanupMethod.None,
            flags: new[] { ItemFlag.SharedStorage },
            localizedExplanation: Vi("Docker lưu toàn bộ image, container và volume trong ổ đĩa ảo này. Xóa các đối tượng "
                + "Docker sẽ giải phóng dung lượng bên trong nó; tệp trên đĩa chỉ nhỏ lại khi Docker thu gọn. AI Disk "
                + "Keeper không bao giờ mở, thu gọn hay xóa tệp này."),
            localizedTitle: Vi(DiskTitleVi));

    // MARK: CLI objects (virtual, report-only)

    private static IEnumerable<ScanItem> BuildCliItems(DockerDiskUsage usage, DateTimeOffset now)
    {
        foreach (var image in usage.Images)
        {
            if (!IsUnused(image.Get("Containers"))) continue;   // in use by a container: never offered
            long size = DockerSize.ParseBytes(image.Get("Size")) ?? 0;
            if (size <= 0) continue;
            string id = ShortId(image.Get("ID"));
            bool dangling = IsNone(image.Get("Repository")) && IsNone(image.Get("Tag"));
            string name = dangling ? $"<none> ({id})" : $"{image.Get("Repository")}:{image.Get("Tag")}";
            yield return Virtual("image", id.Length == 0 ? name : id, name, size, RiskTier.Review, "docker.image",
                dangling ? $"Dangling Docker image {name}; nothing uses it."
                         : $"Unused Docker image {name}; no container uses it.",
                explanationVi: dangling ? $"Image Docker {name} không có tên; không có gì dùng đến."
                                        : $"Image Docker {name} không được dùng; không container nào dùng nó.");
        }

        foreach (var volume in usage.Volumes)
        {
            if (!IsUnused(volume.Get("Links"))) continue;       // a container links it: never offered
            long size = DockerSize.ParseBytes(volume.Get("Size")) ?? 0;
            string vname = volume.Get("Name");
            if (vname.Length == 0) continue;
            bool anonymous = IsAnonymousVolume(vname);
            // Named volumes hold data the user created on purpose: report only, Keep. Anonymous ones: Review.
            yield return Virtual("volume", vname, DisplayVolume(vname, anonymous), size,
                anonymous ? RiskTier.Review : RiskTier.Keep, "docker.volume",
                anonymous ? $"Unused anonymous Docker volume ({ShortId(vname)})."
                          : $"Unused Docker volume {vname}. It may hold data you created.",
                explanationVi: anonymous ? $"Volume Docker ẩn danh ({ShortId(vname)}) không được dùng."
                                         : $"Volume Docker {vname} không được dùng. Có thể chứa dữ liệu bạn đã tạo.",
                titleVi: anonymous ? $"Volume ẩn danh ({ShortId(vname)})" : null);
        }

        long reclaimable = 0;
        foreach (var entry in usage.BuildCache)
            if (!IsInUse(entry.Get("InUse")))
                reclaimable += DockerSize.ParseBytes(entry.Get("Size")) ?? 0;
        if (reclaimable > 0)
            yield return Virtual("buildcache", "all", "Docker build cache", reclaimable, RiskTier.Review,
                "docker.buildcache", "Reclaimable Docker build cache.",
                explanationVi: "Cache build Docker có thể thu hồi.", titleVi: BuildCacheTitleVi);
    }

    private static ScanItem Virtual(string kind, string objectId, string displayName, long size, RiskTier tier,
                                    string ruleId, string explanation, string explanationVi, string? titleVi = null)
    {
        string path = VirtualItemPath.Make(Namespace, kind, objectId);
        return ScanItem.Create(
            path: path,
            displayName: displayName,
            tool: ToolId.Docker,
            category: ItemCategory.Docker,
            sizeAllocated: size,
            sizeLogical: size,
            fileCount: 1,
            lastModified: null,
            tier: tier,
            explanation: explanation,
            ruleId: ruleId,
            cleanup: CleanupMethod.None,
            localizedExplanation: Vi(explanationVi),
            localizedTitle: titleVi is null ? null : Vi(titleVi));
    }

    // MARK: helpers

    private static bool IsUnused(string containersOrLinks)
    {
        var s = containersOrLinks.Trim();
        return s.Length == 0 || s == "0" || s == "N/A";
    }

    private static bool IsInUse(string inUse) => string.Equals(inUse.Trim(), "true", StringComparison.OrdinalIgnoreCase);

    private static bool IsNone(string value) => string.Equals(value.Trim(), "<none>", StringComparison.Ordinal);

    private static bool IsAnonymousVolume(string name)
    {
        if (name.Length != 64) return false;
        foreach (var c in name)
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        return true;
    }

    private static string DisplayVolume(string name, bool anonymous)
        => anonymous ? $"anonymous volume ({ShortId(name)})" : name;

    private static string ShortId(string id)
    {
        var s = id.Trim();
        int colon = s.IndexOf(':');
        if (colon >= 0 && colon + 1 < s.Length) s = s.Substring(colon + 1); // drop a "sha256:" prefix
        return s.Length <= 12 ? s : s.Substring(0, 12);
    }

    private static DateTimeOffset? SafeLastWrite(string path)
    {
        try { return new DateTimeOffset(File.GetLastWriteTimeUtc(path), TimeSpan.Zero); }
        catch { return null; }
    }

    private static ScanWarning ReadFailure()
        => new(ScanWarning.Kind.ScannerFailed, "Couldn't read Docker images and volumes.");

    private static ScanWarning Timeout()
        => new(ScanWarning.Kind.Timeout, "Docker didn't respond in time.");
}
