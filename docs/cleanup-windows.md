# Cleanup engine (Windows)

`CleanupEngine` (in `windows/src/DiskKeeperCore/Cleanup`) turns a user-confirmed selection into **Recycle Bin**
moves and an audit log. It is the only code in the Windows build that mutates the filesystem. Windows v5b ships
the **core only** (no UI) and supports exactly one action: move to the Recycle Bin, undoable. It is the Windows
port of the macOS engine documented in [cleanup.md](cleanup.md); this file records where the two differ.

## Scope of v5b

- **Trash only.** The single `CleanupAction` is `Trash` (move to the Recycle Bin). Permanent delete is out of
  scope: on macOS it is off by default behind a Settings switch and a second confirmation, and the Windows UI
  that would own that confirmation does not exist yet.
- **Not ported yet:** tool commands (Docker etc.), duplicate keep-one groups, log-archive compression and the
  macOS app-bundle uninstall path. Items whose cleanup method is `toolCommand`, `trashWorktree` or `none` are
  blocked (`toolCommandUnavailable` / `methodNotSupported` / `notActionable`).

## Flow

1. **`Plan(items, mode)`** is a dry run. It changes nothing. Each item gets an action, any blockers, and (for
   a file item) an identity fingerprint. The plan id is recorded as issued. `mode` is `Individual` (each item
   picked on its own; any non-Keep item is allowed) or `Bulk` ("Select all Safe": only
   `ScanItem.IsBulkSelectable` items may run, so **Review is refused** — `notBulkSelectable`, enforced in the
   API, PLAN invariant 2).
2. The UI shows the plan. The user confirms.
3. **`Execute(plan)`** runs an issued, unexpired plan **exactly once** (default lifetime 15 minutes). A plan is
   single-use even if the run fails part-way. Runs are serialized per engine (one shared audit log). Per-item
   failures never abort the batch; cancellation is honoured between items, never mid-item.

**Plan binding.** The engine keeps the signature of the plan it issued. `Execute` recomputes the signature of
the plan it is handed and throws `planModified` before touching anything if it differs, so a caller cannot add,
remove or edit entries or clear a plan-time blocker.

## Re-validation at execute time (defence in depth)

Every executable entry is re-validated against a fresh view of the disk immediately before its move. Order:
tier/method, then the protected-path guard and the parent-chain resolve check, then existence + reparse-point +
identity, then changed-since-scan, then in-use. Any blocker skips that one item; nothing is aborted silently.

- **Protected paths.** `ProtectedPaths.Check` is run on both the lexical and the **resolved** (reparse-free)
  path via `Win32PathResolver` (`GetFinalPathNameByHandle`), so a junction or symlink pointing into a protected
  area (`.ssh`, Credential Manager, DPAPI, system roots, ...) is caught. Any denial blocks (for cleanup the item
  path is the thing being removed). Fail-closed: a path whose real location can't be read is denied.
- **Reparse points.** A symlink / junction / mount point / cloud placeholder is never moved (`isReparsePoint`).
- **Identity.** The macOS `(device, inode)` fingerprint becomes Windows `(VolumeSerialNumber, FileIndex)` from
  `GetFileInformationByHandle`; a replaced item is `identityChanged`.
- **Changed since scan.** A fresh `FileSizer` re-measure; newest mtime later than scanned by > 2 s, or allocated
  bytes differing by more than `max(1 MiB, 5 %)`, is `changedSinceScan`. A missing scanned mtime fails closed.
- **Safe folder protected content.** A **Safe** directory that holds a protected basename (`.git`, `.env`,
  keys, ...) below it, or that could not be read in full, is refused (`containsProtectedContent` /
  `sizingFailed`). Bounded by `CleanupOptions.MaxProtectedContentScan`.
- **In use.** The Restart Manager probe reports which items a process of the user holds; a held item is
  `inUse`. Fail-closed: an unreadable probe blocks every file item (`inUseUnknown`).

## Recycle Bin (never permanent delete)

