# Agent log archive (H8)

Old AI agent session transcripts can be compressed into AI Disk Keeper's archive instead of moved to the Trash. See PLAN invariant 21.

## Eligibility (`LogArchivePolicy`)

- **Compiled-in rule allowlist only** (rules and user rules cannot opt in):
  - `claude-code.transcripts`
  - `claude-code.legacy-transcripts`
  - `codex.sessions`
  - `codex.archived-sessions`
  - `continue.sessions`
- **Age threshold**: newest modification time must be at least `archiveMinAgeDays` old (default **30**, range `1...365`).
- **Keep newest per project**: the newest `archiveKeepNewestPerProject` sessions in each project bucket (default **5**, range `1...50`) are always kept uncompressed, including siblings on disk not in the current selection.
- **Safety gates**: reuses T20's in-use and recent-modification (`< 1 h`) checks, rejects symlinks and `SF_DATALESS` placeholders, and runs with `IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES = OFF`.
- **Separate plan**: a `CleanupPlan` has a single action (`trash`, `deletePermanently`, or `compress`), so mixed trash + compress plans cannot exist.

## Archive layout & manifest

- Location: `~/Library/Application Support/AIDiskKeeper/Archives/<tool>/<path relative to tool root>.gz`
- Permissions: directories `0700`, `.gz` files and `manifest.jsonl` `0600`.
- `manifest.jsonl` records `{ id, originalPath, archivePath, size, mtime, sha256Original, sha256Archive, archivedAt, runID }` plus `restored` markers.

## Per-file pipeline (`LogArchiver`)

1. `lstat` original (regular file, owned by user, not symlink, not `SF_DATALESS`, parent chain not symlinked).
2. Free-space precondition: `availableBytes >= estimatedCompressed + 1 GB` (1 MiB sample ratio via `Compression` `COMPRESSION_ZLIB`, fallback `0.3×`).
3. Stream-compress to `…gz.partial` (`O_CREAT | O_EXCL | O_NOFOLLOW`, `0600`) while hashing the original (SHA-256) and computing CRC-32; `fsync`. No `gzip`/`tar`/`ditto` subprocess is used.
4. Re-open `.partial`, stream-decompress (verifying gzip header, CRC-32, ISIZE, and SHA-256 == original SHA-256), and re-`lstat` the original to confirm `(dev, ino, size, mtime)` is unchanged.
5. `renamex_np(..., RENAME_EXCL)` `.partial` → `.gz`, restore original `mtime`, append and `fsync` `manifest.jsonl`.
6. Write and `fsync` an `AuditRecord` `intent` line with `intentID` in `audit.jsonl`, re-check original fingerprint and parent fd, then `unlinkat` the original.
7. For directory items, remove empty directories with `rmdir` only (never recursive). Any failure before `unlinkat` removes `.partial` and leaves the original untouched.

## Restore

- Decompresses `.gz` to a `.partial`, verifies SHA-256 against the manifest, restores `mtime`, and promotes with `renamex_np(..., RENAME_EXCL)` so existing files are never overwritten.
- Removes the `.gz`, marks the manifest entry restored, and writes a standalone `AuditRecord` with `result: "restored"`.
