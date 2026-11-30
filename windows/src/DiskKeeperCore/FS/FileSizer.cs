using DiskKeeperCore.Model;

namespace DiskKeeperCore.FS;

/// <summary>Why a sizing call failed at the root. Errors BELOW the root never throw: they mark the report incomplete.</summary>
public enum FileSizerErrorKind
{
    /// <summary>The root does not exist (vanished, or the tool is not installed).</summary>
    RootNotFound,
    /// <summary>The root exists but could not be read (permission / IO).</summary>
    RootInaccessible,
}

public sealed class FileSizerException : Exception
{
    public FileSizerErrorKind Kind { get; }
    public string Path { get; }

    public FileSizerException(FileSizerErrorKind kind, string path, Exception? inner = null)
        : base($"{kind}: {path}", inner)
    {
        Kind = kind;
        Path = path;
    }
}

/// <summary>
/// Sizes a path on Windows read-only: never follows reparse points (symlink / junction / mount point),
/// never reads file content, never materializes a cloud placeholder, and deduplicates hardlinks within one
/// call. Port of the macOS <c>FileSizer</c> semantics, adapted to Win32.
///
/// <para><b>Allocated vs logical:</b> <see cref="SizeReport.AllocatedBytes"/> is size on disk (what deleting
/// would free; from <c>GetCompressedFileSize</c>); <see cref="SizeReport.LogicalBytes"/> is the sum of file
/// lengths. A cloud-only placeholder contributes its logical length but zero allocated bytes and is flagged
/// <see cref="ItemFlag.Dataless"/>; it is never opened.</para>
/// </summary>
public sealed class FileSizer
{
    // FILE_ATTRIBUTE_* bits not in the System.IO.FileAttributes enum.
    private const int RecallOnOpen = 0x00040000;        // FILE_ATTRIBUTE_RECALL_ON_OPEN
    private const int RecallOnDataAccess = 0x00400000;  // FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS

    public sealed class Options
    {
        /// <summary>Deduplicate hardlinks so a file with several names counts once. Default true.</summary>
        public bool DedupHardlinks { get; init; } = true;
    }

    private readonly IFileProbe _probe;
    private readonly Options _options;

    public FileSizer(IFileProbe? probe = null, Options? options = null)
    {
        _probe = probe ?? WindowsFileProbe.Default;
        _options = options ?? new Options();
    }

    /// <summary>
    /// Sizes the tree at <paramref name="path"/>. Throws <see cref="FileSizerException"/> for a root-level
    /// problem and <see cref="OperationCanceledException"/> when <paramref name="ct"/> is cancelled. Errors
    /// below the root are recorded by clearing <see cref="SizeReport.IsComplete"/>.
    /// </summary>
    public SizeReport Size(string path, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();

        FileAttributes attrs;
        try
        {
            attrs = File.GetAttributes(path);
        }
        catch (FileNotFoundException) { throw new FileSizerException(FileSizerErrorKind.RootNotFound, path); }
        catch (DirectoryNotFoundException) { throw new FileSizerException(FileSizerErrorKind.RootNotFound, path); }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
        {
            throw new FileSizerException(FileSizerErrorKind.RootInaccessible, path, ex);
        }

        // A reparse-point root (symlink / junction / mount point) is never followed, unless it is a cloud
        // placeholder (then it is a dataless item we size by metadata only).
        bool isPlaceholder = IsPlaceholder(attrs);
        if (IsReparse(attrs) && !isPlaceholder)
        {
            return new SizeReport
            {
                RootKind = SizeRootKind.ReparsePoint,
                Flags = new HashSet<ItemFlag> { ItemFlag.Symlink },
            };
        }

        var acc = new Accumulator();
        if ((attrs & FileAttributes.Directory) != 0)
        {
            WalkDirectory(path, acc, ct);
            acc.RootKind = SizeRootKind.Directory;
        }
        else
        {
            var info = new FileInfo(path);
            SizeFile(info, attrs, acc);
            acc.RootKind = SizeRootKind.File;
        }
        return acc.ToReport();
    }

