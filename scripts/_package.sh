#!/bin/bash
# Reines Packen OHNE Tests (intern; wird von build.sh und den Tests benutzt).
#   _package.sh [quell-src-ordner] [ausgabe-ordner]   -> gibt ZIP-Pfad aus
source "$(dirname "$0")/_common.sh"

PSRC="${1:-$SRC}"
OUT="${2:-$DIST}"
PVERSION="$(tr -d '[:space:]' < "$PSRC/app/VERSION")"

# GPU-Engine und mitgeliefertes ffmpeg (LGPL) müssen als Universal Binary
# (Apple Silicon + Intel) im Paket liegen – fehlende/veraltete werden neu gebaut.
if [[ "$PSRC" == "$SRC" ]]; then
  "$REPO/scripts/build-engine.sh" --if-missing >&2
  "$REPO/scripts/build-ffmpeg.sh" --if-missing >&2
fi
for b in conformer-engine ffmpeg; do
  lipo "$PSRC/app/bin/$b" -verify_arch arm64 x86_64 2>/dev/null \
    || { c_warn "$b ist kein Universal Binary (arm64 + x86_64) – make engine / make ffmpeg"; exit 1; }
done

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
