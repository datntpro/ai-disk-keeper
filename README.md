# AI Disk Keeper

A native macOS app (SwiftUI, macOS 14+) that **finds, explains and safely cleans** disk usage
created by AI coding tools and their side effects:

- AI tool data — Claude Code (`~/.claude`), Claude desktop, Cursor, Codex, Gemini / Antigravity,
  Kiro, Copilot, Windsurf, Aider, Continue, Orca workspaces…
- Agent worktrees and stray git worktrees, classified by git state (merged & clean vs. dirty/unpushed)
- Per-worktree build artifacts and dependency dirs (`node_modules`, `.venv`, `target/`, `.next`, `DerivedData`…)
- Local model weights (Ollama, LM Studio, Hugging Face) — reviewed per model, never bulk-deleted
- System junk those tools leave behind (logs, crash reports, caches, scratch dirs, Docker data)

Scanning is **read-only by default**. Every item gets a risk tier — **Safe / Review / Keep** — with
a plain-language explanation. Cleanup moves to the Trash by default, always shows a dry-run
preview first, writes an audit log, and never touches credentials, auth or config files.

> **Status:** v1.0.1 (macOS). Milestones M1–M4 are implemented and merged: the scan engine and rules for the AI tools above,
> cleanup with Trash and audit log, worktree and build-cache handling, models, Docker, in-use detection,
> per-tool breakdown, menu bar, scheduled scans, user rules, history viewer, a performance cache, and the
> disk-management suite (Disk Map, Large & Old, Duplicates, Uninstaller, Startup Items, Storage overview,
> Care Scan), plus the host-monitor "H" series. `main` is built and tested on CI for every PR.
> Releases are ad-hoc signed; Developer ID signing and notarization are set up in CI but still pending
> owner credentials. See [docs/PLAN.md](docs/PLAN.md) for the plan, architecture and milestones.

## Install (macOS 14+)

> **Free public beta.** Some planned features are labeled **Pro — free during beta**.

**With Homebrew:**

```sh
brew install --cask 1vision-work/tap/ai-disk-keeper
```

