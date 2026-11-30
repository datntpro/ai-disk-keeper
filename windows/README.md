# AI Disk Keeper — Windows (C#/.NET 8)

Windows port of AI Disk Keeper, built alongside the macOS Swift app. Design of record:
[`docs/windows-port-plan.md`](../docs/windows-port-plan.md) (approved in #171).

Round 1 built the non-UI foundation (model, safety, rule loader). Round 2 added the read-only scan
layer (Win32 file sizer, async cancellable scan engine, rule scanner, AI-tool rules, `adk-scan` CLI).
Round 3 added the worktree / artifact / model-weights / Docker scanners and the in-use detector.
**Round 4 adds the read-only UI**: a WinUI 3 app that runs a scan and shows what it found, grouped by
tool and by category, with the Safe / Review / Keep tier for each item and an explanation. Still
**read-only — no deletion, no cleanup, no signing** (those come in a later round).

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
  src/DiskKeeperApp.ViewModels/  UI-free presentation layer (net8.0): ScanViewModel, tier/byte
                                 presentation, vi+en localization — testable without WinUI
  src/DiskKeeperApp/         WinUI 3 app (net8.0-windows, unpackaged): sidebar + item list, read-only
  tests/DiskKeeperCore.Tests/  xUnit tests for model, ProtectedPaths, RuleLoader, FileSizer, TierEvaluator,
                               read-only scan, and the view-model / presentation
```

## Read-only UI (round 4)

`DiskKeeperApp` is a WinUI 3 window with a **Scan** button (with live progress and a **Stop** that
cancels), a sidebar that groups items **by tool and by category**, and a list of items showing the
name, path, size, the **Safe / Review / Keep** tier (coloured badge plus a distinct glyph and label, so
colour is never the only cue) and the explanation. It is **read-only**: no selection, no dry-run, no
clean/delete action — that lands in a later round once the resolver (#174) and the Safe gate are done.

All presentation logic lives in `DiskKeeperApp.ViewModels` (plain `net8.0`, no WinUI types) so it is
tested on CI like any other library; the WinUI project only wires XAML to that view-model and builds on
`windows-latest` as x64 (WinUI does not support Any CPU — the solution maps its Any CPU config to x64).
Localization ships English + Vietnamese, matching the macOS wording (An toàn / Cần xem / Giữ lại).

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

## Done in round 5a (safety before any delete path)

- Real reparse-point resolver `Win32PathResolver` (`GetFinalPathNameByHandle`): the live scan follows
  junctions / mount points / symlinks to the real path before `ProtectedPaths` checks it, fails closed on an
  existing path it cannot resolve, and never opens a cloud placeholder (closes #174). `IdentityPathResolver`
  stays the injectable lexical-only resolver for tests.
- Worktree Safe gate completed to match macOS: a worktree is Safe only when it is also free of precious
  ignored files, held by no process, not this app's own working directory, and idle for the threshold
  (#178 idle/process). Everything unknown fails closed.

## Deferred (see `shortcut:` notes in code)

- Precious files nested inside a wholly-ignored directory are matched by targeted git pathspecs, not a full
  walk; harden before the delete path trusts the gate for deeply-nested secrets.
- `ScanWarning.Code` structured payload; `ScanResult` H6 reclaimable estimate.
- Scan owner check (single-user Windows scope in v2), Claude project attribution, live byte progress.
- Deletion, Recycle Bin, cleanup UI (selection / dry-run / Clean button), Authenticode signing & MSIX.
