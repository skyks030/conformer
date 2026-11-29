#!/bin/bash
# Entfernt das Plugin. Benutzerdaten bleiben erhalten, außer mit --purge.
source "$(dirname "$0")/_common.sh"
remove_launchers
rm -rf "$APP_DIR" "$CONFORMER_ROOT/app.previous" "$CONFORMER_ROOT/.staging" "$CONFORMER_ROOT/cache"
c_ok "Plugin entfernt"
if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "$CONFORMER_ROOT"; c_warn "Auch Benutzerdaten gelöscht"
else
  c_info "Benutzerdaten behalten: $USERDATA_DIR  (--purge zum Löschen)"
fi
