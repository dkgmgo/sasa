#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

svg=packaging/icon/sasa-icon.svg
res=apps/app/android/app/src/main/res
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  density="${pair%%:*}"
  size="${pair##*:}"
  rsvg-convert -w "$size" -h "$size" "$svg" -o "$res/mipmap-$density/ic_launcher.png"
done
echo "Launcher PNGs written to $res/mipmap-*/ic_launcher.png"
