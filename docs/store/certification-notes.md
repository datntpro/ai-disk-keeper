# Certification notes (Partner Center → Submission options)

## Notes for certification (paste)
AI Disk Keeper is a WinUI 3 desktop app. It needs no account, sign-in or network access, and it contains no telemetry.

How to test: launch the app and press Scan. The scan is read-only. It lists files that AI coding tools (for example caches, old sessions, model files) left in the user's profile, each tiered Safe / Review / Keep. On a machine with none of these tools the list is simply empty. Select items, review the preview, and confirm; the items are moved to the Recycle Bin and can be restored from there. `git` and `docker` are used read-only when present and are optional; the app works without them.

The app does not require administrator rights, does not terminate other processes, has no startup task and no background service, and does not show purchase links.

## runFullTrust justification (paste)
AI Disk Keeper is a WinUI 3 desktop app. It moves user-selected cache folders and files outside the package (in the user's profile) to the Recycle Bin. This requires full-trust desktop access. It is always user-initiated: preview, then explicit confirmation. It declares no other restricted capability.

## Points a reviewer may ask about
- **Deletes files outside the package:** only after preview and confirmation, only to the Recycle Bin; protected paths (credentials, configuration) are never offered; in-use files are skipped; an audit history is kept locally.
- **Cleaner/optimizer policy:** no speed-up or "junk" claims, no scare counters, no automatic cleaning.
- **Administrator rights / killing processes:** none.
- **Data and privacy:** local only, see PRIVACY.md (Windows section). Data folder `%LOCALAPPDATA%\AIDiskKeeper`.
- **Payments:** none. Free, no in-app purchases.
- **Languages:** en-US and vi-VN.
