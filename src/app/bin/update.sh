#!/bin/bash
# Conformer-Updater. Wird vom Plugin (aus einer Kopie in cache/) aufgerufen.
#   update.sh <zip-url-oder-lokaler-pfad> <conformer-root> [launcher-pfad]
# Ersetzt NUR <root>/app (und optional den Launcher). <root>/userdata bleibt unberührt.
set -euo pipefail

SRC="$1"
ROOT="$2"
LAUNCHER="${3:-}"
STAGE="$ROOT/.staging"

rm -rf "$STAGE"
mkdir -p "$STAGE"
trap 'rm -rf "$STAGE"' EXIT

if [[ "$SRC" == http* ]]; then
  echo "Lade $SRC"
  curl -fsSL --max-time 300 -H 'User-Agent: Conformer-Updater' -o "$STAGE/update.zip" "$SRC"
else
  cp "$SRC" "$STAGE/update.zip"
fi

/usr/bin/ditto -x -k "$STAGE/update.zip" "$STAGE/x"

# Plausibilitätsprüfung, bevor irgendetwas ersetzt wird
for f in app/main.lua app/VERSION Conformer.lua; do
  [[ -f "$STAGE/x/$f" ]] || { echo "Ungültiges Update-Paket: $f fehlt"; exit 2; }
done
NEW_VERSION="$(tr -d '[:space:]' < "$STAGE/x/app/VERSION")"

if [[ -L "$ROOT/app" ]]; then
  echo "app/ ist ein Symlink (Dev-Modus) – Abbruch."; exit 3
fi

# Austausch: alte Version als app.previous behalten (Rollback möglich)
rm -rf "$ROOT/app.previous"
[[ -d "$ROOT/app" ]] && mv "$ROOT/app" "$ROOT/app.previous"
mv "$STAGE/x/app" "$ROOT/app"
chmod +x "$ROOT/app/bin/"*.sh 2>/dev/null || true

# Launcher aktualisieren (nur wenn sich der Inhalt geändert hat)
if [[ -n "$LAUNCHER" && -f "$LAUNCHER" ]] && ! cmp -s "$STAGE/x/Conformer.lua" "$LAUNCHER"; then
  cp "$STAGE/x/Conformer.lua" "$LAUNCHER"
fi

echo "OK $NEW_VERSION"
