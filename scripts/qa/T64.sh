#!/bin/bash
# T64 QA fixtures (A1 general junk rules: browser caches, app logs, Mail downloads, Maven). Run in the Tart VM only, never on the owner's Mac.
# Refuses unless `sysctl -n kern.hv_vmm_present` = 1. Writes only under the VM user's home, every path tagged ADKQA-T64.
#   seed       creates fake browser profiles (Cache/Code Cache/GPUCache next to Cookies, Login Data, History), app logs, Mail Downloads, ~/.m2
#   check      after a cleanup of everything the scan offered: caches/logs gone, Cookies/Login Data/History/settings.xml still present
#   teardown   removes everything seed created
set -euo pipefail

[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = "1" ] || { echo "refusing to run outside a VM" >&2; exit 1; }
L="$HOME/Library"
OLD=$(date -v-40d +%Y%m%d%H%M)
mk() { mkdir -p "$1"; head -c 65536 /dev/urandom > "$1/ADKQA-T64.bin"; touch -t "$OLD" "$1/ADKQA-T64.bin" "$1"; }
keepfile() { mkdir -p "$(dirname "$1")"; echo ADKQA-T64 > "$1"; touch -t "$OLD" "$1"; }

BROWSERS=("Google/Chrome" "Microsoft Edge" "BraveSoftware/Brave-Browser" "Vivaldi")
case "${1:-}" in
  seed)
    for b in "${BROWSERS[@]}"; do
      mk "$L/Caches/$b/Default/Cache"
      mk "$L/Application Support/$b/Default/Code Cache"
      mk "$L/Application Support/$b/Default/GPUCache"
      for f in Cookies "Login Data" History Bookmarks; do keepfile "$L/Application Support/$b/Default/$f"; done
    done
    mk "$L/Caches/Firefox/Profiles/adkqa.default/cache2"
    keepfile "$L/Application Support/Firefox/Profiles/adkqa.default/cookies.sqlite"
    keepfile "$L/Application Support/Firefox/Profiles/adkqa.default/logins.json"
    mk "$L/Logs/ADKQA-T64-OldApp"
    mkdir -p "$L/Logs/ADKQA-T64-FreshApp"; echo x > "$L/Logs/ADKQA-T64-FreshApp/a.log"
    mk "$L/Containers/com.apple.mail/Data/Library/Mail Downloads/ADKQA-T64-attachment"
    mk "$HOME/.m2/repository/ADKQA-T64"
    keepfile "$HOME/.m2/settings.xml"
    echo "seeded; scan, expect: browser caches Safe, OldApp log Safe, FreshApp log Keep, Mail download + Maven Review"
    ;;
  check)
    rc=0
    for b in "${BROWSERS[@]}"; do
      for f in Cookies "Login Data" History Bookmarks; do
        [ -e "$L/Application Support/$b/Default/$f" ] || { echo "MISSING $b/$f"; rc=1; }
      done
    done
    for p in "$L/Application Support/Firefox/Profiles/adkqa.default/cookies.sqlite" "$L/Application Support/Firefox/Profiles/adkqa.default/logins.json" "$HOME/.m2/settings.xml" "$L/Logs/ADKQA-T64-FreshApp/a.log"; do
      [ -e "$p" ] || { echo "MISSING $p"; rc=1; }
    done
    for p in "$L/Caches/Google/Chrome/Default/Cache" "$L/Logs/ADKQA-T64-OldApp"; do
      [ -e "$p" ] && echo "still present (not cleaned, or not selected): $p"
    done
    [ "$rc" = 0 ] && echo "protected files intact"
    exit "$rc"
    ;;
  teardown)
    for b in "${BROWSERS[@]}"; do rm -rf "$L/Caches/$b/Default" "$L/Application Support/$b/Default"; done
    rm -rf "$L/Caches/Firefox/Profiles/adkqa.default" "$L/Application Support/Firefox/Profiles/adkqa.default"
    rm -rf "$L"/Logs/ADKQA-T64-* "$L/Containers/com.apple.mail/Data/Library/Mail Downloads/ADKQA-T64-attachment" "$HOME/.m2/repository/ADKQA-T64"
    [ "$(cat "$HOME/.m2/settings.xml" 2>/dev/null)" = "ADKQA-T64" ] && rm -f "$HOME/.m2/settings.xml"
    echo "T64 fixtures removed"
    ;;
  *) echo "usage: $0 seed|check|teardown" >&2; exit 2 ;;
esac
