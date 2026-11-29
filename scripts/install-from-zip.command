#!/bin/bash
# Doppelklick-Installer für Endnutzer (liegt im Release-ZIP).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/Library/Application Support/Conformer"
SCRIPTS="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts"
mkdir -p "$ROOT/userdata" "$SCRIPTS/Edit"
rm -rf "$ROOT/app.previous"
[[ -d "$ROOT/app" && ! -L "$ROOT/app" ]] && mv "$ROOT/app" "$ROOT/app.previous"
[[ -L "$ROOT/app" ]] && rm -f "$ROOT/app"
cp -R "$HERE/app" "$ROOT/app"
cp "$HERE/Conformer.lua" "$SCRIPTS/Edit/Conformer.lua"
echo "Conformer $(cat "$ROOT/app/VERSION") installiert."
echo "Bitte DaVinci Resolve neu starten: Workspace > Scripts > Conformer (Edit-Seite)."
