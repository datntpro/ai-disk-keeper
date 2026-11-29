#!/bin/bash
# H4 QA fixtures (Worktree safe clean). Run in the Tart VM only, never on the owner's Mac.
# Creates files ONLY under ~/ADKQA-H4 (a bare "origin.git", "main/" and 7 linked worktrees); teardown removes that and the defaults entry.
#   setup     build origin.git, main/, and ff, squash, cherry, open, dirty, envfile, detached (backdated > 3 h)
#   hold      start a background `sleep 600` with cwd inside `ff` (records pid in ~/ADKQA-H4/.hold.pid)
#   release   stop the background `sleep 600` from `hold`
#   dirty     write an untracked file into `squash` (simulates a post-plan change before confirm)
#   teardown  stop any hold process and remove ~/ADKQA-H4 plus the ~/ADKQA-H4 project root from defaults
set -euo pipefail

ROOT="$HOME/ADKQA-H4"
BUNDLE_ID="com.datntpro.AIDiskKeeper"
guard() { [ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = "1" ] || { echo "refusing to run outside a VM" >&2; exit 1; }; }
g() { git -c user.name=qa -c user.email=qa@example.invalid -c protocol.file.allow=always "$@"; }

case "${1:-}" in
  setup)
    guard
    rm -rf "$ROOT"; mkdir -p "$ROOT"
    g init -q --bare -b main "$ROOT/origin.git"
    g init -q -b main "$ROOT/main"
    cd "$ROOT/main"
    echo base > README.md; echo .env > .gitignore; g add -A; g commit -q -m init
    g remote add origin "$ROOT/origin.git"; g push -q -u origin main; g remote set-head origin main

    wt() { g worktree add -q -b "$1" "$ROOT/$1"; echo "$1" > "$ROOT/$1/$1.txt"; g -C "$ROOT/$1" add -A; g -C "$ROOT/$1" commit -q -m "work $1"; }
    wt ff;     g merge -q --ff-only ff
    wt squash; g -C "$ROOT/squash" push -q origin squash; g merge -q --squash squash; g commit -q -m "squash"
    wt cherry; g -C "$ROOT/cherry" push -q origin cherry; echo adv > adv.txt; g add adv.txt; g commit -q -m adv; g cherry-pick "$(g rev-parse cherry)" >/dev/null
    wt open
    wt dirty;  echo changed >> "$ROOT/dirty/README.md"
    wt envfile; echo SECRET=1 > "$ROOT/envfile/.env"
    g worktree add -q --detach "$ROOT/detached"; echo only > "$ROOT/detached/only.txt"; g -C "$ROOT/detached" add -A; g -C "$ROOT/detached" commit -q -m only-here
    g push -q origin main

    STAMP=$(date -v-4H "+%Y%m%d%H%M.%S")
    find "$ROOT" -exec touch -ht "$STAMP" {} +
    defaults write "$BUNDLE_ID" "qa.projectRoot" "$ROOT" 2>/dev/null || true
    echo "H4 fixture ready under $ROOT"
    ;;
  hold)
    guard
    [ -d "$ROOT/ff" ] || { echo "run setup first" >&2; exit 1; }
    (cd "$ROOT/ff" && exec sleep 600) &
    echo $! > "$ROOT/.hold.pid"
    echo "holding $ROOT/ff with pid $(cat "$ROOT/.hold.pid")"
    ;;
  release)
    guard
    if [ -f "$ROOT/.hold.pid" ]; then
      kill "$(cat "$ROOT/.hold.pid")" 2>/dev/null || true
      rm -f "$ROOT/.hold.pid"
    fi
    ;;
  dirty)
    guard
    echo "race" > "$ROOT/squash/untracked-race.txt"
    echo "dirtied $ROOT/squash"
    ;;
  teardown)
    guard
    if [ -f "$ROOT/.hold.pid" ]; then
      kill "$(cat "$ROOT/.hold.pid")" 2>/dev/null || true
    fi
    rm -rf "$ROOT"
    defaults delete "$BUNDLE_ID" "qa.projectRoot" 2>/dev/null || true
    ;;
  *) echo "usage: $0 setup|hold|release|dirty|teardown" >&2; exit 2 ;;
esac
