# AI Disk Keeper — Windows (C#/.NET 8)

Windows port of AI Disk Keeper, built alongside the macOS Swift app. Design of record:
[`docs/windows-port-plan.md`](../docs/windows-port-plan.md) (approved in #171).

This is the **round-1 foundation**: the non-UI core only. No UI, no disk scanners, no deletion,
no signing yet.

## Layout

```
windows/
  AIDiskKeeper.sln
  src/DiskKeeperCore/        class library (net8.0, no UI)
    Model/                   ScanItem, RiskTier, ItemCategory, ToolId, CleanupMethod, ScanResult, ...
    Safety/                  ProtectedPaths (+ glob, path, verdict, resolver), WindowsEnvironment
    Rules/                   RuleLoader, rule models, Windows path-template expander
    Resources/Rules/*.json   bundled rules (Windows path templates)
  tests/DiskKeeperCore.Tests/  xUnit tests for the model, ProtectedPaths and RuleLoader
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
- Full rule-format validation breadth (globs in `match`, every tool's rules).
