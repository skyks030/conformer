#!/bin/bash
# Stufe 4: Installation/Update/Deinstallation in einem isolierten Fake-HOME.
# Fasst NIE die echte Installation an.
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
source "$REPO/tests/lib/assert.sh"
TMP="$(mktemp -d -t conformer_inst)"; trap 'rm -rf "$TMP"' EXIT
VERSION="$(tr -d '[:space:]' < "$REPO/src/app/VERSION")"
FUSCRIPT="/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript"

# Pakete: aktuelle Version + künstliche neue Version 99.0.0 + kaputte Varianten
ZIP="$("$REPO/scripts/_package.sh" "$REPO/src" "$TMP/pk" 2>/dev/null)"
cp -R "$REPO/src" "$TMP/src_new"; echo "99.0.0" > "$TMP/src_new/app/VERSION"
echo "-- neuer Launcher" >> "$TMP/src_new/Conformer.lua"
ZIP_NEW="$("$REPO/scripts/_package.sh" "$TMP/src_new" "$TMP/pk" 2>/dev/null)"
cp -R "$REPO/src" "$TMP/src_bad"; rm "$TMP/src_bad/app/main.lua"
ZIP_NOMAIN="$("$REPO/scripts/_package.sh" "$TMP/src_bad" "$TMP/pkbad" 2>/dev/null)"
printf 'PK\003\004 kaputt' > "$TMP/garbage.zip"

newhome() {  # frisches Fake-HOME, Pfad mit Leerzeichen UND Apostroph
  H="$TMP/home $1 it's"; rm -rf "$H"; mkdir -p "$H"
  ROOT="$H/Library/Application Support/Conformer"
  SCR="$H/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts"
}
seed_userdata() {
  mkdir -p "$ROOT/userdata"
  printf '{\n  ["skip_version"] = "1.0.0",\n}\n' > "$ROOT/userdata/settings.lua"
  printf 'eigene Notizen äöü\n' > "$ROOT/userdata/notes.txt"
  mkdir -p "$ROOT/userdata/sub dir"; head -c 50000 /dev/urandom > "$ROOT/userdata/sub dir/blob.bin"
}
inst() { HOME="$H" "$REPO/scripts/install.sh" --zip "$1" >/dev/null 2>&1; }
# Hilfsfunktionen (Pfade als Argumente – sicher bei Leerzeichen/Apostrophen)
is_real_dir()   { [[ -d "$1" && ! -L "$1" ]]; }
ver_of()        { tr -d '[:space:]' < "$1/VERSION"; }
ver_is()        { [[ "$(ver_of "$1")" == "$2" ]]; }
has_text()      { grep -q -- "$2" "$1"; }
inst_menu()     { HOME="$H" CONFORMER_MENU="$1" "$REPO/scripts/install.sh" --zip "$2" >/dev/null 2>&1; }
upd()           { bash "$ROOT/app/bin/update.sh" "$@" >/dev/null 2>&1; }
upd_twice()     { upd "$ZIP" "$ROOT" "" && ver_is "$ROOT/app.previous" "99.0.0"; }
upd_msg()       { bash "$ROOT/app/bin/update.sh" "$1" "$ROOT" "" 2>&1 | grep -q -- "$2"; }
devlink()       { HOME="$H" "$REPO/scripts/dev-link.sh" >/dev/null 2>&1; }
devlink_again() { devlink && [[ -L "$ROOT/app" ]]; }
dev_refused()   { bash "$REPO/src/app/bin/update.sh" "$ZIP_NEW" "$ROOT" "" >/dev/null 2>&1; [[ $? -eq 3 ]]; }
dev_intact()    { [[ -L "$ROOT/app" ]] && ver_is "$REPO/src/app" "$VERSION"; }
inst_over_dev() { inst "$ZIP" && is_real_dir "$ROOT/app"; }
uninst()        { HOME="$H" "$REPO/scripts/uninstall.sh" "$@" >/dev/null 2>&1; }
purge()         { uninst --purge && [[ ! -e "$ROOT" ]]; }
foreign_kept()  { mkdir -p "$SCR/Edit" && echo x > "$SCR/Edit/Fremd.lua" && uninst; [[ -f "$SCR/Edit/Fremd.lua" ]]; }
enduser()       { HOME="$H" "$TMP/unz/Install Conformer.command" >/dev/null 2>&1; }

suite "Erstinstallation (install.sh)"
newhome a
it "install.sh läuft" inst "$ZIP"
it "app/main.lua installiert" assert_file "$ROOT/app/main.lua"
it "app ist echter Ordner (kein Symlink)" is_real_dir "$ROOT/app"
it "VERSION = $VERSION" assert_eq "$(cat "$ROOT/app/VERSION" | tr -d '[:space:]')" "$VERSION"
it "Launcher in Scripts/Edit" assert_file "$SCR/Edit/Conformer.lua"
it "kein Launcher in Utility" assert_no_file "$SCR/Utility/Conformer.lua"
it "userdata-Ordner angelegt" assert_dir "$ROOT/userdata"
it "Updater-Skripte ausführbar" assert_exec "$ROOT/app/bin/update.sh"
it "kein .staging übrig" assert_no_file "$ROOT/.staging"

