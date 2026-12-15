#!/bin/bash
# T68 QA lab (Battery card, Maintenance). Run in the Tart VM only, never on the owner's Mac.
# Refuses unless `sysctl -n kern.hv_vmm_present` = 1. Read-only: it changes nothing.
#   battery    prints the AppleSmartBattery keys the Battery card reads (a VM usually has none: the card must be hidden)
#   audit      prints the maintenance lines from the audit log (intent before result, same flowID)
#   dns-check  prints the two commands the app is allowed to run, for comparing with the confirm sheet
# Manual steps in the VM: Storage ▸ Maintenance ▸ Run… on each row. Expected: confirm sheet shows the exact command; Cancel runs
# nothing; Continue shows the macOS password prompt; dismissing the prompt shows "Cancelled"; `audit` then shows intent + result lines.
set -euo pipefail

[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = "1" ] || { echo "refusing to run outside a VM" >&2; exit 1; }
AUDIT="$HOME/Library/Application Support/AIDiskKeeper/audit.jsonl"

case "${1:-}" in
  battery)
    /usr/sbin/ioreg -rn AppleSmartBattery | grep -E '"(CycleCount|DesignCapacity|NominalChargeCapacity|CurrentCapacity|IsCharging|ExternalConnected)"' || echo "no battery entry (expected in a VM)"
    ;;
  audit)
    grep '"kind":"maintenance"' "$AUDIT" || echo "no maintenance lines"
    ;;
  dns-check)
    echo "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
    echo "/usr/sbin/mdutil -E /"
    ;;
  *) echo "usage: $0 battery|audit|dns-check" >&2; exit 2 ;;
esac
