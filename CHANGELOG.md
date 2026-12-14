# Changelog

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