Moves go through the Shell **`IFileOperation`** COM API with `FOF_ALLOWUNDO | FOFX_RECYCLEONDELETE |
FOFX_EARLYFAILURE`, on a dedicated STA thread. `FOFX_RECYCLEONDELETE` forces recycle semantics so the move
never silently falls back to a permanent delete; a volume with no Recycle Bin makes the operation **fail**
rather than delete permanently, and the engine reports it `trashUnsupported` / `failed`. The recycled location
is captured from the `PostDeleteItem` callback and recorded, which also proves (in the round-trip test) that the
item is recoverable. *Limit:* a volume-support precheck with a second confirmation belongs with the Settings/UI
work (PLAN §7).

## Audit log

`%LOCALAPPDATA%\AIDiskKeeper\audit.jsonl`, one JSON line per action, flushed to disk after each append. If the
log can't be opened, `Execute` throws `auditLogUnavailable` **before any action**; a mid-run write failure makes
the remaining items `notAttempted` and sets `CleanupReport.AuditFailure`. Fields: `schemaVersion`, `timestamp`,
`runID`, `itemID`, `path`, `bytes`, `action`, `method` (always `recycleBin`), `result`
(`trashed` | `skipped` | `failed`), `recycledPath` (where in the Recycle Bin), `ruleID`, `tool`, `reasons`
(blocker codes for skipped), `error`. The `AIDiskKeeper` folder is in the protected-path denylist (Roaming and
Local), so the app never cleans its own data.

## Tests (run on the `windows-latest` CI job)

`CleanupEngineTests` covers, on real NTFS: a Recycle Bin **round-trip** (create → plan → execute → confirm the
file is in the Recycle Bin and recoverable); and the attacks — a **junction into a protected area** is refused
and the real file behind it is never trashed; an item **changed after the scan** is skipped; an **in-use** item
is skipped; an unreadable in-use probe **fails closed**; a Safe folder holding `.env` is refused. Portable tests
cover bulk-mode refusing Review, duplicate ids, Keep tier, plan binding / single-use / expiry, a path resolving
into a protected area, and the audit log contents.

## UI (v5c)

The WinUI 3 app wires the engine into the read-only scan screen. Selection, the dry-run/confirm flow and the
history view live in the UI-free `DiskKeeperApp.ViewModels` assembly (so they are unit-tested by `dotnet test`,
no WinUI needed); the WinUI `MainView` only binds to them.

- **Selection** (`SelectionModel`). Safe items can be ticked one by one or all at once with **Select all Safe**;
  Review items can only be ticked **individually** (the bulk action never touches them, mirroring the engine's
  `SelectionMode.Bulk` refusal of Review); Keep items are not selectable. Model-weights are never bulk-selected.
- **Clean → preview** (`CleanupFlowViewModel`). The one path to `Execute`: **Clean** calls `Plan` (dry run) on the
  selected items and shows a preview sheet with the total bytes, the list of items that will go to the Recycle
  Bin, and the blocked items with their reason. Nothing is deleted at this point. The flow passes
  `SelectionMode.Individual`, because a selection may legitimately contain individually-ticked Review items.
- **Confirm → results.** Confirming runs `Execute` **once**; the results screen lists what went to the Recycle
  Bin, what was left alone and any errors. An expired plan is re-checked and must be confirmed again (never
  auto-executed). The UI never calls `Execute` directly and never bypasses a gate: every guard stays in the
  engine, which re-validates each item immediately before the move.
- **History.** A read-only view of `audit.jsonl`, newest first.
- **Localization.** vi + en, switchable live (same table as the v4 scan screen).

## Known limits (documented, fail-safe)

- No `/.vol`-style inode-addressed move exists on Windows, so a parent swapped for a junction in the few
  instructions between the final check and the `IFileOperation` move is a residual TOCTOU window (as on macOS,
  where closing it fully needs an `O_NOFOLLOW` parent fd the trash API does not support).
- The protected-content scan over a Safe folder stops at `MaxProtectedContentScan` entries; a protected file
  past that cap is not caught.
- The audit file is opened in append mode without an explicit no-follow; the audit directory is user-owned and
  denylisted, so this matters only if that directory is attacker-controlled.
