#!/bin/bash
# T65 lab: Trash on all volumes (read-only measurement). Run in the Tart VM only, never on the owner's Mac.
#   setup     creates a disk image mounted at /Volumes/ADKQA-T65 and trashes a file from it via Finder-style .Trashes/<uid>
#   teardown  detaches the image and removes it
# Expected in Storage > Trash: a row "ADKQA-T65: <size> · 1 items"; "Open Trash" opens Finder's Trash; nothing is deleted by the app.
set -euo pipefail
[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = "1" ] || { echo "refusing to run outside a VM" >&2; exit 1; }
IMG="$HOME/ADKQA-T65.dmg"
case "${1:-}" in
  setup)
    hdiutil create -size 20m -fs APFS -volname ADKQA-T65 "$IMG" >/dev/null
    hdiutil attach "$IMG" >/dev/null
    mkdir -p "/Volumes/ADKQA-T65/.Trashes/$(id -u)"
    dd if=/dev/zero of="/Volumes/ADKQA-T65/.Trashes/$(id -u)/junk.bin" bs=1m count=5 2>/dev/null
    echo "ready: relaunch or refresh Storage"
    ;;
  teardown)
    hdiutil detach /Volumes/ADKQA-T65 >/dev/null 2>&1 || true
    rm -f "$IMG"
    ;;
  *) echo "usage: $0 setup|teardown" >&2; exit 2 ;;
esac
