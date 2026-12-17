#!/usr/bin/env bash
# Re-sign "AI Disk Keeper.app" with a Developer ID identity, hardened runtime and secure timestamp.
#
# scripts/sign-app.sh <path/to/App.app>
# Env: SIGN_IDENTITY (required), KEYCHAIN (optional keychain path),
#      ENTITLEMENTS (default Packaging/AIDiskKeeper.entitlements)
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

case "${1:-}" in -h|--help) sed -n '2,6p' "$0"; exit 0 ;; esac
[ $# -eq 1 ] || die "usage: sign-app.sh <App.app> (see -h)"
[ -d "${1%/}" ] || die "app bundle not found: ${1%/}"
APP="$(cd "${1%/}" && pwd)"
[ -n "${SIGN_IDENTITY:-}" ] || die "SIGN_IDENTITY is not set"
ENTITLEMENTS="${ENTITLEMENTS:-$ROOT/Packaging/AIDiskKeeper.entitlements}"
[ -f "$ENTITLEMENTS" ] || die "entitlements file not found: $ENTITLEMENTS"

KC_ARGS=()
if [ -n "${KEYCHAIN:-}" ]; then KC_ARGS=(--keychain "$KEYCHAIN"); fi

INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || die "Info.plist not found: $INFO"
EXE_NAME="$(plutil -extract CFBundleExecutable raw -o - "$INFO")" || die "cannot read CFBundleExecutable"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$INFO")" || die "cannot read CFBundleIdentifier"
MAIN_EXE="$APP/Contents/MacOS/$EXE_NAME"
# A placeholder or malformed Sparkle public key would ship an app that can never verify (or never update): refuse to sign it.
if [ "$SIGN_IDENTITY" != "-" ]; then   # ad-hoc (CI smoke test) is never shipped
SU_KEY="$(plutil -extract SUPublicEDKey raw -o - "$INFO" 2>/dev/null || true)"
case "$SU_KEY" in ""|*__*) die "SUPublicEDKey in $INFO is missing or a placeholder; put the real Sparkle public key in Packaging/Info.plist" ;; esac
[ "$(printf '%s' "$SU_KEY" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" = 32 ] || die "SUPublicEDKey is not a 32-byte Ed25519 public key"
fi
[ -n "$BUNDLE_ID" ] || die "could not read CFBundleIdentifier"

# Sparkle.framework carries nested code (Installer/Downloader XPC services, Autoupdate, Updater.app). Each piece is
# re-signed with our identity, hardened runtime and a secure timestamp, innermost first, then the framework itself.
# Sparkle's own signature (a different team) would otherwise fail library validation and Gatekeeper/notarization.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$SPARKLE" ]; then
  echo "==> Signing Sparkle (inside-out)"
  SV="$SPARKLE/Versions/B"
  [ -d "$SV" ] || die "unexpected Sparkle layout (no Versions/B): $SPARKLE"
  sign_one() { # sign_one <path> [extra codesign args...]
    local target="$1"; shift
    [ -e "$target" ] || die "Sparkle component missing: $target"
    echo "    $target"
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" ${KC_ARGS[@]+"${KC_ARGS[@]}"} "$@" "$target" \
      || die "failed to sign $target"
  }
  # The XPC services are only used by sandboxed hosts; they are still signed so the bundle seal and notarization hold.
  sign_one "$SV/XPCServices/Installer.xpc"
  sign_one "$SV/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
  sign_one "$SV/Autoupdate"
  sign_one "$SV/Updater.app"
  sign_one "$SPARKLE"
  codesign --verify --strict --deep --verbose=2 "$SPARKLE" || die "Sparkle signature verification failed"
fi

echo "==> Signing nested code (inside-out)"
while IFS= read -r -d '' f; do
  [ "$f" = "$MAIN_EXE" ] && continue
  case "$f" in "$SPARKLE"/*) continue ;; esac   # already signed above, as bundles
  if file -b "$f" | grep -q "Mach-O"; then
    echo "    $f"
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" ${KC_ARGS[@]+"${KC_ARGS[@]}"} "$f" \
      || die "failed to sign $f"
  fi
done < <(find "$APP/Contents" -type f -perm +111 -print0)

echo "==> Signing bundle ($BUNDLE_ID)"
codesign --force --timestamp --options runtime \
  --entitlements "$ENTITLEMENTS" --identifier "$BUNDLE_ID" \
  --sign "$SIGN_IDENTITY" ${KC_ARGS[@]+"${KC_ARGS[@]}"} "$APP" \
  || die "failed to sign $APP"

echo "==> Verifying"
codesign --verify --strict --deep --verbose=2 "$APP" || die "signature verification failed"
codesign -d --entitlements - --xml "$APP" || true
echo "signed: $APP"
