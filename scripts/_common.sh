#!/bin/bash
# Variablen hier werden von den einbindenden Skripten benutzt:
# shellcheck disable=SC2034
# Gemeinsame Pfade/Funktionen für alle Pipeline-Skripte.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO/src"
DIST="$REPO/dist"
VERSION="$(tr -d '[:space:]' < "$SRC/app/VERSION")"

CONFORMER_ROOT="$HOME/Library/Application Support/Conformer"
APP_DIR="$CONFORMER_ROOT/app"
USERDATA_DIR="$CONFORMER_ROOT/userdata"

# Menüordner: Edit = nur auf der Edit-Seite (Timeline), Utility = auf allen Seiten
MENU="${CONFORMER_MENU:-Edit}"
SCRIPTS_DIR="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts"
LAUNCHER="$SCRIPTS_DIR/$MENU/Conformer.lua"

FUSCRIPT="/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript"
BUNDLE_ID="com.blackmagic-design.DaVinciResolve"

c_info() { printf '\033[1;34m▸\033[0m %s\n' "$*" >&2; }
c_ok()   { printf '\033[1;32m✓\033[0m %s\n' "$*" >&2; }
c_warn() { printf '\033[1;33m!\033[0m %s\n' "$*" >&2; }

resolve_running() { pgrep -x Resolve >/dev/null; }

# Führt Lua gegen das laufende Resolve aus (benötigt Einstellungen >
# System > Allgemein > "Externes Scripting verwenden: Lokal").
run_fuscript() {
  local file="$1" timeout="${2:-20}"
  "$FUSCRIPT" -l lua "$file" & local pid=$!
  ( sleep "$timeout"; kill "$pid" 2>/dev/null ) >/dev/null 2>&1 & local killer=$!; disown "$killer" 2>/dev/null || true
  wait "$pid" 2>/dev/null; local rc=$?
  kill "$killer" 2>/dev/null || true
  return $rc
}

remove_launchers() {
  for d in Edit Utility; do rm -f "$SCRIPTS_DIR/$d/Conformer.lua"; done
}

install_launcher() {
  remove_launchers
  mkdir -p "$(dirname "$LAUNCHER")"
  cp "$SRC/Conformer.lua" "$LAUNCHER"
}
