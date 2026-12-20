#!/usr/bin/env bash
# M2 / D4: a Release build must not contain the QA fixture hook. Builds the Release app binary and greps its strings.
#   scripts/qa/M2-release-strings.sh            build (-c release) and check
#   scripts/qa/M2-release-strings.sh <binary>   check an existing binary only
set -euo pipefail
cd "$(dirname "$0")/../.."
BIN="${1:-}"
if [[ -z "$BIN" ]]; then
  nice -n 10 swift build -c release --product AIDiskKeeper >&2
  BIN="$(swift build -c release --show-bin-path)/AIDiskKeeper"
fi
[[ -f "$BIN" ]] || { echo "error: $BIN not found" >&2; exit 2; }
echo "binary: $BIN"
if strings -a "$BIN" | grep -n "ADK_DIAG_FIXTURE"; then
  echo "FAIL: ADK_DIAG_FIXTURE is present in the Release binary" >&2
  exit 1
fi
echo "ok: ADK_DIAG_FIXTURE is absent from the Release binary ($(strings -a "$BIN" | wc -l | tr -d ' ') strings scanned)"
