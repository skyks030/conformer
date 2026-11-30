#!/bin/bash
# DEV-MODUS: verlinkt app/ direkt auf das Repo. Jede gespeicherte Änderung
# wird vom offenen Plugin-Fenster in ~1 s automatisch neu geladen.
source "$(dirname "$0")/_common.sh"

mkdir -p "$CONFORMER_ROOT" "$USERDATA_DIR"
if [[ -e "$APP_DIR" && ! -L "$APP_DIR" ]]; then
  rm -rf "$CONFORMER_ROOT/app.release-backup"
  mv "$APP_DIR" "$CONFORMER_ROOT/app.release-backup"
  c_info "Installierte Release-Version gesichert: app.release-backup"
fi
rm -f "$APP_DIR"
ln -s "$SRC/app" "$APP_DIR"
chmod +x "$SRC/app/bin/"*.sh
install_launcher
"$REPO/scripts/build-engine.sh" --if-missing
"$REPO/scripts/build-ffmpeg.sh" --if-missing

c_ok "Dev-Modus aktiv: $APP_DIR -> $SRC/app"
c_ok "Launcher: $LAUNCHER"
if [[ "${1:-}" == "--restart" ]]; then "$REPO/scripts/restart-resolve.sh"; fi
echo
echo "In Resolve: Workspace > Scripts > Conformer (Edit-Seite)."
echo "Neue Launcher werden erst nach einem Resolve-Neustart im Menü angezeigt (einmalig)."
