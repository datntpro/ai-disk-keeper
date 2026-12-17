# Releasing AI Disk Keeper for Windows

The Windows release is the counterpart of the macOS flow in [`RELEASING.md`](RELEASING.md). It is driven by
[`.github/workflows/release-windows.yml`](../.github/workflows/release-windows.yml) and runs on `windows-latest`.

## 1. Overview

```
msbuild AIDiskKeeper.sln -t:Restore / build        (whole solution, parity with ci-windows)
  → dotnet test DiskKeeperCore.Tests
  → msbuild DiskKeeperApp -t:Publish                (self-contained, unpackaged, win-x64)
  → zip the publish folder → SHA256SUMS.txt
  → upload build artifact
  → draft GitHub Release (tag runs only)
```

Windows has **no notarization**. The equivalent trust signal is **SmartScreen reputation** (an EV
code-signing certificate is trusted immediately; an OV certificate earns reputation over time). Until a
certificate exists, every build is **UNSIGNED** and any release is created as a **draft**, mirroring the
macOS unsigned fallback.

The zip job's launch smoke test also fails when any `.xaml` page under `windows/src/DiskKeeperApp` has no
matching compiled `.xbf` in the zip, and on a failed launch prints recent `.NET Runtime` / `Application Error`
events. The actions are pinned by commit SHA (`scripts/tests/test_windows_workflows.py` enforces this).

### Why a zip, not an MSIX

`windows/src/DiskKeeperApp/DiskKeeperApp.csproj` is **unpackaged** (`WindowsPackageType=None`,
`EnableMsixTooling=false`), so the build output is a plain application folder, not an `.msix`. Producing an
MSIX would need a separate Windows Application Packaging Project (`.wapproj`); that is deferred. The workflow
publishes the app **self-contained** (`SelfContained=true` + `WindowsAppSDKSelfContained=true`) so the zip
runs without the user first installing the Windows App Runtime — unzip and run `DiskKeeperApp.exe`.

## 2. Triggers

- **Tag**: push a tag matching `win-v*` (e.g. `win-v0.1.0`, or `win-v0.1.0-rc.1` for a prerelease).
  The version is the tag with the `win-v` prefix stripped.
- **Manual (`workflow_dispatch`)**: Actions → **Release Windows** → Run workflow. Input `dry_run` defaults
  to **true**.

There is deliberately **no `pull_request` trigger**: once signing secrets exist they must never be exposed
to pull requests (same rule as `release.yml`).

## 3. Dry run (test the workflow safely)

```sh
gh workflow run release-windows.yml -f dry_run=true
```

A dry run builds, tests, publishes and zips, uploads the artifact to the run, but creates **no release**.

> `workflow_dispatch` only works once `release-windows.yml` is on the **default branch** (`main`). You
> cannot dispatch it from a feature branch before the PR merges — GitHub only lists workflows present on the
> default branch.

## 4. Cutting a release

1. Push a tag: `git tag -a win-v0.1.0 -m "win-v0.1.0" && git push origin win-v0.1.0`.
2. The workflow builds and creates a **draft** release (unsigned) with the zip and `SHA256SUMS.txt`
   attached, labelled UNSIGNED / preview in the notes.
3. Review the draft, edit the highlights, then publish it manually.

Deleting a test tag release: `gh release delete win-v0.0.1-rc.1 --cleanup-tag`.

## 5. Unsigned / SmartScreen note

The zip is not Authenticode-signed. On first launch Windows SmartScreen shows **"Windows protected your
PC"**; choosing **More info → Run anyway** launches it. Distribute these builds for testing only.

## 6. Future: Authenticode signing

When a code-signing certificate is available, signing is added with `signtool sign /fd sha256 /tr <RFC3161
timestamp URL> /td sha256`. The planned secrets (names referenced by the `Preflight signing mode` step):

| Secret | Value |
|---|---|
| `WINDOWS_CODESIGN_PFX_BASE64` | base64 of the `.pfx` (OV or EV code-signing certificate + key) |
| `WINDOWS_CODESIGN_PASSWORD` | the `.pfx` export password |

Until both are present the workflow stays on the unsigned/draft path. See `docs/windows-port-plan.md` §2.10
for the signing and distribution mapping from macOS.

## 7. Microsoft Store package (MSIX)

