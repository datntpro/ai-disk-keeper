using System.Diagnostics;
using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// Real Restart Manager checks on FOLDER items (Windows only; they return early elsewhere). Restart Manager works on
/// files, so a folder must be probed through the files inside it (#264).
/// </summary>
public class RestartManagerFolderTests
{
    private static string MakeFolder(int files)
    {
        var root = Path.Combine(Path.GetTempPath(), "adk-rmf-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Path.Combine(root, "sub"));
        for (int i = 0; i < files; i++)
            File.WriteAllText(Path.Combine(i % 2 == 0 ? root : Path.Combine(root, "sub"), $"f{i}.txt"), "x");
        return root;
    }

    [Fact]
    public void Folder_with_nothing_open_is_free()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            var snap = RestartManagerInUseProbe.Instance.Probe(new[] { root }, CancellationToken.None);
            Assert.DoesNotContain(root, snap.Unknown);
            Assert.False(snap.Holders.ContainsKey(root));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Folder_with_a_file_held_open_by_another_process_is_in_use()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        var ready = Path.Combine(Path.GetTempPath(), "adk-rmf-ready-" + Guid.NewGuid().ToString("N"));
        Process? child = null;
        try
        {
            var target = Path.Combine(root, "sub", "f1.txt");
            // Restart Manager ignores the probing process itself, so another process must hold the handle.
            var script = $"$f=[IO.File]::Open('{target}','Open','ReadWrite','None'); " +
                         $"New-Item -ItemType File -Path '{ready}' | Out-Null; Start-Sleep -Seconds 120";
            child = Process.Start(new ProcessStartInfo("powershell.exe",
                new[] { "-NoProfile", "-NonInteractive", "-Command", script })
            { UseShellExecute = false, CreateNoWindow = true })!;
            var deadline = DateTime.UtcNow.AddSeconds(30);
            while (!File.Exists(ready) && DateTime.UtcNow < deadline) Thread.Sleep(100);
            Assert.True(File.Exists(ready), "the helper process never opened the file");

            var snap = RestartManagerInUseProbe.Instance.Probe(new[] { root }, CancellationToken.None);
            Assert.DoesNotContain(root, snap.Unknown);
            Assert.True(snap.Holders.ContainsKey(root), "a folder with an open file inside must be reported in use");
        }
        finally
        {
            try { child?.Kill(); child?.WaitForExit(5000); } catch { }
            child?.Dispose();
            try { File.Delete(ready); } catch { }
            try { Directory.Delete(root, true); } catch { }
        }
    }

    [Fact]
    public void Folder_over_the_file_budget_is_unknown_never_free()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(6);
        try
        {
            var probe = new RestartManagerInUseProbe(
                (p, ct) => RestartManagerInUseProbe.ResourceFilesFor(p, 3, 100, ct),
                (_, _) => new(true, null));
            var snap = probe.Probe(new[] { root }, CancellationToken.None);
            Assert.Contains(root, snap.Unknown);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Folder_over_the_dir_budget_is_unknown_never_free()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(2);
        try
        {
            var probe = new RestartManagerInUseProbe(
                (p, ct) => RestartManagerInUseProbe.ResourceFilesFor(p, 100, 0, ct),
                (_, _) => new(true, null));
            Assert.Contains(root, probe.Probe(new[] { root }, CancellationToken.None).Unknown);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Cancelled_folder_probe_throws_and_never_reports_free()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            using var cts = new CancellationTokenSource();
            cts.Cancel();
            Assert.Throws<OperationCanceledException>(() => RestartManagerInUseProbe.Instance.Probe(new[] { root }, cts.Token));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Folder_with_no_files_registers_nothing_and_a_clean_walk_is_free()
    {
        // Portable: an empty folder walked completely within budget is "free"; the directory itself is never registered.
        var root = Path.Combine(Path.GetTempPath(), "adk-rmf-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var set = RestartManagerInUseProbe.ResourceFilesFor(root, 10, 10, CancellationToken.None);
            Assert.False(set.Failed);
            Assert.DoesNotContain(root, set.Files);
        }
        finally { Directory.Delete(root, true); }
    }
}
