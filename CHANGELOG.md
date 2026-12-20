# Changelog

## macOS 1.1 (unreleased)

### More things the scan can find
- Browser caches for Chrome, Edge, Brave, Vivaldi and Firefox (cache, code cache and GPU cache folders only). They are Safe, need the browser to be quit, and anything changed in the last day is kept. Bookmarks, history, passwords, cookies and sign-ins are never touched; Safari is not included.
- Logs that other apps keep in `~/Library/Logs`: Safe once they have not changed for 7 days. Apple's logs, crash reports and the AI tools that already have their own rules are left out.
- Copies of opened Mail attachments (Review, items from the last 30 days are kept; may need Full Disk Access) and the Maven repository `~/.m2/repository` (Review). See `docs/general-junk.md`.

### Crash and hang reports (M2)
- New, off by default: **Settings › General › Crash reports** keeps reports about the app's own crashes and hangs (from macOS MetricKit) on your Mac, with your user name, computer name and home folder removed (max 20 reports, 2 MB, 90 days). Nothing is sent: you review each report and choose Copy, Save to File… or Open GitHub Issue… (a summary only, no file paths, with a public-issue warning). A crash in the first day after you turn it on may be skipped.

### iOS backups and Xcode runtimes (A3)
- iPhone and iPad backups show the device name, model, last backup date and whether the backup is encrypted, read from the backup's own `Info.plist` and `Manifest.plist`. Backups stay Review and are never Safe.
- Installed simulator runtimes are listed with their size (`simctl runtime list`) and can be removed one at a time (`simctl runtime delete <id>`). A runtime used by a running simulator is Keep; the rest are Review. Removal needs Xcode's developer tools and is a Pro tool command.
- Xcode Archives are Keep until they are a year old, then Review. They are never Safe.

### Battery and Maintenance (C)
- Storage has a Battery card (charge, maximum capacity against design capacity, charge cycles, temperature, power state) and the menu bar popover a one-line battery row. Both are read from the system's battery entry, read-only, free, and hidden on a Mac without a battery.
- Storage ▸ Maintenance offers two fixed commands: flush the DNS cache and rebuild the Spotlight index. Each needs a confirm sheet and then goes through the macOS administrator password prompt; "Copy command" gives the same command for Terminal. There is no helper tool, no user-typed command, and every run is written to the audit log (an intent line, then the result). Pro tool ("Pro — free during beta"). See `docs/maintenance.md`.

### Storage
- The Trash card also measures the Trash on external volumes (`.Trashes/<your user>`), one row per volume. Measuring only reads; emptying a Trash stays in Finder. Only local volumes are read, each with a 5-second limit, and a `.Trashes` folder that is a link is ignored. The home Trash row is named once volume rows appear, and the Care Scan shows a note (not part of the headline) when 1 GB or more is already in the Trash. (#282)
- A volume that hangs while its Trash is measured no longer holds up the Storage screen: it is given up after 5 seconds and shows "Took too long to measure; skipped." The Care Scan Trash note wraps instead of being cut off in Vietnamese. (#288 follow-up)
- Care Scan headline and Biggest wins leave out every report-only item (Tart VMs, hard-linked large files, mounted disk images), not just model weights. (#272)

## macOS 1.0.1 (unreleased)

Fixes and polish on top of macOS 1.0.0.

### Accuracy (#229)
- Shared Ollama model blobs are counted once in the module total and the Care Scan figures; report-only bytes (removed with `ollama rm`) stay out of the Care headline. The Hugging Face legacy cache name follows the app language. (PR #263)

### Copy and interface (#250, #232, #247)
- Overview "Top reclaimable" uses the localized rule explanation; worktree badges show the failing check; "ago ago" is gone; Codex session folders are named by date.
- Cleanup history explains skipped items in the app language, and a cleanup where every item was skipped no longer shows a success tick.
- Focus ring, button and Activity view fixes. (PR #257)

### Safety (#237, #168)
- Cleanup fails closed when the `/.vol` path is unavailable: the item is left alone rather than deleted through the plain path. Permanent deletes get a post-check. (PR #273)

### Cleanup details (#231)
- Cleanup history gives a specific message for every safety-check blocker code. (PR #262)

### Build (#241)
- CI runs the Swift Testing suites. (PR #258)

## Windows 1.1.0 (unreleased)

Update to the Microsoft Store release (MSIX `1.1.0.0`, x64). A small release: one fix, plus packaging checks. The macOS 1.1 additions (browser caches, Trash on external volumes, battery, maintenance) are not part of Windows.

### Fixes
- A cleanup preview whose planning was cancelled while it was finishing is discarded instead of flashing back on screen (#260).

### Behind the scenes
- New tests cover a folder held as a working directory or by an open directory handle (#271).
- The Store upload is now a bare unsigned `.msix` with no symbol files, which Partner Center requires (#279); the build also checks every XAML page has its compiled `.xbf` (#269). No change to the app itself.

## Windows 1.0.1 — first Microsoft Store release (unreleased)

The first Windows release distributed through the Microsoft Store (MSIX `1.0.1.0`, x64).

### Highlights
- Read-only scan of the space AI coding tools leave behind, grouped by tool and category.
- Every item is tiered Safe / Review / Keep, with a plain-language explanation.
- Preview first; confirmed items go to the Recycle Bin. Credentials and configuration are never touched, and files in use are skipped.
- Cleanup history, in Vietnamese and English.

### Accessibility and keyboard (#201, #205)
- Rows and checkboxes expose a name, tier and size to screen readers; scan progress and completion are announced.
- Ctrl+R and Esc shortcuts; a locked checkbox explains why it is locked.

### First run and details (#203, #204, #205)
- First-run panel and tier legend.
- Detail pane showing the full path before anything is cleaned; Open in Explorer.

### Safety (#235)
- A mixed selection (hand-picked items plus Select all Safe) still sends the bulk subset through the bulk safety check.
- The in-use probe has a directory budget and honours cancellation; over budget or cancelled is treated as in use, never as free.

### Parity with macOS 1.0.1 (#229, #231, #232, #250)
- Shared Ollama model blobs are counted once in totals; report-only bytes stay out of the reclaimable figure.
- Rule explanations follow the app language.
- Codex session folders are named by date.
- History explains skipped items in the app language; a cleanup where every item was skipped no longer shows a success tick.

### Packaging
- MSIX package with the WindowsAppRuntime framework dependency, `runFullTrust` only, English and Vietnamese resources. The zip release is unchanged.