    private void WalkDirectory(string root, Accumulator acc, CancellationToken ct)
    {
        var stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count > 0)
        {
            ct.ThrowIfCancellationRequested();
            string dir = stack.Pop();

            IEnumerable<FileSystemInfo> entries;
            try
            {
                entries = new DirectoryInfo(dir).EnumerateFileSystemInfos();
            }
            catch (UnauthorizedAccessException) { acc.MarkIncomplete(needsAccess: true); continue; }
            catch (Exception ex) when (ex is IOException or System.Security.SecurityException)
            {
                acc.MarkIncomplete(needsAccess: false);
                continue;
            }

            IEnumerator<FileSystemInfo> en;
            try { en = entries.GetEnumerator(); }
            catch (UnauthorizedAccessException) { acc.MarkIncomplete(needsAccess: true); continue; }

            using (en)
            {
                while (true)
                {
                    ct.ThrowIfCancellationRequested();
                    FileSystemInfo entry;
                    try
                    {
                        if (!en.MoveNext()) break;
                        entry = en.Current;
                    }
                    catch (UnauthorizedAccessException) { acc.MarkIncomplete(needsAccess: true); break; }
                    catch (IOException) { acc.MarkIncomplete(needsAccess: false); break; }

                    FileAttributes a;
                    try { a = entry.Attributes; }
                    catch { acc.MarkIncomplete(needsAccess: false); continue; }

                    if ((a & FileAttributes.Directory) != 0)
                    {
                        // Do not cross a reparse point (junction / symlink / volume mount). A cloud folder
                        // placeholder is a reparse point too, but listing it reads only metadata, so descend.
                        if (IsReparse(a) && !IsPlaceholder(a))
                        {
                            acc.Flags.Add(ItemFlag.OtherVolume);
                            continue;
                        }
                        stack.Push(entry.FullName);
                    }
                    else
                    {
                        SizeFile((FileInfo)entry, a, acc);
                    }
                }
            }
        }
    }

    private void SizeFile(FileInfo info, FileAttributes attrs, Accumulator acc)
    {
        acc.Track(SafeLastWrite(info));

        if (IsPlaceholder(attrs))
        {
            // Cloud-only: count apparent size from metadata, never open it, never download.
            acc.FileCount += 1;
            acc.LogicalBytes += SafeLength(info);
            acc.Flags.Add(ItemFlag.Dataless);
            return;
        }

        if (IsReparse(attrs))
        {
            // A file symlink: not followed, contributes nothing.
            acc.Flags.Add(ItemFlag.Symlink);
            return;
        }

        long logical = SafeLength(info);

        if (_options.DedupHardlinks)
        {
            var id = _probe.Identity(info.FullName);
            if (id is { IsHardlinked: true } hid)
            {
                acc.Flags.Add(ItemFlag.SharedStorage);
                if (!acc.SeenHardlinks.Add((hid.VolumeSerial, hid.FileIndex)))
                    return; // already counted this physical file under another name
            }
        }

        acc.FileCount += 1;
        acc.LogicalBytes += logical;
        acc.AllocatedBytes += _probe.AllocatedSize(info.FullName) ?? logical;
    }

    private static bool IsReparse(FileAttributes a) => (a & FileAttributes.ReparsePoint) != 0;

    private static bool IsPlaceholder(FileAttributes a)
    {
        int raw = (int)a;
        return (a & FileAttributes.Offline) != 0
            || (raw & RecallOnOpen) != 0
            || (raw & RecallOnDataAccess) != 0;
    }

    private static long SafeLength(FileInfo info)
    {
        try { return Math.Max(0, info.Length); }
        catch { return 0; }
    }

    private static DateTimeOffset? SafeLastWrite(FileSystemInfo info)
    {
        try { return new DateTimeOffset(info.LastWriteTimeUtc, TimeSpan.Zero); }
        catch { return null; }
    }

    private sealed class Accumulator
    {
        public long AllocatedBytes;
        public long LogicalBytes;
        public int FileCount;
        public DateTimeOffset? Newest;
        public bool Complete = true;
        public SizeRootKind RootKind;
        public readonly HashSet<ItemFlag> Flags = new();
        public readonly HashSet<(ulong, ulong)> SeenHardlinks = new();

        public void Track(DateTimeOffset? mtime)
        {
            if (mtime is { } m && (Newest is null || m > Newest)) Newest = m;
        }

        public void MarkIncomplete(bool needsAccess)
        {
            Complete = false;
            Flags.Add(ItemFlag.SizeIncomplete);
            if (needsAccess) Flags.Add(ItemFlag.NeedsFullDiskAccess);
        }

        public SizeReport ToReport() => new()
        {
            AllocatedBytes = AllocatedBytes,
            LogicalBytes = LogicalBytes,
            FileCount = FileCount,
            NewestModification = Newest,
            IsComplete = Complete,
            RootKind = RootKind,
            Flags = Flags,
        };
    }
}
