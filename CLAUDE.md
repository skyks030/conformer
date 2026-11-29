# Conformer – Hinweise für Claude

DaVinci-Resolve-Studio-Plugin (Lua + UIManager). Kommunikation mit dem Nutzer auf Deutsch.

- Plugin-Code: `src/app/` (Lua 5.1/LuaJIT). Module über `import("lib/x")`, **nie `require`** (bricht Hot-Reload).
- Launcher `src/Conformer.lua` möglichst nicht ändern (wird nur per Update ersetzt).
- Benutzerdaten nur über `lib/storage.lua` → `~/Library/Application Support/Conformer/userdata/`. Nie aus Update-/Install-Code anfassen.
- Dev-Loop: `make dev` einmalig, danach lädt das offene Plugin-Fenster Änderungen automatisch neu.
- Vor jedem Abschluss: `scripts/test.sh --quick`; vor Build/Release läuft automatisch `scripts/test.sh --all` (Resolve muss laufen, externes Scripting = Lokal).
- Neue Funktionen bekommen Tests: Logik → `tests/unit/`, Install/Update → `tests/integration/`, echtes Resolve/Fenster → `tests/resolve/` (über `ctx.test_hook`).
- Lua-Tests laufen mit fuscript: `/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript`.
- Release: CHANGELOG-Abschnitt `## [x.y.z]` anlegen, dann `make release V=x.y.z NOTES="…"`.
- Offizielle API-Doku: `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/Scripting/README.txt`.
