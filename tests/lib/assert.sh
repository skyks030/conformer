#!/bin/bash
# Mini-Testframework für Bash-Suiten. Ausgabe kompatibel mit tests/run.lua.
PASSED=0; FAILED=0; SKIPPED=0; FAILURES=()
SUITE=""

suite() { SUITE="$1"; printf '\n  ## %s\n' "$1"; }

# it "name" befehl...   -> ok wenn Befehl Exit 0 liefert
it() {
  local name="$1"; shift
  local out
  if out="$("$@" 2>&1)"; then
    PASSED=$((PASSED + 1)); printf '    ok    %s\n' "$name"
  else
    FAILED=$((FAILED + 1)); FAILURES+=("$SUITE › $name")
    printf '    FAIL  %s\n' "$name"
    [[ -n "$out" ]] && printf '%s\n' "$out" | tail -15 | sed 's/^/          /'
  fi
}
skip() { SKIPPED=$((SKIPPED + 1)); printf '    skip  %s  (%s)\n' "$1" "$2"; }

# Assertions (geben Exit-Code zurück, für it-Blöcke)
assert_eq()      { [[ "$1" == "$2" ]] || { echo "erwartet '$2', bekam '$1'"; return 1; }; }
assert_file()    { [[ -f "$1" ]] || { echo "Datei fehlt: $1"; return 1; }; }
assert_no_file() { [[ ! -e "$1" ]] || { echo "sollte nicht existieren: $1"; return 1; }; }
assert_dir()     { [[ -d "$1" ]] || { echo "Ordner fehlt: $1"; return 1; }; }
assert_link()    { [[ -L "$1" ]] || { echo "kein Symlink: $1"; return 1; }; }
assert_exec()    { [[ -x "$1" ]] || { echo "nicht ausführbar: $1"; return 1; }; }
assert_contains(){ grep -qF -- "$2" <<<"$1" || { echo "'$2' nicht enthalten in: $1"; return 1; }; }
assert_fails()   { if "$@" >/dev/null 2>&1; then echo "sollte fehlschlagen: $*"; return 1; fi; }

# Prüfsumme eines ganzen Ordners (Inhalt + Pfade)
tree_hash() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 md5 -r | md5 -q); }

report() {
  printf '\nRESULT passed=%d failed=%d skipped=%d\n' "$PASSED" "$FAILED" "$SKIPPED"
  for f in "${FAILURES[@]+"${FAILURES[@]}"}"; do printf 'FAILED %s\n' "$f"; done
  [[ $FAILED -eq 0 ]]
}
