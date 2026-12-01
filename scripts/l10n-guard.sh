# shellcheck shell=bash
# Sourced by l10n-regen.sh. Defines catalog_guard <path>: decides whether regen may overwrite the catalog.
# Prints "merge" (unmerged path or rebase/merge in progress: caller regenerates then stages), "clean", or
# fails (return 1) on uncommitted manual edits outside a merge/rebase.
catalog_guard() {
  local cat="$1" gp
  if [ -n "$(git ls-files -u -- "$cat")" ]; then echo merge; return 0; fi
  for gp in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD; do
    if [ -e "$(git rev-parse --git-path "$gp")" ]; then echo merge; return 0; fi
  done
  if ! git diff --quiet HEAD -- "$cat"; then
    echo "error: $cat has uncommitted changes; commit them, or discard with: git restore --source=HEAD --staged --worktree -- $cat (regen would overwrite them)" >&2
    return 1
  fi
  echo clean
}
