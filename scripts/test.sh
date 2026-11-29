#!/bin/bash
# Conformer – vollständige Testreihe (Release-Gate).
#   scripts/test.sh [--all | --quick | --stage <name> ...] [--no-resolve]
# Stufen: static unit package install updater resolve
#   --quick       nur static + unit (schnell, für die Entwicklung)
#   --no-resolve  Resolve-Stufe überspringen (zählt NICHT als bestanden für Builds)
source "$(dirname "$0")/_common.sh"
set +e   # Tests sollen weiterlaufen, auch wenn einzelne fehlschlagen

ALL_STAGES=(static unit package install updater resolve)
STAGES=(); NO_RESOLVE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) STAGES=("${ALL_STAGES[@]}") ;;
    --quick) STAGES=(static unit) ;;
    --stage) STAGES+=("$2"); shift ;;
    --no-resolve) NO_RESOLVE=1 ;;
    *) c_warn "Unbekannte Option: $1"; exit 2 ;;
  esac
  shift
done
[[ ${#STAGES[@]} -eq 0 ]] && STAGES=("${ALL_STAGES[@]}")

mkdir -p "$DIST"
REPORT="$DIST/test-report.txt"
WORK="$(mktemp -d -t conformer_test)"
SERVER_PID=""
cleanup() { [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT

NEW_VERSION="99.0.0"
declare -a SUMMARY=()
TOTAL_P=0; TOTAL_F=0; TOTAL_S=0; STAGE_FAILS=0
: > "$REPORT"
log() { printf '%s\n' "$*" | tee -a "$REPORT"; }

# Führt eine Stufe aus und wertet die RESULT-Zeile aus.
run_stage() {
  local name="$1"; shift
  local out="$WORK/$name.log" t0=$SECONDS
  printf '\n\033[1m━━━ Stufe: %s ━━━\033[0m\n' "$name"
  echo "━━━ Stufe: $name ━━━" >> "$REPORT"
  "$@" 2>&1 | tee "$out" | grep -E --line-buffered '^\s+(FAIL|skip)|^# |^  ## |RESULT|FAILED' | grep -v '^$'
  cat "$out" >> "$REPORT"
  local line p f s
  line="$(grep -E '^RESULT ' "$out" | tail -1)"
  if [[ -z "$line" ]]; then
    p=0; f=1; s=0; echo "  !! Stufe '$name' lieferte kein Ergebnis (Absturz/Timeout)" | tee -a "$REPORT"
  else
    p="$(sed -E 's/.*passed=([0-9]+).*/\1/' <<<"$line")"
    f="$(sed -E 's/.*failed=([0-9]+).*/\1/' <<<"$line")"
    s="$(sed -E 's/.*skipped=([0-9]+).*/\1/' <<<"$line")"
  fi
  TOTAL_P=$((TOTAL_P + p)); TOTAL_F=$((TOTAL_F + f)); TOTAL_S=$((TOTAL_S + s))
  local status="✓ OK"; [[ $f -gt 0 ]] && { status="✗ FEHLER"; STAGE_FAILS=$((STAGE_FAILS + 1)); }
  SUMMARY+=("$(printf '%-9s %-9s %5d ok %4d fail %4d skip %5ds' "$name" "$status" "$p" "$f" "$s" $((SECONDS - t0)))")
}

lua_stage() {  # lua_stage <timeout> <glob, relativ zum Repo>
  local timeout="$1" pattern="$2" files
  files="$(cd "$REPO" && compgen -G "$pattern" | sort | tr '\n' ' ')"
  export REPO
  export TEST_FILES="$files"
  run_fuscript "$REPO/tests/run.lua" "$timeout"
}

start_fake_github() {
  [[ -n "$SERVER_PID" ]] && return 0
  # "Neue" Version für Update-Tests bauen
  cp -R "$SRC" "$WORK/src_new"
  echo "$NEW_VERSION" > "$WORK/src_new/app/VERSION"
  echo "-- Testversion $NEW_VERSION" >> "$WORK/src_new/Conformer.lua"
  "$REPO/scripts/_package.sh" "$WORK/src_new" "$WORK/files" >/dev/null 2>&1
  python3 "$REPO/tests/lib/fake_github.py" "$WORK/port" "$WORK/files" "$VERSION" "$NEW_VERSION" &
  SERVER_PID=$!; disown "$SERVER_PID" 2>/dev/null || true
  for _ in $(seq 1 50); do [[ -s "$WORK/port" ]] && break; sleep 0.1; done
  FAKE_API="http://127.0.0.1:$(cat "$WORK/port")"
  export FAKE_API NEW_VERSION
}

log "Conformer v$VERSION – Testlauf $(date '+%Y-%m-%d %H:%M:%S')"
log "Stufen: ${STAGES[*]}"

for st in "${STAGES[@]}"; do
  case "$st" in
    static)  run_stage static  "$REPO/tests/static.sh" ;;
    unit)    run_stage unit    lua_stage 180 "tests/unit/*.lua" ;;
    package) run_stage package "$REPO/tests/integration/test_package.sh" ;;
    install) run_stage install "$REPO/tests/integration/test_install.sh" ;;
    updater) start_fake_github; run_stage updater lua_stage 300 "tests/integration/test_updater.lua" ;;
    resolve)
      if [[ -n "$NO_RESOLVE" ]]; then
        SUMMARY+=("$(printf '%-9s %-9s' resolve '– übersprungen (--no-resolve)')")
      elif ! resolve_running; then
        printf '\n\033[1m━━━ Stufe: resolve ━━━\033[0m\n'
        log "  !! DaVinci Resolve läuft nicht. Bitte starten (oder --no-resolve für Teilläufe)."
        SUMMARY+=("$(printf '%-9s %-9s' resolve '✗ Resolve läuft nicht')"); STAGE_FAILS=$((STAGE_FAILS + 1)); TOTAL_F=$((TOTAL_F + 1))
      else
        start_fake_github
        run_stage resolve lua_stage 600 "tests/resolve/*.lua"
      fi ;;
    *) c_warn "Unbekannte Stufe: $st"; exit 2 ;;
  esac
done

{
  printf '\n═══════════════════════ ZUSAMMENFASSUNG ═══════════════════════\n'
  for l in "${SUMMARY[@]}"; do printf '  %s\n' "$l"; done
  printf '  ─────────────────────────────────────────────────────────────\n'
  printf '  GESAMT    %d bestanden, %d fehlgeschlagen, %d übersprungen\n' "$TOTAL_P" "$TOTAL_F" "$TOTAL_S"
  grep -h '^FAILED ' "$WORK"/*.log 2>/dev/null | sed 's/^/  /'
} | tee -a "$REPORT"

if [[ $TOTAL_F -eq 0 && $STAGE_FAILS -eq 0 ]]; then
  printf '\n\033[1;32m  ALLE TESTS BESTANDEN\033[0m\n'; echo "ALLE TESTS BESTANDEN" >> "$REPORT"; exit 0
else
  printf '\n\033[1;31m  TESTS FEHLGESCHLAGEN\033[0m  (Bericht: %s)\n' "$REPORT"; echo "TESTS FEHLGESCHLAGEN" >> "$REPORT"; exit 1
fi
