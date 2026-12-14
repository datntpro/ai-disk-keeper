#!/usr/bin/env bash
# Renders the MSIX tile/logo PNGs from Packaging/Icon/strata-mark.svg (needs rsvg-convert).
# Output: windows/src/DiskKeeperApp/Assets/. Re-run only when the mark changes; the PNGs are committed.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
svg="$root/Packaging/Icon/strata-mark.svg"
out="$root/windows/src/DiskKeeperApp/Assets"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out"

square() { rsvg-convert -w "$2" -h "$2" "$svg" -o "$out/$1.png"; }
# Wide/splash: the mark centred on a transparent canvas, mark height = 80% of canvas height.
canvas() { # name w h
  local m=$(( $3 * 80 / 100 )) x y
  x=$(( ($2 - m) / 2 )); y=$(( ($3 - m) / 2 ))
  rsvg-convert -w "$m" -h "$m" "$svg" -o "$tmp/m.png"
  local b64; b64="$(base64 < "$tmp/m.png" | tr -d '\n')"
  cat > "$tmp/c.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="$2" height="$3" viewBox="0 0 $2 $3">
  <image x="$x" y="$y" width="$m" height="$m" xlink:href="data:image/png;base64,$b64"/>
</svg>
SVG
  rsvg-convert "$tmp/c.svg" -o "$out/$1.png"
}

for s in 100:1 200:2; do
  sc="${s%%:*}"; k="${s##*:}"
  square "Square44x44Logo.scale-$sc"  $(( 44 * k ))
  square "Square150x150Logo.scale-$sc" $(( 150 * k ))
  square "StoreLogo.scale-$sc"        $(( 50 * k ))
  canvas "Wide310x150Logo.scale-$sc"  $(( 310 * k )) $(( 150 * k ))
  canvas "SplashScreen.scale-$sc"     $(( 620 * k )) $(( 300 * k ))
done
# Unplated taskbar/start-menu variant (list icon without the tile plate background colour).
square "Square44x44Logo.targetsize-44_altform-unplated" 44
square "Square44x44Logo.targetsize-256_altform-unplated" 256
