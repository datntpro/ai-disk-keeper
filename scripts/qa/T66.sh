#!/bin/bash
# T66 QA lab (iOS backup labels, simulator runtimes, Xcode archives). Run in the Tart VM only, never on the owner's Mac.
# Refuses unless `sysctl -n kern.hv_vmm_present` = 1. Writes only under ~/ADKQA-T66.
#   backups    two fake backup folders (one encrypted) under the fixture's MobileSync/Backup layout
#   archives   a 2-year-old and a 1-month-old .xcarchive under ~/ADKQA-T66/Archives
#   runtimes   prints `xcrun simctl runtime list -j` (read only) so the scan can be compared against it
#   teardown   removes ~/ADKQA-T66
# The fixtures live outside the real MobileSync and Xcode folders; copy them in by hand inside the VM to look at the rows.
set -euo pipefail

ROOT="$HOME/ADKQA-T66"
[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = "1" ] || { echo "refusing to run outside a VM" >&2; exit 1; }

plist() { # plist <file> <Key> <string|bool> <value>
  /usr/libexec/PlistBuddy -c "Add :\"$2\" $3 \"$4\"" "$1" >/dev/null
}

case "${1:-}" in
  backups)
    for spec in "00008030-001C5C2A3C03802E|QA iPhone|true" "00008101-000A1B2C3D4E001E|QA iPad|false"; do
      IFS='|' read -r udid name enc <<<"$spec"
      d="$ROOT/Backup/$udid"; mkdir -p "$d"
      plist "$d/Info.plist" "Device Name" string "$name"
      plist "$d/Info.plist" "Product Name" string "iPhone 15 Pro"
      plist "$d/Info.plist" "Product Version" string "17.5"
      plist "$d/Info.plist" "Last Backup Date" date "$(date -u '+%a %b %d %H:%M:%S UTC %Y')"
      plist "$d/Manifest.plist" "IsEncrypted" bool "$enc"
      dd if=/dev/zero of="$d/payload.bin" bs=1m count=2 2>/dev/null
    done
    echo "created $ROOT/Backup"
    ;;
  archives)
    mkdir -p "$ROOT/Archives/old/Old.xcarchive" "$ROOT/Archives/new/New.xcarchive"
    dd if=/dev/zero of="$ROOT/Archives/old/Old.xcarchive/p" bs=1m count=2 2>/dev/null
    dd if=/dev/zero of="$ROOT/Archives/new/New.xcarchive/p" bs=1m count=2 2>/dev/null
    touch -t "$(date -v-2y '+%Y%m%d%H%M')" "$ROOT/Archives/old/Old.xcarchive" "$ROOT/Archives/old/Old.xcarchive/p"
    echo "created $ROOT/Archives (old = 2 years, new = today)"
    ;;
  runtimes)
    /usr/bin/xcrun simctl runtime list -j
    ;;
  teardown)
    rm -rf "$ROOT"
    echo "removed $ROOT"
    ;;
  *) sed -n '2,9p' "$0" >&2; exit 2 ;;
esac
