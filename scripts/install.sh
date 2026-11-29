#!/bin/bash
# Installiert das Plugin wie ein Endnutzer (Kopie aus dem gebauten ZIP).
#   scripts/install.sh [--restart] [--zip <pfad>]
# Ohne --zip wird über das Release-Gate gebaut (alle Tests müssen bestehen).
# Entfernt eine alte Version (auch Dev-Symlink), lässt userdata unangetastet.
source "$(dirname "$0")/_common.sh"

RESTART=""; ZIP=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --restart) RESTART=1 ;;
    --zip) ZIP="$2"; shift ;;
    *) c_warn "Unbekannte Option: $1"; exit 2 ;;
  esac
  shift
done
if [[ -z "$ZIP" ]]; then
  ZIP="$("$REPO/scripts/build.sh" | tail -1)"
fi
[[ -f "$ZIP" ]] || { c_warn "ZIP nicht gefunden: $ZIP"; exit 1; }
ZVERSION="$(unzip -p "$ZIP" app/VERSION | tr -d '[:space:]')"
mkdir -p "$CONFORMER_ROOT" "$USERDATA_DIR"
[[ -L "$APP_DIR" ]] && rm -f "$APP_DIR" && c_info "Dev-Symlink entfernt"

install_launcher
/bin/bash "$SRC/app/bin/update.sh" "$ZIP" "$CONFORMER_ROOT" "$LAUNCHER" >/dev/null
c_ok "Conformer v$ZVERSION installiert nach $APP_DIR"
c_ok "Benutzerdaten unverändert: $USERDATA_DIR"

if [[ -n "$RESTART" ]]; then "$REPO/scripts/restart-resolve.sh"; fi
