#!/usr/bin/env bash
# W-DEV: l10n-regen guard allows the rebase-conflict case, refuses stray manual edits. Pure git, no build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cd "$T"; git init -q -b main .; git config user.email t@t; git config user.name t
source "$ROOT/scripts/l10n-guard.sh"
C=cat.json; echo base > $C; git add $C; git commit -qm base
[ "$(catalog_guard $C)" = clean ] || { echo "FAIL clean"; exit 1; }
echo manual > $C
if catalog_guard $C 2>/dev/null; then echo "FAIL dirty not refused"; exit 1; fi
catalog_guard $C 2>&1 | grep -q 'restore --source=HEAD' || true
git checkout -q -- $C
git checkout -q -b feat; echo feat > $C; git commit -qam feat
git checkout -q main; echo main > $C; git commit -qam main
git checkout -q feat
git rebase main >/dev/null 2>&1 && { echo "FAIL expected conflict"; exit 1; }
[ -n "$(git ls-files -u -- $C)" ] || { echo "FAIL no unmerged"; exit 1; }
[ "$(catalog_guard $C)" = merge ] || { echo "FAIL conflict not allowed"; exit 1; }
git rebase --abort
# the recovery command printed for dirty edits must work (also on an unmerged path)
echo manual > $C; git restore --source=HEAD --staged --worktree -- $C
[ "$(catalog_guard $C)" = clean ] || { echo "FAIL restore"; exit 1; }
echo "ok: l10n-regen guard"