Update with `brew upgrade --cask ai-disk-keeper`; remove with `brew uninstall --cask ai-disk-keeper` (add `--zap` to also delete its settings and history). Then continue at step 4 below. The cask lives in [1vision-work/homebrew-tap](https://github.com/1vision-work/homebrew-tap) and installs the same signed, notarized DMG as below.

**Or download the DMG:**

1. Download the DMG (`AI-Disk-Keeper-<version>.dmg`; this name must match `scripts/release-local.sh`) from the [Releases](https://github.com/datntpro/ai-disk-keeper/releases) page.
2. Open the DMG and drag **AI Disk Keeper** into **Applications**. Eject the DMG.
3. **First open (Gatekeeper):** if macOS says the app can't be verified, Control-click (right-click) the app → **Open** → **Open**.
   Or go to System Settings → Privacy & Security → **Open Anyway**. You only need to do this once.
4. **Full Disk Access (recommended):** to measure protected folders, go to System Settings → Privacy & Security →
   **Full Disk Access**, click **+**, add AI Disk Keeper, switch it on, then relaunch the app. The app still works without it, with less coverage.
5. **Uninstall:** quit the app. Turn off **Open at login** in its settings (or System Settings › General › Login Items).
   If you installed the command-line tool, delete the `~/.local/bin/adk` symlink. Drag **AI Disk Keeper** from Applications to the Trash.
   Optionally remove its local data (settings, `audit.jsonl`, history, archives, status files) with
   `rm -rf ~/Library/Application\ Support/AIDiskKeeper`, delete `~/Library/Preferences/io.github.datntpro.aidiskkeeper.plist`,
   and remove it from Full Disk Access.

## Install (Windows)

[![Get it from Microsoft](https://get.microsoft.com/images/en-us%20dark.svg)](https://apps.microsoft.com/detail/9nw871pkntkm?mode=direct)

Install **AI Disk Keeper** from the [Microsoft Store](https://apps.microsoft.com/detail/9nw871pkntkm) (Store ID `9NW871PKNTKM`). The Store build is the supported way to install on Windows and updates automatically. A direct-download Windows zip is not recommended (see [#265](https://github.com/datntpro/ai-disk-keeper/issues/265)).

## Privacy & license

The app is offline and has no telemetry; its only request to the developer's server is the optional, anonymous update check. See [PRIVACY.md](PRIVACY.md) (English + Tiếng Việt). Licensed under the terms in [LICENSE](LICENSE).

## Build & test

Requires macOS 14+ and **Xcode 16+** (full Xcode is needed for `swift test`; Command Line Tools alone
can `swift build` but have no XCTest).

```sh
swift build            # build core library + app executable (Swift 6.3+; on 6.2 add --build-system swiftbuild)
swift test             # run XCTest suite
# or, with the right Xcode auto-selected and clear errors: scripts/swift.sh test
swift run AIDiskKeeper # launch the app
```

You can also open `Package.swift` in Xcode.

> **Select the full Xcode toolchain.** The UI's String Catalog (`.xcstrings`) is compiled by `xcstringstool`, which
> ships with Xcode, not the Command Line Tools. If `swift build` fails with `xcstringstool is not an executable file`:
> `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` (one-time), or use `scripts/swift.sh` / `source scripts/dev-env.sh`, which pick Xcode for the shell and fail with a clear message if `xcstringstool` is missing. After changing toolchain, `rm -rf .build` (the script warns, never deletes). The catalog is only compiled by the Swift Build engine (the default from Swift 6.3; on 6.2 pass `--build-system swiftbuild`). The old native engine merely copies it, so Vietnamese would be missing.

### Localization (English + Vietnamese)

All UI text lives in `Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings`. When you add or change UI text:

1. Write it as `loc("area.screen.thing", "English default")`. Keys are dot-separated, lowerCamel, grouped by feature.
   Never reuse a key for a different meaning. Never hard-code user-facing text (no bare `Text("…")`).
2. Run `python3 -I scripts/l10n-extract.py --sync`, then fill in **both** `en` and `vi` in the catalog
   (`scripts/l10n-apply.py` merges a `{key: text}` Python dict). `vi` may be `needs_review`, never `new`.
   CI runs `scripts/l10n-extract.py --check` and `CatalogLintTests`.
3. Text that Core produces (warnings, denials, categories) gets a stable code/enum case in Core and a mapping in
   `Shared/CoreCopy.swift`; rule text gets `localized.vi` in the rule JSON (see `docs/rules.md`).
4. Use `Formatting.*` for numbers, bytes and dates. Never interpolate a raw `Double` or `Date`.
5. Check new screens with `swift run AIDiskKeeper --pseudo-localize` (debug builds) and with Vietnamese selected.

Vietnamese copy follows the approved glossary (An toàn / Cần xem / Giữ lại, Quét, Dọn dẹp, Chuyển vào Thùng rác,
Nhật ký thao tác, Toàn quyền truy cập ổ đĩa, Tệp mô hình; Worktree and cache stay in English; new-style tone marks:
`xóa`, `hòa`), sentence case, natural wording, no pronoun unless needed.

### Package the app

```sh
./scripts/make-app.sh                 # → dist/AI Disk Keeper.app (host arch, ad-hoc signed)
./scripts/make-app.sh --universal --zip
open "dist/AI Disk Keeper.app"
```

Flags: `--config release|debug`, `--universal` (arm64 + x86_64, needs full Xcode), `--output DIR`,
`--zip`, `--no-sign`, `--skip-verify`. Env overrides: `BUNDLE_ID` (default
`io.github.datntpro.aidiskkeeper`), `VERSION`, `BUILD_NUMBER`.

The result is **ad-hoc signed, not notarized** (Developer ID signing and notarization are pending; see Releasing).
A zip downloaded from CI is quarantined by macOS: open it via System Settings → Privacy & Security →
"Open Anyway", or run `xattr -dr com.apple.quarantine "AI Disk Keeper.app"`.
CI builds the app on every PR; the zip is uploaded as an artifact only on `main`
(Actions run → Artifacts).
`AIDiskKeeper --verify-resources` prints where the bundled resources resolve (used by the script).

## Layout

```
Package.swift
Sources/DiskKeeperCore/   # no UI: scan engine, rules, safety policy, cleanup, scanners (git, build caches,
                          #   models, Docker), disk index, Disk Map, volume, system/host monitor, schedule
Sources/AIDiskKeeperUI/   # SwiftUI views, view models and feature modules (library, so it is testable)
Sources/AIDiskKeeper/     # app entry point (window + menu bar)
Sources/adk/              # `adk status`: machine status CLI for coding agents, shipped in the app bundle
Sources/adk-scan/         # developer-only read-only scan CLI (`swift run adk-scan`), never shipped
Sources/CNVMeSMART/       # C shim over IOKit for the read-only NVMe SMART page (SSD health)
Tests/DiskKeeperCoreTests/
Tests/AIDiskKeeperUITests/
scripts/                  # app/DMG packaging, signing, notarization, localization tools
Packaging/                # Info.plist, entitlements, icon
docs/                     # PLAN.md and per-feature notes
```

Design tokens (colour, type, spacing, radius, elevation) are listed in [docs/design-tokens.md](docs/design-tokens.md). `StrataPalette.swift` is their single source of truth, and `TokenLintTests` fails the build on raw colour or radius literals in the UI sources.

CI (`.github/workflows/ci.yml`) builds and tests on a GitHub-hosted macOS runner for every PR.

## Releasing

Tagged releases (`vX.Y.Z`) are built by `.github/workflows/release.yml`. With the Apple secrets set, they are
Developer ID signed, notarized and published as a DMG. Without them (the current state) the workflow falls
back to an ad-hoc signed, unsigned draft release.
See [docs/RELEASING.md](docs/RELEASING.md) for owner setup, dry runs and troubleshooting.
