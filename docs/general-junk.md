# General junk rules (A1, v1.1)

Rule file: `Sources/DiskKeeperCore/Resources/Rules/general-junk.json` (tool `general`). Rules only, no new scanner. Format: [rules.md](rules.md).

| Rule | Where | Tier | Notes |
|---|---|---|---|
| `general.browser-<chrome\|edge\|brave\|vivaldi>-cache` | `~/Library/Caches/<vendor dir>/<profile>/Cache` | Safe, Keep if changed < 1 day | The browser must be quit (`requiresAppQuit`) |
| `general.browser-<…>-code-cache`, `-gpu-cache` | `~/Library/Application Support/<vendor dir>/<profile>/Code Cache`, `GPUCache` | same | same |
| `general.browser-firefox-cache` | `~/Library/Caches/Firefox/Profiles/<profile>/cache2` | same | same |
| `general.app-logs` | `~/Library/Logs/*` | Safe when not changed for > 7 days, otherwise Keep | Excludes macOS and Apple logs (`*apple*`, `Assistant`, `Baseband`, `Photos*`, `Privacy*`, `Siri*`, `fsck_*`, `MobileDevice*`), crash reports, the AI tools that have their own rules (`C[lou][adr]*` covers Claude, Codex, Cursor), and this app |
| `general.mail-downloads` | `~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*` | Review, Keep if changed < 30 days | Mail must be quit; reading it may need Full Disk Access; the mailboxes (`~/Library/Mail`) stay protected |
| `general.maven-repository` | `~/.m2/repository` | Review, Keep if changed < 1 day | `settings.xml` is outside and protected |

Browser rules match only the exact directory names `Cache`, `Code Cache`, `GPUCache` (Firefox: `cache2`), two levels below the
vendor folder. Profile roots, `Cookies`, `Login Data`, history, bookmarks, extensions and sign-ins are never matched, and the
global protected-path table (browser passwords and cookies) denies them anyway. Safari is out of scope (owner decision, A1).
Arc already matches `system.app-caches` (`company.thebrowser.Browser`).

Cleanup is the normal reversible one: items go to the Trash. Windows browser caches and npm/pip/NuGet rules are a separate lane.

Tests: `Tests/DiskKeeperCoreTests/BundledRules/GeneralJunkRulesTests.swift`. Lab: `scripts/qa/T64.sh` (VM only).
