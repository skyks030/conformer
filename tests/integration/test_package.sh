#!/bin/bash
# Stufe 3: Paket-Tests – baut das ZIP in ein Temp-Verzeichnis und prüft es.
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
source "$REPO/tests/lib/assert.sh"
TMP="$(mktemp -d -t conformer_pkg)"; trap 'rm -rf "$TMP"' EXIT
VERSION="$(tr -d '[:space:]' < "$REPO/src/app/VERSION")"

suite "Paket bauen"
ZIP="$("$REPO/scripts/_package.sh" "$REPO/src" "$TMP/out" 2>/dev/null)"
it "ZIP erzeugt" assert_file "$ZIP"
it "Dateiname conformer-v$VERSION.zip" assert_eq "$(basename "$ZIP")" "conformer-v$VERSION.zip"
it "ZIP-Integrität (unzip -t)" unzip -tq "$ZIP"
it "ZIP kleiner als 20 MB" bash -c "[[ \$(stat -f%z '$ZIP') -lt 20971520 ]]"

suite "Paketinhalt"
LIST="$(unzip -Z1 "$ZIP" | grep -v '/$' | sort)"
for f in Conformer.lua "Install Conformer.command" app/main.lua app/VERSION app/config.lua \
         app/lib/util.lua app/lib/storage.lua app/lib/updater.lua app/lib/conform/engine.lua \
         app/ui/main_window.lua app/bin/update.sh app/bin/relaunch_resolve.sh \
         app/bin/ffmpeg app/bin/conformer-engine app/licenses/ffmpeg-LGPL-2.1.txt app/licenses/ffmpeg-BUILD.txt; do
  it "enthält $f" bash -c "grep -qxF '$f' <<<\"\$1\"" _ "$LIST"
done
EXPECTED="$( (cd "$REPO/src" && find app -type f ! -name .DS_Store; echo Conformer.lua; echo "Install Conformer.command") | sort)"
it "enthält genau die erwarteten Dateien (nichts extra, nichts fehlt)" assert_eq "$LIST" "$EXPECTED"
for bad in .DS_Store __MACOSX .git tests/ dist/ userdata .tmp ._; do
  it "enthält kein '$bad'" bash -c "! grep -qF -- '$bad' <<<\"\$1\"" _ "$LIST"
done

suite "Entpacktes Paket"
/usr/bin/ditto -x -k "$ZIP" "$TMP/x"
it "VERSION im Paket = $VERSION" assert_eq "$(tr -d '[:space:]' < "$TMP/x/app/VERSION")" "$VERSION"
it "Launcher identisch mit Quelle" cmp -s "$TMP/x/Conformer.lua" "$REPO/src/Conformer.lua"
it "app/ identisch mit Quelle" diff -r -x .DS_Store "$TMP/x/app" "$REPO/src/app"
for f in "$TMP"/x/app/bin/*.sh "$TMP/x/Install Conformer.command"; do
  it "ausführbar nach Entpacken: $(basename "$f")" assert_exec "$f"
done

suite "Reproduzierbarkeit & Robustheit"
ZIP2="$("$REPO/scripts/_package.sh" "$REPO/src" "$TMP/out2" 2>/dev/null)"
/usr/bin/ditto -x -k "$ZIP2" "$TMP/x2"
it "zweiter Build liefert identischen Inhalt" assert_eq "$(tree_hash "$TMP/x")" "$(tree_hash "$TMP/x2")"
cp -R "$REPO/src" "$TMP/dirty"
touch "$TMP/dirty/app/.DS_Store" "$TMP/dirty/app/lib/._util.lua" "$TMP/dirty/app/x.tmp"
ZIP3="$("$REPO/scripts/_package.sh" "$TMP/dirty" "$TMP/out3" 2>/dev/null)"
it "Müll-Dateien (.DS_Store, ._*, *.tmp) werden ausgeschlossen" bash -c "! unzip -Z1 '$ZIP3' | grep -qE '\.DS_Store|/\._|\.tmp$'"
echo "7.7.7" > "$TMP/dirty/app/VERSION"
ZIP4="$("$REPO/scripts/_package.sh" "$TMP/dirty" "$TMP/out4" 2>/dev/null)"
it "Version aus Quellbaum bestimmt ZIP-Namen" assert_eq "$(basename "$ZIP4")" "conformer-v7.7.7.zip"

report
