#!/usr/bin/env bash
# Installs Sasa for the current user (no root needed):
#   app      -> $PREFIX/share/sasa/app/
#   CLI      -> $PREFIX/bin/sasa (used by the systemd user timers)
#   launcher -> $PREFIX/share/applications/fr.dkgmgo.sasa.desktop
# PREFIX defaults to ~/.local. Run `./install.sh --uninstall` to remove it.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
prefix="${PREFIX:-$HOME/.local}"
app_dir="$prefix/share/sasa/app"
bin="$prefix/bin/sasa"
desktop="$prefix/share/applications/fr.dkgmgo.sasa.desktop"
icon="$prefix/share/icons/hicolor/scalable/apps/fr.dkgmgo.sasa.svg"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

refresh_menus() {
  command -v update-desktop-database >/dev/null &&
    update-desktop-database -q "$prefix/share/applications" || true
  command -v gtk-update-icon-cache >/dev/null &&
    gtk-update-icon-cache -q -t "$prefix/share/icons/hicolor" || true
}

if [[ "${1:-}" == "--uninstall" ]]; then
  if [[ -e "$unit_dir/sasa-tick.timer" || -e "$unit_dir/sasa-brief.timer" ]]; then
    systemctl --user disable --now sasa-brief.timer sasa-tick.timer 2>/dev/null || true
    rm -f "$unit_dir"/sasa-{brief,tick}.{service,timer}
    systemctl --user daemon-reload || true
  fi
  rm -rf "$prefix/share/sasa"
  rm -f "$bin" "$desktop" "$icon"
  refresh_menus
  echo "Sasa removed. Your synced folder, ~/.config/sasa and the keyring entry were kept."
  exit 0
fi

if [[ $# -gt 0 ]]; then
  echo "Usage: $0 [--uninstall]" >&2
  exit 2
fi

mkdir -p "$(dirname "$app_dir")" "$(dirname "$bin")" "$(dirname "$desktop")" "$(dirname "$icon")"
rm -rf "$app_dir"
cp -r "$here/app" "$app_dir"
install -m 755 "$here/bin/sasa" "$bin"
install -m 644 "$here/fr.dkgmgo.sasa.svg" "$icon"
sed "s|@APP_DIR@|$app_dir|" "$here/fr.dkgmgo.sasa.desktop" >"$desktop"
chmod 644 "$desktop"
refresh_menus

echo "Sasa installed: app in $app_dir, CLI in $bin."
case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) echo "Note: $prefix/bin is not on your PATH." ;;
esac
if [[ -e "$unit_dir/sasa-tick.timer" ]]; then
  echo "Your systemd timers already run $bin, so they use the new version."
else
  echo
  echo "Next: open Sasa from your app menu and choose your synced folder, then run"
  echo "  $bin install-timers"
  echo "and the systemctl commands it prints, for the morning brief and nudges."
fi
