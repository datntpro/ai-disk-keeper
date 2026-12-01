#!/usr/bin/env bash
# Build, sign, notarize, staple and verify a release on the owner's Mac.
#
# scripts/release-local.sh <version> [--allow-unreviewed]
#   <version>           e.g. 1.0.0 or 1.0.0-rc.1; must match DiskKeeperCore.version and tag v<version>
#   --allow-unreviewed  rc builds only: skip the needs_review == 0 gate (prints a loud warning)
# Reads non-secret settings from Packaging/release.env. Notarization credentials come from the
# keychain profile named there (xcrun notarytool store-credentials). Nothing secret is printed or stored.
# Output: dist/AI-Disk-Keeper-<version>.{zip,dmg} and dist/SHA256SUMS.txt
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

VERSION="" ALLOW_UNREVIEWED=0
for a in "$@"; do
  case "$a" in
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    --allow-unreviewed) ALLOW_UNREVIEWED=1 ;;
    -*) die "unknown option: $a" ;;
    *) [ -z "$VERSION" ] || die "version given twice"; VERSION="$a" ;;
  esac
done
[ -n "$VERSION" ] || die "usage: release-local.sh <version> [--allow-unreviewed] (see -h)"
case "$VERSION" in v*) die "pass the version without the leading v" ;; esac
TAG="v$VERSION"
BASE="${VERSION%%-*}"
if [ "$BASE" != "$VERSION" ]; then IS_RC=1; else IS_RC=0; fi
if [ "$ALLOW_UNREVIEWED" = 1 ] && [ "$IS_RC" = 0 ]; then die "--allow-unreviewed is only permitted for pre-release versions (e.g. 1.0.0-rc.1)"; fi

cd "$(cd "$(dirname "$0")/.." && pwd)"
for t in git gh codesign spctl xcrun ditto hdiutil shasum plutil swift security; do command -v "$t" >/dev/null || die "missing tool: $t"; done

# shellcheck source=/dev/null
source Packaging/release.env
for v in BUNDLE_ID TEAM_ID SIGN_IDENTITY NOTARY_KEYCHAIN_PROFILE; do [ -n "${!v:-}" ] || die "$v missing in Packaging/release.env"; done
export BUNDLE_ID SIGN_IDENTITY NOTARY_KEYCHAIN_PROFILE
# Credentials must come only from the keychain profile; drop any other notary auth from the environment.
unset NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER NOTARY_APPLE_ID NOTARY_APP_PASSWORD NOTARY_TEAM_ID

echo "==> Preflight for $TAG"
[ -z "$(git status --porcelain)" ] || die "working tree is not clean"
SHA="$(git rev-parse HEAD)"
TAG_SHA="$(git rev-parse -q --verify "refs/tags/$TAG^{commit}")" || die "tag $TAG does not exist locally"
[ "$TAG_SHA" = "$SHA" ] || die "HEAD ($SHA) is not at tag $TAG ($TAG_SHA); run: git checkout $TAG"
# The tag must also be pushed and identical on origin (the final gh release create needs it).
REMOTE_SHA="$(git ls-remote origin "refs/tags/$TAG^{}" | cut -f1)"
[ -n "$REMOTE_SHA" ] || REMOTE_SHA="$(git ls-remote origin "refs/tags/$TAG" | cut -f1)"
[ -n "$REMOTE_SHA" ] || die "tag $TAG is not on origin; run: git push origin $TAG"
[ "$REMOTE_SHA" = "$SHA" ] || die "origin tag $TAG points at $REMOTE_SHA, not HEAD ($SHA)"
CORE_VERSION="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' Sources/DiskKeeperCore/DiskKeeperCore.swift | head -1)"
[ "$CORE_VERSION" = "$BASE" ] || die "DiskKeeperCore.version is $CORE_VERSION, expected $BASE"

# CI must be green on this exact commit.
CI_CONCLUSION="$(gh run list --workflow ci.yml --commit "$SHA" --status completed --limit 1 --json conclusion --jq '.[0].conclusion // ""')"
[ "$CI_CONCLUSION" = "success" ] || die "CI is not green on $SHA (latest completed ci.yml conclusion: '${CI_CONCLUSION:-none}')"
echo "CI green on $SHA"