The Store build is a separate path in [`.github/workflows/store-windows.yml`](../.github/workflows/store-windows.yml);
the default unpackaged build, `ci-windows.yml` and the zip release are unchanged.

- **Triggers**: pull requests touching `windows/**`, manual dispatch, and tags `win-vX.Y.Z` (no secrets).
- **Identity** (reserved in Partner Center, never change): `NCB.AIDiskKeeper`, publisher
  `CN=FD073B58-EDFF-4E30-90AD-1D2F33D9407C`, PFN `NCB.AIDiskKeeper_4rwz43agksg60`. Manifest:
  `windows/src/DiskKeeperApp/Package.appxmanifest` (Windows 1.0.1 = MSIX `1.0.1.0`; the 4th part must be `0`,
  CI stamps it from the tag and rejects anything else). Resources en-US + vi-VN; the only capability is
  `runFullTrust`.
- **Build flags**: `-p:WindowsPackageType=MSIX -p:EnableMsixTooling=true -p:GenerateAppxPackageOnBuild=true
  -p:UapAppxPackageBuildMode=StoreUpload -p:AppxPackageSigningEnabled=false -p:AppxBundle=Always
  -p:AppxBundlePlatforms=x64 -p:WindowsAppSDKSelfContained=false`. The package depends on the Windows App
  Runtime framework package, which the Store installs. x64 only (runs emulated on Arm).
- **Output**: `store-msix-unsigned` (the bare unsigned `.msix`; **upload this one** in Partner Center -> Packages)
  and `store-msixupload` (a `.msixupload` that is just a zip of that `.msix`). Neither contains the `.msixsym`
  symbols: Partner Center rejects them ("The file ..._x64.msixsym is not supported", issue #279, hit on the
  win-v1.0.1 draft). A single-project MSIX build produces no bundle (`AppxBundle` has no effect), so CI builds the
  `.msixupload` itself, asserts it holds exactly the `.msix` and no `.msixsym`, and asserts the `.msix` has no
  `AppxSignature.p7x`.
- **Smoke job**: signs a *copy* of the `.msix` with an ephemeral self-signed certificate (same subject, never
  uploaded), installs it, checks the PFN, launches it for 20 s (on the runner's normal profile), runs a helper
  inside the package identity (a new file must land in the package LocalCache, which proves package context,
  and a pre-existing real `%LOCALAPPDATA%` file sent to the Recycle Bin must be gone), uninstalls, then runs
  WACK on the signed package file. The step fails when `wack.xml` says `OVERALL_RESULT` FAIL, and reports
  **INCONCLUSIVE** (warning + job summary) if `appcert` cannot run or writes no report. The report is the
  `wack-report` artifact.
- **WACK**: **run WACK locally before submitting** (Windows App Cert Kit on a real Windows 10/11 machine, on the
  `.msix`), because the hosted runner is not a reliable WACK host.
- **Guard**: the build fails on `RmShutdown`, `.Kill(`, `TerminateProcess`, `taskkill`, `requireAdministrator` or `runas`
  under `windows/src` (the one allowlisted hit is `ProcessRunner.cs` stopping its own timed-out `git`/`docker` child).
- **WACK "Blocked executables"**: the optional WACK warning is expected. It comes from references to process-launch
  APIs (`Process.Start` for the read-only `git`/`docker` probes, `ShellExecute` for Open in Explorer) and from string
  mentions such as "PowerShell" (a protected-path entry) and "MSBuild" (a WinRT library). It is not a certification
  blocker.
- **Screenshots**: run the `screenshots-windows` workflow (manual dispatch) to get the six 1920x1080 Store shots in
  English and Vietnamese as the `store-screenshots` artifact. `windows/tools/screenshots/capture.ps1` drives the app
  against the throwaway profile described by `windows/tests/fixtures/store-home/files.json` (`ADK_LANG`, `ADK_THEME`,
  `ADK_SHOT`); the same script runs on a Windows VM. The driver behind `ADK_SHOT` exists only in a build made with
  `-p:AdkScreenshots=true`, runs only inside a profile that holds the `.adk-screenshot-fixture` marker, and
  `store-windows.yml` fails if the shipped app DLL contains it.
- **Assets**: `windows/src/DiskKeeperApp/Assets/*.png` are rendered from `Packaging/Icon/strata-mark.svg` by
  `windows/tools/render-msix-assets.sh` (needs `rsvg-convert`) and committed.
