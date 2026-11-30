#!/bin/bash
# Stufe 1: Statische Prüfungen (Shell, Texte, Metadaten, Sicherheit).
REPO="$(cd "$(dirname "$0")/.." && pwd)"
source "$REPO/tests/lib/assert.sh"
cd "$REPO" || exit 1

SHELL_FILES=()
while IFS= read -r f; do SHELL_FILES+=("$f"); done < <(find scripts src tests -type f \( -name '*.sh' -o -name '*.command' \) | sort)
TEXT_FILES=()
while IFS= read -r f; do TEXT_FILES+=("$f"); done < <(find src scripts tests -type f \( -name '*.lua' -o -name '*.sh' -o -name '*.command' -o -name '*.py' -o -name VERSION \) | sort; echo Makefile; ls ./*.md)

suite "Shell-Skripte"
for f in "${SHELL_FILES[@]}"; do
  it "bash -n $f" bash -n "$f"
  it "shebang $f" bash -c "head -1 '$f' | grep -q '^#!/bin/bash'"
  it "ausführbar $f" assert_exec "$f"
done
if command -v shellcheck >/dev/null; then
  for f in "${SHELL_FILES[@]}"; do
    it "shellcheck $f" shellcheck -x -S warning -e SC1091 "$f"
  done
else
  skip "shellcheck" "nicht installiert: brew install shellcheck"
  FAILED=$((FAILED + 1)); FAILURES+=("shellcheck fehlt – für Releases Pflicht")
fi
it "Python-Testserver kompiliert" python3 -c "import ast, sys; ast.parse(open(sys.argv[1]).read())" tests/lib/fake_github.py

suite "Textdateien"
for f in "${TEXT_FILES[@]}"; do
  it "UTF-8 gültig: $f" python3 -c "import sys; open(sys.argv[1], encoding='utf-8').read()" "$f"
  it "keine CRLF: $f" bash -c "! grep -q \$'\r' '$f'"
  it "endet mit Zeilenumbruch: $f" bash -c "[[ -z \$(tail -c1 '$f') ]]"
  it "kein Leerzeichen am Zeilenende: $f" bash -c "! grep -nE ' +\$' '$f'"
done

suite "Sicherheit & Hygiene"
it "keine absoluten Benutzerpfade in src/" bash -c "! grep -rIn '/Users/' src/"
it "keine Tokens/Keys im Repo" bash -c "! grep -rnE 'gh[pousr]_[A-Za-z0-9]{20,}|BEGIN (RSA|OPENSSH|EC) PRIVATE KEY|AKIA[0-9A-Z]{16}' src scripts tests Makefile"
it "keine TODO/FIXME in src/" bash -c "! grep -rInE 'TODO|FIXME|XXX' src/"
it "keine .DS_Store im Quellbaum" bash -c "[[ -z \$(find src -name .DS_Store) ]]"
it "kein os.exit im Plugin (würde Resolve-Skriptumgebung beenden)" bash -c "! grep -rn 'os.exit' src/"
it "Netzwerkzugriffe (curl) nur im Updater" bash -c "[[ -z \$(grep -rlE 'curl -' src/ | grep -vE 'lib/updater.lua|bin/update.sh|lib/conform/engine.lua') ]]"
it "curl immer mit Timeout" bash -c "! grep -rnE 'curl -' src/ | grep -v -- '--max-time'"
it "rm -rf nur mit Variablen in Anführungszeichen" bash -c "! grep -rnE 'rm -rf [^\"\$]*\\\$[A-Za-z]' src/ scripts/"
it ".gitignore schließt dist/ aus" bash -c "grep -qx 'dist/' .gitignore"

suite "Version & Metadaten"
VERSION="$(tr -d '[:space:]' < src/app/VERSION)"
it "VERSION ist SemVer ($VERSION)" bash -c "[[ '$VERSION' =~ ^[0-9]+\.[0-9]+\.[0-9]+\$ ]]"
it "VERSION-Datei hat genau eine Zeile" bash -c "[[ \$(wc -l < src/app/VERSION) -eq 1 ]]"
it "CHANGELOG.md hat Eintrag für $VERSION" bash -c "grep -q '^## \[$VERSION\]' CHANGELOG.md"
it "README.md vorhanden" assert_file README.md
it "docs/RESEARCH.md vorhanden" assert_file docs/RESEARCH.md
if git rev-parse --git-dir >/dev/null 2>&1 && [[ -n "$(git tag -l 'v*')" ]]; then
  LATEST_TAG="$(git tag -l 'v*' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
  it "VERSION ($VERSION) >= letzter Tag ($LATEST_TAG)" bash -c "[[ \$(printf '%s\n%s\n' '$LATEST_TAG' '$VERSION' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1) == '$VERSION' ]]"
else
  skip "VERSION >= letzter Git-Tag" "noch keine Tags"
fi
ORIGIN="$(git remote get-url origin 2>/dev/null | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')"
CFG_REPO="$(sed -nE 's/.*github_repo *= *os.getenv\("CONFORMER_REPO"\) or "([^"]+)".*/\1/p' src/app/config.lua)"
if [[ -n "$ORIGIN" ]]; then
  it "config.github_repo ($CFG_REPO) = git origin ($ORIGIN)" assert_eq "$CFG_REPO" "$ORIGIN"
else
  skip "config.github_repo = git origin" "kein origin gesetzt"
fi
for t in dev install reinstall restart uninstall build test logs release; do
  it "Makefile-Ziel '$t'" bash -c "grep -qE '^$t:' Makefile"
done

suite "Native Binaries (Apple Silicon + Intel, macOS 12+)"
minos_ok() {  # alle Architekturen eines Binaries brauchen höchstens macOS 12
  local v
  for v in $(otool -l "$1" | awk '/minos/ {print $2}'); do
    [[ "$(printf '%s\n12.0\n' "$v" | sort -t. -k1,1n -k2,2n | head -1)" == "$v" ]] || return 1
  done
}
for b in src/app/bin/conformer-engine src/app/bin/ffmpeg; do
  if [[ -x "$b" ]]; then
    it "Universal Binary (arm64 + x86_64): $b" lipo "$b" -verify_arch arm64 x86_64
    it "Mindest-macOS ≤ 12: $b" minos_ok "$b"
  else
    skip "Universal Binary: $b" "nicht gebaut (make engine / make ffmpeg)"
  fi
done

report
