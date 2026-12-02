#!/usr/bin/env bash
# release-local.sh CI gate: run selection and fail-closed behaviour on canned gh JSON. No network, no build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=scripts/ci-gate.sh
source "$ROOT/scripts/ci-gate.sh"

CANNED="" GH_RC=0
gh() { # stub: refuses --status, so the unreliable filter cannot come back
  case " $* " in *" --status "*) echo "stub: --status used" >&2; return 2 ;; esac
  printf '%s' "$CANNED"; return "$GH_RC"
}

run() { # <status> <conclusion> <createdAt day> <id>
  printf '{"status":"%s","conclusion":"%s","attempt":1,"createdAt":"2026-01-%sT00:00:00Z","url":"u/%s"}' "$@"
}

check() { # <name> <expected "verdict url"> <pass|fail> <json>
  local got out rc=0
  CANNED="$4"
  got="$(printf '%s' "$CANNED" | ci_run_select | tr '\t' ' ')"
  [ "${got% }" = "$2" ] || { echo "FAIL $1: selected '$got', expected '$2'"; exit 1; }
  out="$(ci_require_green abc123 2>&1)" || rc=1
  if [ "$3" = pass ]; then
    [ "$rc" = 0 ] || { echo "FAIL $1: gate refused: $out"; exit 1; }
  else
    [ "$rc" = 1 ] || { echo "FAIL $1: gate passed"; exit 1; }
    case "$out" in
      *"CI is not green"*"gh run list --workflow ci.yml --commit abc123"*) ;;
      *) echo "FAIL $1: message: $out"; exit 1 ;;
    esac
    case "$2" in *" "*) case "$out" in *"run: ${2#* }"*) ;; *) echo "FAIL $1: no run URL: $out"; exit 1 ;; esac ;; esac
  fi
}

check "completed success" "success u/1" pass "[$(run completed success 01 1)]"
check "completed failure" "failure u/1" fail "[$(run completed failure 01 1)]"
check "cancelled" "cancelled u/1" fail "[$(run completed cancelled 01 1)]"
check "in progress" "in_progress u/1" fail "[$(run in_progress "" 01 1)]"
check "completed, no conclusion" "unknown u/1" fail "[$(run completed "" 01 1)]"
check "empty" "none" fail "[]"
check "newer failure beats older success" "failure u/2" fail "[$(run completed success 01 1),$(run completed failure 02 2)]"
check "newer success beats older failure" "success u/2" pass "[$(run completed failure 01 1),$(run completed success 02 2)]"
check "newest completed wins over a running one" "success u/1" pass "[$(run in_progress "" 02 2),$(run completed success 01 1)]"

# gh failing or printing garbage must refuse too, even if the output looks green.
CANNED="[$(run completed success 01 1)]" GH_RC=1
if ci_require_green abc123 2>/dev/null; then echo "FAIL gh error passed"; exit 1; fi
CANNED="not json" GH_RC=0
if ci_require_green abc123 2>/dev/null; then echo "FAIL bad JSON passed"; exit 1; fi
CANNED=""
if ci_require_green abc123 2>/dev/null; then echo "FAIL no output passed"; exit 1; fi
echo "ok: release CI gate"