suite "Menü-Ort konfigurierbar"
it "CONFORMER_MENU=Utility" inst_menu Utility "$ZIP"
it "Launcher jetzt in Utility" assert_file "$SCR/Utility/Conformer.lua"
it "alter Launcher in Edit entfernt (keine Dubletten)" assert_no_file "$SCR/Edit/Conformer.lua"

suite "Update erhält Benutzerdaten"
newhome b; inst "$ZIP"; seed_userdata
BEFORE="$(tree_hash "$ROOT/userdata")"
it "update.sh auf 99.0.0" upd "$ZIP_NEW" "$ROOT" "$SCR/Edit/Conformer.lua"
it "neue Version aktiv" assert_eq "$(tr -d '[:space:]' < "$ROOT/app/VERSION")" "99.0.0"
it "userdata bit-identisch" assert_eq "$(tree_hash "$ROOT/userdata")" "$BEFORE"
it "Vorversion als app.previous gesichert" assert_eq "$(tr -d '[:space:]' < "$ROOT/app.previous/VERSION")" "$VERSION"
it "Launcher aktualisiert (Inhalt geändert)" has_text "$SCR/Edit/Conformer.lua" "neuer Launcher"
it "kein .staging übrig" assert_no_file "$ROOT/.staging"
it "zweites Update ersetzt app.previous" upd_twice
it "userdata nach 2 Updates identisch" assert_eq "$(tree_hash "$ROOT/userdata")" "$BEFORE"
it "install.sh (Neuinstallation) läuft" inst "$ZIP_NEW"
it "userdata nach Neuinstallation identisch" assert_eq "$(tree_hash "$ROOT/userdata")" "$BEFORE"

suite "Launcher unverändert lassen, wenn identisch"
newhome c; inst "$ZIP"
touch -t 202001010000 "$SCR/Edit/Conformer.lua"; M1="$(stat -f %m "$SCR/Edit/Conformer.lua")"
bash "$ROOT/app/bin/update.sh" "$ZIP" "$ROOT" "$SCR/Edit/Conformer.lua" >/dev/null
it "mtime unverändert" assert_eq "$(stat -f %m "$SCR/Edit/Conformer.lua")" "$M1"

suite "Fehlerhafte Updates verändern nichts"
newhome d; inst "$ZIP"; seed_userdata
APP_BEFORE="$(tree_hash "$ROOT/app")"; UD_BEFORE="$(tree_hash "$ROOT/userdata")"
it "kaputtes ZIP -> Fehler" assert_fails bash "$ROOT/app/bin/update.sh" "$TMP/garbage.zip" "$ROOT" ""
it "  app unverändert" assert_eq "$(tree_hash "$ROOT/app")" "$APP_BEFORE"
it "ZIP ohne main.lua -> Fehler" assert_fails bash "$ROOT/app/bin/update.sh" "$ZIP_NOMAIN" "$ROOT" ""
it "  Fehlermeldung nennt fehlende Datei" upd_msg "$ZIP_NOMAIN" "app/main.lua fehlt"
it "  app unverändert" assert_eq "$(tree_hash "$ROOT/app")" "$APP_BEFORE"
it "nicht existierende Datei -> Fehler" assert_fails bash "$ROOT/app/bin/update.sh" "$TMP/gibtsnicht.zip" "$ROOT" ""
it "nicht erreichbare URL -> Fehler" assert_fails bash "$ROOT/app/bin/update.sh" "http://127.0.0.1:1/x.zip" "$ROOT" ""
it "  app unverändert" assert_eq "$(tree_hash "$ROOT/app")" "$APP_BEFORE"
it "  userdata unverändert" assert_eq "$(tree_hash "$ROOT/userdata")" "$UD_BEFORE"
it "  kein .staging übrig" assert_no_file "$ROOT/.staging"
it "ohne Argumente -> Fehler" assert_fails bash "$ROOT/app/bin/update.sh"

suite "Dev-Modus (dev-link.sh)"
newhome e; inst "$ZIP"; seed_userdata; UD_BEFORE="$(tree_hash "$ROOT/userdata")"
it "dev-link.sh läuft" devlink
it "app ist Symlink aufs Repo" assert_eq "$(readlink "$ROOT/app")" "$REPO/src/app"
it "Release-Version gesichert" assert_file "$ROOT/app.release-backup/main.lua"
it "Launcher vorhanden" assert_file "$SCR/Edit/Conformer.lua"
it "dev-link.sh ist wiederholbar" devlink_again
it "update.sh verweigert Dev-Symlink (Exit 3)" dev_refused
it "  Symlink intakt, Repo unberührt" dev_intact
it "install.sh ersetzt Dev-Symlink durch Kopie" inst_over_dev
it "userdata über Dev-Wechsel erhalten" assert_eq "$(tree_hash "$ROOT/userdata")" "$UD_BEFORE"