# Localization gate: every string reviewed.
NEEDS_REVIEW="$(grep -c '"state" : "needs_review"' Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings || true)"
if [ "$NEEDS_REVIEW" != 0 ]; then
  if [ "$ALLOW_UNREVIEWED" = 1 ]; then
    echo "################################################################" >&2
    echo "# WARNING: $NEEDS_REVIEW strings are still needs_review." >&2
    echo "# Building $TAG anyway because --allow-unreviewed was given." >&2
    echo "# DO NOT ship this build as a final release." >&2
    echo "################################################################" >&2
  else
    die "$NEEDS_REVIEW localization strings are needs_review (must be 0; rc builds may pass --allow-unreviewed)"
  fi
fi
security find-identity -v -p codesigning | grep -qF "$SIGN_IDENTITY" || die "signing identity not found in keychain: $SIGN_IDENTITY"

OUT=dist
APP="$OUT/AI Disk Keeper.app"
ZIP="$OUT/AI-Disk-Keeper-$VERSION.zip"
DMG="$OUT/AI-Disk-Keeper-$VERSION.dmg"
rm -rf "$OUT"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
MNT="$WORK/mnt"
cleanup() { hdiutil detach "$MNT" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

echo "==> Build (release, universal)"
BUILD_NUMBER="$(git rev-list --count HEAD)" VERSION="$BASE" ./scripts/make-app.sh --config release --universal --output "$OUT"

echo "==> Sign app"
./scripts/sign-app.sh "$APP"

echo "==> Notarize and staple app"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/notarize-app.zip"
./scripts/notarize.sh "$WORK/notarize-app.zip"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> DMG (signed), notarize and staple"
./scripts/make-dmg.sh "$APP" "$DMG"
./scripts/notarize.sh "$DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "==> Verify (same checks as release.yml, plus entitlements and team)"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvv "$APP" > "$WORK/cs.txt" 2>&1
grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' "$WORK/cs.txt" || die "hardened runtime flag missing"
grep -q 'Authority=Developer ID Application' "$WORK/cs.txt" || die "not signed with Developer ID Application"
grep -q "^TeamIdentifier=$TEAM_ID\$" "$WORK/cs.txt" || die "TeamIdentifier is not $TEAM_ID"
spctl --assess --type execute -vv "$APP" > "$WORK/spctl-app.txt" 2>&1 || true
cat "$WORK/spctl-app.txt"
grep -q 'source=Notarized Developer ID' "$WORK/spctl-app.txt" || die "app is not accepted as Notarized Developer ID"
spctl --assess --type open --context context:primary-signature -vv "$DMG" > "$WORK/spctl-dmg.txt" 2>&1 || true
cat "$WORK/spctl-dmg.txt"
grep -q 'source=Notarized Developer ID' "$WORK/spctl-dmg.txt" || die "dmg is not accepted as Notarized Developer ID"
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"

# Entitlements must be exactly the empty dict (docs/RELEASING.md section 6).
codesign -d --entitlements - --xml "$APP" > "$WORK/ent.raw" 2> "$WORK/ent.err" || die "codesign could not read entitlements: $(cat "$WORK/ent.err")"
if [ -s "$WORK/ent.raw" ]; then
  # Fail closed: output that does not parse, or is not exactly {}, aborts the release.
  plutil -convert json -o "$WORK/ent.json" "$WORK/ent.raw" || die "cannot parse entitlements"
  [ "$(tr -d '[:space:]' < "$WORK/ent.json")" = "{}" ] || die "entitlements are not an empty dict: $(cat "$WORK/ent.json")"
fi
echo "entitlements: empty dict"

mkdir -p "$MNT"
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
"$MNT/AI Disk Keeper.app/Contents/MacOS/AIDiskKeeper" --verify-resources
hdiutil detach "$MNT" >/dev/null

echo "==> Checksums"
( cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt && cat SHA256SUMS.txt )

echo "==> Done: $TAG built, notarized and verified in $OUT/"
echo "Next: test the DMG on a clean machine, then: gh release create $TAG $OUT/*.dmg $OUT/*.zip $OUT/SHA256SUMS.txt --draft"
