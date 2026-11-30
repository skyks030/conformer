#!/bin/bash
# Reines Packen OHNE Tests (intern; wird von build.sh und den Tests benutzt).
#   _package.sh [quell-src-ordner] [ausgabe-ordner]   -> gibt ZIP-Pfad aus
source "$(dirname "$0")/_common.sh"

PSRC="${1:-$SRC}"
OUT="${2:-$DIST}"
PVERSION="$(tr -d '[:space:]' < "$PSRC/app/VERSION")"

# GPU-Engine muss im Paket liegen
[[ -x "$PSRC/app/bin/conformer-engine" ]] || "$REPO/scripts/build-engine.sh" >&2
# Mitgeliefertes ffmpeg (LGPL, aus dem Quellcode gebaut)
[[ -x "$PSRC/app/bin/ffmpeg" ]] || "$REPO/scripts/build-ffmpeg.sh" >&2

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$OUT" "$STAGE/pkg"
cp "$PSRC/Conformer.lua" "$STAGE/pkg/"
rsync -a --exclude '.DS_Store' --exclude '*.tmp' --exclude '._*' "$PSRC/app/" "$STAGE/pkg/app/"
cp "$REPO/scripts/install-from-zip.command" "$STAGE/pkg/Install Conformer.command"
chmod +x "$STAGE/pkg/app/bin/"*.sh "$STAGE/pkg/Install Conformer.command"

ZIP="$OUT/conformer-v$PVERSION.zip"
rm -f "$ZIP"
(cd "$STAGE/pkg" && /usr/bin/ditto -c -k --norsrc --noextattr . "$ZIP")
echo "$ZIP"
