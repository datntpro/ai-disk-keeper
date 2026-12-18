# Releasing AI Disk Keeper

> This document covers the **macOS** release (signed, notarized, DMG). The **Windows** release is a separate
> workflow — see [`releasing-windows.md`](releasing-windows.md).

## 1. Overview

```
swift test
  → make-app.sh --config release --universal --output dist   (ad-hoc signed, resources verified)
  → sign-app.sh        (force re-sign: Sparkle's nested code first, then everything else, Developer ID + hardened runtime + secure timestamp)
  → zip → notarize.sh  (app) → stapler staple (app)
  → make-dmg.sh        (DMG of the stapled app, signed)
  → notarize.sh (DMG) → stapler staple (DMG)
  → Gatekeeper assessments → GitHub Release
```

The app is notarized *and* the DMG is notarized: stapling the app lets it pass Gatekeeper offline
after it is dragged out of the DMG; stapling the DMG makes the download itself pass.

Credential modes (decided in one preflight step of `.github/workflows/release.yml`):

- **full**: all signing + notary secrets present. Everything above runs.
- **unsigned**: no Apple secrets at all. Signing/notarization are skipped with a `::notice::`; artifacts
  are still built (ad-hoc signed) and a tag run only uploads artifacts and creates no release; use `scripts/release-local.sh` (§5).
- **partial**: some but not all secrets. The run **fails** and lists the missing secret *names*.

## 2. One-time setup (owner)

Apple side:

1. **Apple Developer Program** membership (the paid org or individual account). The Team ID is shown under Membership.
2. A **"Developer ID Application" certificate**.
   - Only the *Account Holder* can create one: in Xcode, Settings → Accounts → Manage Certificates → + → Developer ID Application; or on developer.apple.com, Certificates.
   - Export it **with its private key** from Keychain Access as `.p12` with a strong password.
3. An **App Store Connect API key** for notarization: App Store Connect → Users and Access → Integrations → Team Keys, role **Developer**. Download the `.p8`; it can be downloaded only once. Note the Key ID and the Issuer ID.
   - Alternative (supported, not recommended): an Apple ID + **app-specific password** (appleid.apple.com).

GitHub side: Settings → Environments → create **`release`**. Optionally add a required reviewer. If you restrict its deployment refs, allow both tags `v*` **and** `main`, otherwise `workflow_dispatch` dry runs from `main` are rejected. Then add the secrets **to that environment**:

| Secret | Value | Required |
|---|---|---|
| `MACOS_CERTIFICATE_P12_BASE64` | `base64 -i DeveloperID.p12 \| pbcopy` | yes (full mode) |
| `MACOS_CERTIFICATE_PASSWORD` | the .p12 export password | yes |
| `APPLE_TEAM_ID` | the 10-char Team ID | yes |
| `MACOS_SIGNING_IDENTITY` | e.g. `Developer ID Application: <Name> (<TEAMID>)` | optional; auto-detected if the keychain holds exactly one Developer ID Application identity |
| `NOTARY_API_KEY_P8_BASE64` | `base64 -i AuthKey_XXXX.p8` | yes, unless using the Apple ID pair |
| `NOTARY_API_KEY_ID` | Key ID | with the API key |
| `NOTARY_API_ISSUER_ID` | Issuer UUID | with the API key |
| `NOTARY_APPLE_ID` / `NOTARY_APP_PASSWORD` | Apple ID email + app-specific password | alternative to the 3 API-key secrets |

No keychain password secret is needed: a random one is generated per run.

## 3. Cutting a release

1. Bump `DiskKeeperCore.version` in a PR and merge it. The tag must match it (suffixes like `-rc.1` make a prerelease).
2. `git tag -a v0.1.0 -m "v0.1.0" && git push origin v0.1.0`
3. Review the release and edit the Highlights before publishing (unsigned tag runs create no release).

Before tagging, check localization: `python3 -I scripts/l10n-extract.py --check` must pass and the catalog must have
**zero `needs_review`** entries (a native speaker has signed off every Vietnamese string):

```sh
grep -c '"state" : "needs_review"' Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings   # expect 0
```

## 4. Dry run

Actions → Release → Run workflow (`dry_run=true`) on `main`, or push a test tag `v<version>-rc.0`
(prerelease; `<version>` must be `DiskKeeperCore.version`) and delete it afterwards:
`gh release delete v<version>-rc.0 --cleanup-tag` (unsigned runs create no release: `git push origin :v<version>-rc.0`).
A dry run builds, signs and notarizes but creates no release; artifacts are attached to the run.

## 5. Running locally

The owner's Mac does the real signed release with one script. Non-secret settings (bundle id, team id,
signing identity, notary keychain profile name) live in `Packaging/release.env`; credentials stay in the
keychain (`xcrun notarytool store-credentials aidk-notary ...`, once). Never commit `.p12`, `.p8`, app-specific
passwords or Key ID/Issuer (`.gitignore` blocks `*.p12`, `*.p8`, `AuthKey_*`).

