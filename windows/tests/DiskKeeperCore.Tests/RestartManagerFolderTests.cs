using System.Diagnostics;
using DiskKeeperCore.Cleanup;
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

    /// <summary>
    /// Runs a PowerShell script in a child process and waits until it creates the ready marker. Restart Manager
    /// ignores the probing process itself, so a holder has to be another process. Dispose kills only that child.
    /// </summary>
    private sealed class Holder : IDisposable
    {
        private readonly Process _child;
        private readonly string _ready;

        public Holder(Func<string, string> script, string? workingDirectory = null)
        {
            _ready = Path.Combine(Path.GetTempPath(), "adk-rmf-ready-" + Guid.NewGuid().ToString("N"));
            var body = script(_ready);
            _child = Process.Start(new ProcessStartInfo("powershell.exe",
                new[] { "-NoProfile", "-NonInteractive", "-Command", body })
            { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = workingDirectory ?? string.Empty })!;
            var deadline = DateTime.UtcNow.AddSeconds(60);
            while (!File.Exists(_ready) && DateTime.UtcNow < deadline) Thread.Sleep(100);
            Assert.True(File.Exists(_ready), "the helper process never signalled that it holds the item");
        }

        public void Dispose()
        {
            try { _child.Kill(); _child.WaitForExit(5000); } catch { }
            _child.Dispose();
            try { File.Delete(_ready); } catch { }
        }
    }

    private static string Q(string path) => path.Replace("'", "''");

    private static string HoldFileScript(string target, string share, string ready) =>
        $"$f=[IO.File]::Open('{Q(target)}','Open','ReadWrite','{share}'); " +
        $"New-Item -ItemType File -Path '{Q(ready)}' | Out-Null; Start-Sleep -Seconds 120";

    private static void Cleanup(string root)
    {
        // Long paths and recycled-then-restored trees can make a plain recursive delete throw; best effort only.
        try { Directory.Delete(@"\\?\" + root, true); } catch { try { Directory.Delete(root, true); } catch { } }
    }

    /// <summary>Safe = the probe says in use or unknown (the item is left alone).</summary>
    private static bool IsLeftAlone(InUseSnapshot snap, string root)
        => snap.Holders.ContainsKey(root) || snap.Unknown.Contains(root);

    [Theory]
    [InlineData("None")]
    [InlineData("ReadWrite, Delete")]
    public void Folder_with_a_file_held_open_by_another_process_is_in_use(string share)
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            var target = Path.Combine(root, "sub", "f1.txt");
            using var holder = new Holder(ready => HoldFileScript(target, share, ready));

            var snap = RestartManagerInUseProbe.Instance.Probe(new[] { root }, CancellationToken.None);
            // A holder that shares delete access must not make the folder look free: the rename would succeed under it.
            Assert.True(IsLeftAlone(snap, root), $"a folder with a file held open (share={share}) was reported free");
            Assert.DoesNotContain(root, snap.Unknown); // and RM should actually see it, not just fail
            Assert.True(snap.Holders.ContainsKey(root));
        }
        finally { Cleanup(root); }
    }

    [Fact]
    public void Folder_with_a_file_at_a_path_over_260_characters_held_open_is_not_reported_free()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(1);
        try
        {
            var deep = root;
            while (deep.Length < 300) deep = Path.Combine(deep, new string('d', 40));
            Directory.CreateDirectory(deep);
            var target = Path.Combine(deep, "held.txt");
            File.WriteAllText(target, "x");
            Assert.True(target.Length >= 260);
            using var holder = new Holder(ready => HoldFileScript(@"\\?\" + target, "ReadWrite, Delete", ready));

            var snap = RestartManagerInUseProbe.Instance.Probe(new[] { root }, CancellationToken.None);
            Assert.True(IsLeftAlone(snap, root), "a held file at a path of 260+ characters was reported free");
        }
        finally { Cleanup(root); }
    }

    /// <summary>
    /// Restart Manager cannot see directory handles (documented on the probe). Whatever the probe says, a held folder must never end up
    /// moved: either the probe leaves it alone, or the Recycle Bin move fails and nothing changes.
    /// </summary>
    private static void AssertHeldFolderIsNeverMoved(string root, int fileCount)
    {
        var snap = RestartManagerInUseProbe.Instance.Probe(new[] { root }, CancellationToken.None);
        if (IsLeftAlone(snap, root)) return;

        var result = RecycleBinTrashAdapter.Instance.TrashToRecycleBin(root);
        if (result.Success)
        {
            try { if (result.RecycledPath is { } rp) Directory.Delete(rp, true); } catch { }
            Assert.Fail("the probe reported a held folder free and the Recycle Bin move succeeded under the holder");
        }
        Assert.True(Directory.Exists(root), "the folder must still be in place after a failed move");
        Assert.Equal(fileCount, Directory.GetFiles(root, "*", SearchOption.AllDirectories).Length);
    }

    [Fact]
    public void Folder_that_is_a_child_process_working_directory_is_never_moved()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            var sub = Path.Combine(root, "sub");
            // The child process itself is started with the sub-folder as its working directory (Set-Location in
            // PowerShell only changes its own provider location, not the process directory).
            using var holder = new Holder(ready =>
                $"New-Item -ItemType File -Path '{Q(ready)}' | Out-Null; Start-Sleep -Seconds 120", workingDirectory: sub);
            AssertHeldFolderIsNeverMoved(root, 4);
        }
        finally { Cleanup(root); }
    }

    [Fact]
    public void Folder_with_an_open_directory_handle_is_never_moved()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            var sub = Path.Combine(root, "sub");
            // CreateFile on the directory with FILE_FLAG_BACKUP_SEMANTICS, sharing read+write but not delete (like a watcher).
            var script =
                "$ErrorActionPreference = 'Stop'; Add-Type -Namespace Adk -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport(\"kernel32.dll\", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)] public static extern System.IntPtr CreateFileW(string n, uint a, uint s, System.IntPtr sa, uint d, uint f, System.IntPtr t);'; " +
                $"$h=[Adk.Native]::CreateFileW('{Q(sub)}', [uint32]1, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0x02000000, [IntPtr]::Zero); " +
                "if ($h -eq [IntPtr]::Zero -or $h -eq [IntPtr](-1)) { exit 3 }; ";
            using var holder = new Holder(ready => script +
                $"New-Item -ItemType File -Path '{Q(ready)}' | Out-Null; Start-Sleep -Seconds 120");
            AssertHeldFolderIsNeverMoved(root, 4);
        }
        finally { Cleanup(root); }
    }

    [Fact]
    public void Control_folder_with_nothing_held_is_recycled_by_the_real_adapter()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = MakeFolder(4);
        try
        {
            var result = RecycleBinTrashAdapter.Instance.TrashToRecycleBin(root);
            try { if (result.RecycledPath is { } rp) Directory.Delete(rp, true); } catch { }
            Assert.True(result.Success, "the Recycle Bin is not usable here, so the held-folder tests above prove nothing: " + result.Error);
            Assert.False(Directory.Exists(root));
        }
        finally { Cleanup(root); }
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
    public void Empty_folder_walked_fully_registers_nothing_and_is_free()
    {
        // Portable. An empty folder walked completely within budget is "free": nothing is registered with Restart
        // Manager, and the fake query fails the test if it is called.
        var root = Path.Combine(Path.GetTempPath(), "adk-rmf-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Path.Combine(root, "empty-sub"));
        try
        {
            var set = RestartManagerInUseProbe.ResourceFilesFor(root, 10, 10, CancellationToken.None);
            Assert.False(set.Failed);
            Assert.Empty(set.Files);

            var probe = new RestartManagerInUseProbe(
                (p, ct) => RestartManagerInUseProbe.ResourceFilesFor(p, 10, 10, ct),
                (_, _) => throw new InvalidOperationException("Restart Manager must not be queried for an empty folder"));
            var snap = probe.Probe(new[] { root }, CancellationToken.None);
            Assert.DoesNotContain(root, snap.Unknown);
            Assert.DoesNotContain(root, snap.Holders.Keys);
        }
        finally { Directory.Delete(root, true); }
    }
}

