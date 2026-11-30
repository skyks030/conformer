# Conformer – Hinweise für Claude

DaVinci-Resolve-Studio-Plugin (Lua + UIManager). Kommunikation mit dem Nutzer auf Deutsch.

- Plugin-Code: `src/app/` (Lua 5.1/LuaJIT). Module über `import("lib/x")`, **nie `require`** (bricht Hot-Reload).
- Launcher `src/Conformer.lua` möglichst nicht ändern (wird nur per Update ersetzt).
- Benutzerdaten nur über `lib/storage.lua` → `~/Library/Application Support/Conformer/userdata/`. Nie aus Update-/Install-Code anfassen.
- Dev-Loop: `make dev` einmalig, danach lädt das offene Plugin-Fenster Änderungen automatisch neu.
- Tests schlank halten: kleine Änderungen nur `scripts/test.sh --quick` (Sekunden). Den vollen Lauf (inkl. Resolve-E2E) nur nach großen Umbauten bzw. vor Build/Release. Das Resolve-Testprojekt „Conformer Testprojekt“ bleibt danach geöffnet.
- Neue Logik bekommt schnelle Unit-Tests (`tests/unit/`). Keine neuen schweren Testsuiten ohne Auftrag.
- Conform-Kern: `src/app/lib/conform/` – session (Timeline + via DRT-Export ermittelte verknüpfte Offline-Referenz) → job → viewer (Playhead-Helfer `bin/mover.lua` umgehen Resolves ~0,45 s Wartezeit in SetCurrentTimecode; ExportCurrentFrameAsStill ~25 ms) → GPU-Engine `engine/` (Rust/wgpu; Übereinstimmung %). Kein Rendern (Nutzerwunsch). Mitgeliefertes ffmpeg: `make ffmpeg` (scripts/build-ffmpeg.sh, LGPL-Minimalbuild, Version + SHA-256 dort gepinnt). Engine: `make engine`, Rust-Tests `cargo test --release` in `engine/`.
- Resolve-E2E (`tests/resolve/test_conform.lua`) nutzt das vorhandene „Conformer Testprojekt“ mit vom Nutzer verknüpfter Referenz – NIE Projekte neu anlegen oder löschen.
- Lua-Tests laufen mit fuscript: `/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript`.
- Release: CHANGELOG-Abschnitt `## [x.y.z]` anlegen, dann `make release V=x.y.z NOTES="…"`.
- Offizielle API-Doku: `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/Scripting/README.txt`.
