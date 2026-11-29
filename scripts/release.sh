#!/bin/bash
# Veröffentlicht ein Release auf GitHub.
#   scripts/release.sh <neue-version> [--restart]  "Release-Notizen"
#   --restart  markiert das Release als "Resolve-Neustart erforderlich"
source "$(dirname "$0")/_common.sh"

NEW="${1:?Version angeben, z.B. 0.2.0}"; shift
RESTART=""
if [[ "${1:-}" == "--restart" ]]; then RESTART=1; shift; fi
NOTES="${1:-Conformer v$NEW}"

[[ -z "$(git -C "$REPO" status --porcelain)" ]] || { c_warn "Arbeitsverzeichnis nicht sauber – erst committen."; exit 1; }
grep -q "^## \[$NEW\]" "$REPO/CHANGELOG.md" || { c_warn "CHANGELOG.md braucht einen Abschnitt '## [$NEW]'"; exit 1; }
echo "$NEW" > "$SRC/app/VERSION"
# Gate: komplette Testreihe auf der neuen Version – erst danach commit/tag/push
if ! ZIP="$("$REPO/scripts/build.sh" | tail -1)"; then
  git -C "$REPO" checkout -- "$SRC/app/VERSION"
  c_warn "Release abgebrochen – Tests nicht bestanden."; exit 1
fi
git -C "$REPO" commit -am "Release v$NEW"
git -C "$REPO" tag "v$NEW"
git -C "$REPO" push --follow-tags
[[ -n "$RESTART" ]] && NOTES="$NOTES

[requires-restart]"
# Gleichbleibender Name für den Download-Link in der README (…/releases/latest/download/Conformer-Installer.zip)
cp "$ZIP" "$DIST/Conformer-Installer.zip"
gh release create "v$NEW" "$ZIP" "$ZIP.sha256" "$DIST/Conformer-Installer.zip" --repo "$(cd "$REPO" && gh repo view --json nameWithOwner -q .nameWithOwner)" \
  --title "Conformer v$NEW" --notes "$NOTES"
c_ok "Release v$NEW veröffentlicht"
