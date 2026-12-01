#!/usr/bin/env bash
# Builds the Linux release tarball: the Flutter app, the `sasa` CLI and
# packaging/linux/install.sh. Usage: tools/package-linux.sh [version]
# Output: build/release/sasa-<version>-linux-x86_64.tar.gz
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-$(sed -n 's/^version: *\([^+]*\).*/\1/p' apps/app/pubspec.yaml)}"
name="sasa-$version-linux-x86_64"
out="build/release"
stage="$out/$name"

flutter pub get
(cd apps/app && flutter build linux --release)

rm -rf "$stage"
mkdir -p "$stage/bin"
cp -r apps/app/build/linux/x64/release/bundle "$stage/app"
dart compile exe apps/cli/bin/sasa.dart -o "$stage/bin/sasa"
cp packaging/linux/install.sh packaging/linux/fr.dkgmgo.sasa.desktop "$stage/"
cp packaging/icon/sasa-icon.svg "$stage/fr.dkgmgo.sasa.svg"

tar -C "$out" -czf "$out/$name.tar.gz" "$name"
echo "$out/$name.tar.gz"