suite "Deinstallation"
newhome f; inst "$ZIP"; seed_userdata; UD_BEFORE="$(tree_hash "$ROOT/userdata")"
mkdir -p "$SCR/Utility"; cp "$SCR/Edit/Conformer.lua" "$SCR/Utility/"
it "uninstall.sh läuft" uninst
it "app entfernt" assert_no_file "$ROOT/app"
it "Launcher in Edit entfernt" assert_no_file "$SCR/Edit/Conformer.lua"
it "Launcher in Utility entfernt" assert_no_file "$SCR/Utility/Conformer.lua"
it "userdata behalten" assert_eq "$(tree_hash "$ROOT/userdata")" "$UD_BEFORE"
it "uninstall.sh ist wiederholbar" uninst
it "--purge löscht alles" purge
it "andere Resolve-Skripte bleiben unberührt" foreign_kept

suite "Endnutzer-Installer (Install Conformer.command)"
newhome g; mkdir -p "$TMP/unz"; /usr/bin/ditto -x -k "$ZIP" "$TMP/unz"
it "Installer läuft" enduser
it "app installiert" assert_file "$ROOT/app/main.lua"
it "Launcher installiert" assert_file "$SCR/Edit/Conformer.lua"
seed_userdata; UD_BEFORE="$(tree_hash "$ROOT/userdata")"
it "erneuter Lauf (Update) klappt" enduser
it "userdata erhalten" assert_eq "$(tree_hash "$ROOT/userdata")" "$UD_BEFORE"
it "app.previous angelegt" assert_dir "$ROOT/app.previous"

suite "Resolve-Neustart-Helfer (relaunch_resolve.sh, simuliert)"
R="$REPO/src/app/bin/relaunch_resolve.sh"
it "startet neu, wenn Prozess weg ist" bash -c "out=\$(CONFORMER_PROC_NAME=gibtsnicht_xyz CONFORMER_OPEN_CMD=echo CONFORMER_RELAUNCH_DELAY=0 bash '$R'); [[ \"\$out\" == '-b com.blackmagic-design.DaVinciResolve' ]]"
it "startet NICHT, wenn Prozess nicht endet" bash -c "CONFORMER_PROC_NAME=launchd CONFORMER_OPEN_CMD=false CONFORMER_WAIT_STEPS=2 bash '$R' 2>/dev/null; [[ \$? -eq 1 ]]"

suite "Launcher (Conformer.lua) mit Stub-Plugin"
if [[ -x "$FUSCRIPT" ]]; then
  newhome h; mkdir -p "$ROOT/app"
  L="$REPO/src/Conformer.lua"
  runl() { (HOME="$H" CONFORMER_HEADLESS=1 "$FUSCRIPT" -l lua "$L" 2>&1 & p=$!; sleep 10; kill $p 2>/dev/null) | grep -v '^$'; }
  OUT="$(rm -rf "$ROOT/app"; runl)"
  it "fehlendes Plugin -> verständliche Meldung" assert_contains "$OUT" "Plugin-Code nicht gefunden"
  mkdir -p "$ROOT/app"
  cat > "$ROOT/app/main.lua" <<'LUA'
local ctx = ...
print("STUB root=" .. ctx.root .. " reloads=" .. ctx.reloads .. " launcher=" .. tostring(ctx.launcher))
if ctx.reloads < 2 then return "reload" end
return "quit"
LUA
  OUT="$(runl)"
  it "ctx.root zeigt auf Application Support/Conformer" assert_contains "$OUT" "root=$H/Library/Application Support/Conformer"
  it "ctx.launcher ist eigener Pfad" assert_contains "$OUT" "launcher=$L"
  it "Reload-Schleife: 3 Durchläufe" assert_eq "$(grep -c '^STUB' <<<"$OUT")" "3"
  it "Reload-Zähler steigt" assert_contains "$OUT" "reloads=2"
  echo 'error("absichtlicher Testfehler")' > "$ROOT/app/main.lua"
  OUT="$(runl)"
  it "Laufzeitfehler wird abgefangen + mit Traceback gemeldet" bash -c "grep -q 'absichtlicher Testfehler' <<<\"\$1\" && grep -q 'stack traceback' <<<\"\$1\"" _ "$OUT"
  echo 'das ist kein lua (' > "$ROOT/app/main.lua"
  OUT="$(runl)"
  it "Syntaxfehler im Plugin wird gemeldet" assert_contains "$OUT" "fehlerhaft"
else
  skip "Launcher-Tests" "fuscript nicht gefunden"
fi

report
