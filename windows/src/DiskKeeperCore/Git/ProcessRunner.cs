using System.Diagnostics;
using System.Text;

namespace DiskKeeperCore.Git;

/// <summary>Outcome of running one child process. <see cref="TimedOut"/> means it was killed at the deadline.</summary>
public readonly record struct ProcessResult(int ExitCode, string Stdout, string Stderr, bool TimedOut)
{
    public bool Succeeded => !TimedOut && ExitCode == 0;
}

/// <summary>
/// Runs an external tool read-only: a fixed executable path and an argument list (never a shell string, so
/// nothing is word-split or glob-expanded), captured output, and a hard timeout. Implementations never
/// write files; they only launch a process the caller chose from an allowlist. Port of the macOS
/// <c>ProcessRunner</c> contract, trimmed to what the read-only scanners need.
/// </summary>
public interface IProcessRunner
{
    ProcessResult Run(
        string executable,
        IReadOnlyList<string> arguments,
        string? workingDirectory,
        IReadOnlyDictionary<string, string>? extraEnvironment,
        TimeSpan timeout,
        CancellationToken ct);
}

/// <summary>
/// Default <see cref="IProcessRunner"/> over <see cref="System.Diagnostics.Process"/>. No shell, no window,
/// stdout/stderr captured, stdin closed. On timeout or cancellation the process tree is killed and the
/// result is marked <see cref="ProcessResult.TimedOut"/>.
/// </summary>
public sealed class DefaultProcessRunner : IProcessRunner
{
    public static readonly DefaultProcessRunner Instance = new();

    public ProcessResult Run(
        string executable,
        IReadOnlyList<string> arguments,
        string? workingDirectory,
        IReadOnlyDictionary<string, string>? extraEnvironment,
        TimeSpan timeout,
        CancellationToken ct)
    {
        var psi = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            CreateNoWindow = true,
        };
        foreach (var arg in arguments) psi.ArgumentList.Add(arg);
        if (!string.IsNullOrEmpty(workingDirectory)) psi.WorkingDirectory = workingDirectory;
        if (extraEnvironment is not null)
            foreach (var (k, v) in extraEnvironment) psi.Environment[k] = v;

        using var process = new Process { StartInfo = psi };
        var stdout = new StringBuilder();
        var stderr = new StringBuilder();

        process.OutputDataReceived += (_, e) => { if (e.Data is not null) stdout.AppendLine(e.Data); };
        process.ErrorDataReceived += (_, e) => { if (e.Data is not null) stderr.AppendLine(e.Data); };

        process.Start();
        process.StandardInput.Close();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        var clock = Stopwatch.StartNew();
        while (!process.WaitForExit(100))
        {
            if (ct.IsCancellationRequested)
            {
                KillQuietly(process);
                ct.ThrowIfCancellationRequested();
            }
            if (clock.Elapsed >= timeout)
            {
                KillQuietly(process);
                return new ProcessResult(-1, stdout.ToString(), stderr.ToString(), TimedOut: true);
            }
        }

        // The parameterless overload also waits for the redirected streams to reach EOF.
        process.WaitForExit();
        return new ProcessResult(process.ExitCode, stdout.ToString(), stderr.ToString(), TimedOut: false);
    }

    private static void KillQuietly(Process process)
    {
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); }
        catch { /* already gone */ }
    }
}