public class TempMoveExperiment2
{
    [Fact]
    public void Experiment_move_under_share_delete_dir_handle()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = Path.Combine(Path.GetTempPath(), "adk-exp-" + Guid.NewGuid().ToString("N"));
        var sub = Path.Combine(root, "sub");
        Directory.CreateDirectory(sub);
        File.WriteAllText(Path.Combine(sub, "f.txt"), "x");
        var ready = Path.Combine(Path.GetTempPath(), "adk-exp-r-" + Guid.NewGuid().ToString("N"));
        var script = "$ErrorActionPreference = 'Stop'; Add-Type -Namespace Adk -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport(\"kernel32.dll\", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)] public static extern System.IntPtr CreateFileW(string n, uint a, uint s, System.IntPtr sa, uint d, uint f, System.IntPtr t);'; " +
            $"$h=[Adk.Native]::CreateFileW('{sub}', [uint32]1, [uint32]7, [IntPtr]::Zero, [uint32]3, [uint32]0x02000000, [IntPtr]::Zero); " +
            $"if ($h -eq [IntPtr]::Zero -or $h -eq [IntPtr](-1)) {{ exit 3 }}; New-Item -ItemType File -Path '{ready}' | Out-Null; Start-Sleep -Seconds 60";
        var child = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("powershell.exe",
            new[] { "-NoProfile", "-Command", script }) { UseShellExecute = false, CreateNoWindow = true })!;
        try
        {
            for (int i = 0; i < 300 && !File.Exists(ready); i++) Thread.Sleep(100);
            Assert.True(File.Exists(ready));
            var r = DiskKeeperCore.Cleanup.RecycleBinTrashAdapter.Instance.TrashToRecycleBin(root);
            Assert.Fail($"EXPERIMENT2 success={r.Success} err={r.Error} existsAfter={Directory.Exists(root)}");
        }
        finally { try { child.Kill(); } catch { } }
    }
}
