using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests;

public class FileSizerTests : IDisposable
{
    private readonly string _root;

    public FileSizerTests()
    {
        _root = Path.Combine(Path.GetTempPath(), "adk-sizer-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(_root);
    }

    public void Dispose()
    {
        try { Directory.Delete(_root, recursive: true); } catch { /* best effort */ }
    }

    // The portable probe reports allocated == logical, so sizes are exact and host-independent.
    private static FileSizer Sizer => new(NullFileProbe.Instance);

    private string WriteFile(string relativePath, int bytes)
    {
        var full = Path.Combine(_root, relativePath);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllBytes(full, new byte[bytes]);
        return full;
    }

    [Fact]
    public void SizesDirectoryTree()
    {
        WriteFile("a.bin", 1000);
        WriteFile("b.bin", 2000);
        WriteFile(Path.Combine("sub", "c.bin"), 500);

        var report = Sizer.Size(_root);

        Assert.Equal(SizeRootKind.Directory, report.RootKind);
        Assert.Equal(3, report.FileCount);
        Assert.Equal(3500, report.LogicalBytes);
        Assert.Equal(3500, report.AllocatedBytes);
        Assert.True(report.IsComplete);
        Assert.NotNull(report.NewestModification);
    }

    [Fact]
    public void SizesSingleFile()
    {
        var file = WriteFile("solo.bin", 4096);

        var report = Sizer.Size(file);

        Assert.Equal(SizeRootKind.File, report.RootKind);
        Assert.Equal(1, report.FileCount);
        Assert.Equal(4096, report.LogicalBytes);
    }

    [Fact]
    public void EmptyDirectoryIsZero()
    {
        var report = Sizer.Size(_root);
        Assert.Equal(0, report.FileCount);
        Assert.Equal(0, report.LogicalBytes);
        Assert.True(report.IsComplete);
    }

    [Fact]
    public void RootNotFoundThrows()
    {
        var missing = Path.Combine(_root, "does-not-exist");
        var ex = Assert.Throws<FileSizerException>(() => Sizer.Size(missing));
        Assert.Equal(FileSizerErrorKind.RootNotFound, ex.Kind);
    }

    [Fact]
    public void CancellationThrows()
    {
        WriteFile("a.bin", 10);
        using var cts = new CancellationTokenSource();
        cts.Cancel();
        Assert.Throws<OperationCanceledException>(() => Sizer.Size(_root, cts.Token));
    }
}
