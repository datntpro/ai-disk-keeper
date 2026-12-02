# shellcheck shell=bash
# Release CI gate, sourced by release-local.sh and scripts/qa/release-ci-gate.sh. Needs gh and jq.

# Reads `gh run list --json status,conclusion,createdAt,url` on stdin and prints "<verdict>\t<url>".
# verdict: the newest completed run's conclusion; if none completed, the newest run's status; "none" if no runs.
ci_run_select() {
  jq -r '
    sort_by(.createdAt) | reverse
    | ((map(select(.status == "completed")) | first
        | if . then [(.conclusion | if . == null or . == "" then "unknown" else . end), .url] else null end)
      // (first | if . then [.status, .url] else ["none", ""] end))
    | @tsv'
}

# ci_require_green <sha>: returns 0 only when the newest completed ci.yml run on <sha> succeeded.
# Fails closed: any gh/jq error or other verdict prints why on stderr and returns 1.
# No `gh run list --status`: that server-side filter has returned [] for a completed, successful re-run.
ci_require_green() {
  local sha="$1" json selected verdict url hint
  hint="check with: gh run list --workflow ci.yml --commit $sha"
  json="$(gh run list --workflow ci.yml --commit "$sha" --limit 20 --json status,conclusion,attempt,createdAt,url)" \
    || { echo "error: cannot list ci.yml runs for $sha; $hint" >&2; return 1; }
  selected="$(printf '%s' "$json" | ci_run_select)" \
    || { echo "error: cannot parse ci.yml runs for $sha; $hint" >&2; return 1; }
  IFS=$'\t' read -r verdict url <<<"$selected" || true
  [ "$verdict" = "success" ] && return 0
  echo "error: CI is not green on $sha (ci.yml: '${verdict:-none}', run: ${url:-no run found}); $hint" >&2
  return 1
}
