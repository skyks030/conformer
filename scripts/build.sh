#!/bin/bash
# RELEASE-GATE: führt die komplette Testreihe aus. Nur wenn ALLE Tests
# bestehen, wird dist/conformer-v<VERSION>.zip gebaut.
source "$(dirname "$0")/_common.sh"

c_info "Conformer v$VERSION – starte vollständige Testreihe vor dem Build"
if ! "$REPO/scripts/test.sh" --all >&2; then
  c_warn "BUILD ABGEBROCHEN: Tests fehlgeschlagen (Bericht: dist/test-report.txt)"
  exit 1
fi
ZIP="$("$REPO/scripts/_package.sh")"
# Endkontrolle des tatsächlich ausgelieferten Pakets
CHECK="$(mktemp -d)"; trap 'rm -rf "$CHECK"' EXIT
/usr/bin/ditto -x -k "$ZIP" "$CHECK"
[[ "$(tr -d '[:space:]' < "$CHECK/app/VERSION")" == "$VERSION" ]] || { c_warn "Paket-Version stimmt nicht"; exit 1; }
cmp -s "$CHECK/Conformer.lua" "$SRC/Conformer.lua" || { c_warn "Launcher im Paket weicht ab"; exit 1; }
shasum -a 256 "$ZIP" | awk '{print $1}' > "$ZIP.sha256"
c_ok "Gebaut: $ZIP"
c_ok "SHA-256: $(cat "$ZIP.sha256")"
echo "$ZIP"