```sh
git checkout v1.0.1 && ./scripts/release-local.sh 1.0.1
```

The script refuses to run unless: the tree is clean and HEAD is the `v<version>` tag, the tag matches
`DiskKeeperCore.version`, CI is green on that commit (newest completed `ci.yml` run), the catalog has **0 `needs_review`** strings
(`--allow-unreviewed` is accepted for `-rc` versions only and prints a loud warning), and the signing identity is
in the keychain. Then it runs make-app (release, universal), sign-app, zip, notarize, staple, make-dmg (signed),
notarize and staple the DMG, and the same Verify as `release.yml` (hardened runtime, `Authority=Developer ID
Application`, `TeamIdentifier`, `spctl` app/DMG, `stapler validate`, `--verify-resources` from the mounted DMG),
plus a check that the entitlements are exactly an empty dict. It writes `dist/SHA256SUMS.txt`.
Test the DMG on a clean machine, then publish: `gh release create v1.0.1 dist/*.dmg dist/*.zip dist/SHA256SUMS.txt --draft`.

On a tag push, CI in unsigned mode (no Apple secrets) only uploads artifacts and does **not** create a GitHub
release, so it cannot race the local release for the same tag.

Manual steps (what the script automates):

```sh
set -a; source Packaging/release.env; set +a
./scripts/make-app.sh --config release --universal --output dist
./scripts/sign-app.sh "dist/AI Disk Keeper.app"
ditto -c -k --sequesterRsrc --keepParent "dist/AI Disk Keeper.app" dist/app.zip
./scripts/notarize.sh dist/app.zip && xcrun stapler staple "dist/AI Disk Keeper.app"
./scripts/make-dmg.sh "dist/AI Disk Keeper.app" dist/AI-Disk-Keeper.dmg
./scripts/notarize.sh dist/AI-Disk-Keeper.dmg && xcrun stapler staple dist/AI-Disk-Keeper.dmg
```

## 6. Entitlements

`Packaging/AIDiskKeeper.entitlements` is deliberately an **empty dict**. Hardened runtime is on; there is no sandbox in v1.

