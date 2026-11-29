#!/bin/bash
# Speichert das aktuelle Projekt, beendet DaVinci Resolve sauber und startet es neu.
source "$(dirname "$0")/_common.sh"

if resolve_running; then
  c_info "Speichere Projekt und beende Resolve …"
  TMP="$(mktemp -t conformer).lua"
  cat > "$TMP" <<'LUA'
local r = Resolve and Resolve() or bmd.scriptapp("Resolve")
if r then
  local pm = r:GetProjectManager()
  if pm and pm:GetCurrentProject() then print("save:", pm:SaveProject()) end
  r:Quit()
end
LUA
  run_fuscript "$TMP" 15 >/dev/null 2>&1 || true
  rm -f "$TMP"
  for _ in $(seq 1 60); do resolve_running || break; sleep 0.5; done
  if resolve_running; then
    c_warn "Scripting-Quit hat nicht funktioniert – versuche AppleScript"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" || true
    for _ in $(seq 1 120); do resolve_running || break; sleep 0.5; done
  fi
  resolve_running && { c_warn "Resolve läuft noch (Dialog offen?). Abbruch."; exit 1; }
  c_ok "Resolve beendet"
  sleep 1
fi
c_info "Starte DaVinci Resolve …"
open -b "$BUNDLE_ID"
c_ok "Gestartet"
