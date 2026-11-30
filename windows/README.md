# AI Disk Keeper — Windows (C#/.NET 8)

Windows port of AI Disk Keeper, built alongside the macOS Swift app. Design of record:
[`docs/windows-port-plan.md`](../docs/windows-port-plan.md) (approved in #171).

Round 1 built the non-UI foundation (model, safety, rule loader). **Round 2 adds the read-only scan
layer**: a Win32 file sizer, an async cancellable scan engine, a rule scanner that turns JSON rules
into tiered items, rules for the main AI tools, and a tiny `adk-scan` CLI. Still **no deletion, no UI,
no signing**.

## Layout

```
windows/
  AIDiskKeeper.sln
  src/DiskKeeperCore/        class library (net8.0, no UI)
    Model/                   ScanItem, RiskTier, ItemCategory, ToolId, CleanupMethod, ScanResult, ...
    Safety/                  ProtectedPaths (+ glob, path, verdict, resolver), WindowsEnvironment
    Rules/                   RuleLoader, rule models, path-template expander, TierEvaluator
    FS/                      FileSizer (read-only size on disk, hardlink dedup, placeholder-safe) + Win32 probe
    Scan/                    ScanEngine, RuleScanner, CandidateExpander, ScanContext, events/sink
    Resources/Rules/*.json   bundled rules (Windows path templates)
  src/adk-scan/              read-only CLI: scan a (fake or real) %USERPROFILE% and print findings
  tests/DiskKeeperCore.Tests/  xUnit tests for model, ProtectedPaths, RuleLoader, FileSizer, TierEvaluator, read-only scan
```

## Read-only scan (round 2)

The scan is read-only by construction: it lists directories and reads file attributes only, never file
content, never follows a reparse point (symlink / junction / mount point), and never materializes a
OneDrive / cloud placeholder (those are sized from metadata and flagged `Dataless`). `FileSizer` reports
size on disk via `GetCompressedFileSize` and deduplicates hardlinks within a call. `RuleScanner` applies
each JSON rule's `match` (`self` / `children` / `find`), assigns a tier (Safe / Review / Keep) via
`TierEvaluator`, and respects `ProtectedPaths` (a protected path is never emitted). `ScanEngine` runs
scanners concurrently over a channel and yields an ordered, cancellable event stream.

```
# scan a fake home tree read-only (proves the pipeline without touching your real profile)
dotnet run --project windows/src/adk-scan -- --root C:\path\to\fake-home
```

## What maps from macOS

- **Domain model** ported 1:1 (same meaning, equivalent names), JSON field spelling kept
  (`safe`, `aiToolData`, ...).
- **ProtectedPaths** keeps the macOS semantics (lexical + resolved check, allowed roots, anchored /
  exact-only / basename classes, hard vs container reasons) with a Windows table: adds Credential
  Manager / DPAPI / Vault, uses `%USERPROFILE%` / `%TEMP%` as the allowed roots and `C:\Windows`,
  `C:\Program Files*`, `C:\ProgramData` as system roots.
- **Rule templates** gain Windows roots `%USERPROFILE%` / `~`, `%APPDATA%`, `%LOCALAPPDATA%`,
  `%PROGRAMDATA%`, `%TEMP%`, plus `${VAR}` / `${VAR:-fallback}`.

## Build / test

```
dotnet build windows/AIDiskKeeper.sln -c Release
dotnet test  windows/AIDiskKeeper.sln -c Release
```

Official CI runs on `windows-latest` (`.github/workflows/ci-windows.yml`). The Core is UI-free and
also builds on Linux/macOS .NET, but Windows is the supported target.

## Deferred (see `shortcut:` notes in code)

- Real reparse-point resolver for `ProtectedPaths` (currently lexical-only via `IdentityPathResolver`).
- `ScanWarning.Code` structured payload; `ScanResult` H6 reclaimable estimate.
- Scan owner check (single-user Windows scope in v2), Claude project attribution, live byte progress.
- Model-weights scanners (Ollama / HF / LM Studio) and git-worktree / Docker scanners (later milestones).
- Deletion, Recycle Bin, in-use detection, UI, Authenticode signing.