| Entitlement | Decision | Reason |
|---|---|---|
| `com.apple.security.app-sandbox` | off in v1 | We need read access across `~` (other apps' Application Support, `~/.claude`, worktrees anywhere), `FileManager.trashItem` on those paths, and to spawn `git`/`docker`/`ollama` CLIs. A sandboxed build would need a user-granted security-scoped bookmark per root and couldn't exec arbitrary CLIs. Revisit for the Mac App Store (non-goal, PLAN §3). |
| `cs.allow-jit`, `cs.allow-unsigned-executable-memory`, `cs.disable-library-validation`, `cs.allow-dyld-environment-variables`, `cs.disable-executable-page-protection` | not needed | Pure Swift, no JIT, no plugins. Leaving them out keeps the hardened runtime fully effective. |
| `com.apple.security.automation.apple-events` | not needed | "Reveal in Finder" uses `NSWorkspace.activateFileViewerSelecting`, which isn't Apple Events. |
| `com.apple.security.files.*` | not applicable | These apply to sandboxed apps only. |
| Full Disk Access | not an entitlement | It is a TCC grant made by the user (onboarding T11). |
| Notifications (T22), login item (`SMAppService`) | not needed | No entitlement is required when not sandboxed. |

**Adding any entitlement requires updating this table in the same PR.**

## 7. Troubleshooting

- *"The signature does not include a secure timestamp"*: the runner/host can't reach `timestamp.apple.com`.
- `errSecInternalComponent`: the keychain is locked or the key partition list wasn't set (`security set-key-partition-list`).
- Notary status **Invalid**: read the log printed by `notarize.sh`.
- *"The executable does not have the hardened runtime enabled"*: the app was not signed by `sign-app.sh` (needs `--options runtime`).
- `spctl` says *rejected* on an unsigned build: expected.

## 8. Rotating or expiring credentials

Developer ID certificates last 5 years: create a new one, re-export the `.p12`, and update
`MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD` (and `MACOS_SIGNING_IDENTITY` if set).
The App Store Connect API key can be revoked and replaced at any time; update the three `NOTARY_API_*` secrets.

## 9. Updates (Sparkle 2)

The app updates itself with [Sparkle](https://sparkle-project.org) (pinned `2.9.6`, a checksum-pinned SPM binary).
Policy (owner decision 2026-12-18): Sparkle asks permission on the **second launch**, then checks **daily**; it **never
installs without the user**; "Check for Updates…" is always available; the Settings toggle is *General → Updates*.
Every key lives in `Packaging/Info.plist` and is locked by `UpdateConfigurationTests.testShippedInfoPlistPolicy`:

| Key | Value | Why |
|---|---|---|
| `SUFeedURL` | `https://updates.datnt.work/adk/appcast.xml` | The one place the update host is named. **Placeholder host: confirm it (Cloudflare route on the 1VISION account) before the release is published.** HTTPS only (ATS blocks HTTP, and the app refuses a non-HTTPS feed at launch). |
| `SUPublicEDKey` | the EdDSA public key | Every update must verify against it; there is no unsigned fallback and no DSA key. |
| `SURequireSignedFeed` | `true` | The appcast itself is signed; a tampered feed is ignored. |
| `SUVerifyUpdateBeforeExtraction` | `true` | Required by Sparkle 2.9 whenever `SURequireSignedFeed` is on (it refuses to start otherwise; `testShippedInfoPlistPolicy` asserts both). The archive's EdDSA signature is checked before it is unpacked. Side effect: the EdDSA key can only be rotated through a Developer-ID-signed DMG that users install by hand, not through an in-app update. |
| `SUAutomaticallyUpdate`, `SUAllowsAutomaticUpdates` | `false` | No silent install; the "install automatically" option is not offered. |
| `SUEnableSystemProfiling` | `false` | The appcast GET is the whole ping. No install ID, no profile, no query parameters. |
| `SUScheduledCheckInterval` | `86400` | Daily, once the user allowed it. `SUEnableAutomaticChecks` is deliberately absent so Sparkle asks. |

**The update count.** The appcast request is the anonymous "active user" count: use Cloudflare analytics (or the Worker's
request log) on the `/adk/appcast.xml` route. Do not add an ID, a cookie or a query string, and do not let Cloudflare
minify or rewrite the XML (the feed signature covers its exact bytes).

### One-time: the EdDSA key

Sparkle's tools (`generate_keys`, `sign_update`) ship inside the checksum-pinned SPM artifact, so after `swift package resolve`
they are at `.build/artifacts/sparkle/Sparkle/bin` (the same Sparkle version as the framework in the app):

```sh
export SPARKLE_BIN="$PWD/.build/artifacts/sparkle/Sparkle/bin"
"$SPARKLE_BIN/generate_keys"        # creates the key pair in the login keychain, or reuses the existing one; prints the PUBLIC key
"$SPARKLE_BIN/generate_keys" -p     # print the public key again
```

The **private key stays in the login keychain** (account `ed25519`). Never export it (`generate_keys -x`), print it,
paste it into CI or commit it. Losing it means existing installs can never be updated automatically again (they would have to
download a new build by hand), so back up the login keychain the way you back up the signing certificate. The public key is
the `SUPublicEDKey` value in `Packaging/Info.plist`. Rotating the key requires shipping a release signed with the old key
that carries the new public key.

### Every release

`./scripts/release-local.sh <version>` (it finds `sign_update` in the SPM artifact; override with `SPARKLE_BIN=<dir>`) does the normal signed release, and for final versions (not `-rc`) also:

0. **Keychain prompt:** the first time, `sign_update` (and `generate_keys`) make macOS ask for access to the Sparkle key in the login keychain, in a GUI dialog. Run `release-local.sh` at the desk (not over SSH or from an agent), and click **Always Allow** for `sign_update`; otherwise the script waits on the dialog forever. If you click Deny, remove the stale access in Keychain Access (item `https://sparkle-project.org`, account `ed25519`, Access Control) and run again.
1. signs the zip with `sign_update` (key from the keychain) and checks the signature and length;
2. writes `dist/appcast.xml` with one item (`sparkle:version` = build number, enclosure URL = the GitHub release asset, **release notes embedded** as an HTML `<description>` rendered from the `## macOS <version>` section of `CHANGELOG.md`; a link to the GitHub release page would be refused under `SURequireSignedFeed`, so there is none). Check that the CHANGELOG section exists before releasing, otherwise the notes say only "Version X";
3. signs the feed itself and verifies it.

`sign-app.sh` re-signs Sparkle's nested code **inside-out** with the Developer ID, hardened runtime and a secure timestamp:
`Installer.xpc`, `Downloader.xpc` (entitlements preserved), `Autoupdate`, `Updater.app`, then `Sparkle.framework`, then
`adk`, then the app. The app's own entitlements stay an empty dict (not sandboxed, so no mach-lookup exceptions are needed).

Publishing order matters: **upload the release assets first** (`gh release create ... --draft`, edit, publish), check that the
zip URL in `appcast.xml` downloads, and only then upload `dist/appcast.xml` to the Cloudflare route. Never edit
`appcast.xml` after signing it; to change it, re-run the signing (`"$SPARKLE_BIN/sign_update" dist/appcast.xml`).
To keep older versions in the feed, add their `<item>` blocks **before** signing (re-sign the whole file).

### Test an update (a clean VM, before publishing)

Build the old test version with a test `SUFeedURL` (an HTTPS URL you control; do not commit it), serve a test appcast for the new zip, install the old build and check: the permission prompt
appears on the second launch, *Check for Updates…* finds the update, **Install** replaces the app and relaunches, and a copy of
the zip with one changed byte, or with a bad signature, is rejected ("update is improperly signed").
