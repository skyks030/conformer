# Conformer – Hinweise für Claude

DaVinci-Resolve-Studio-Plugin (Lua + UIManager). Kommunikation mit dem Nutzer auf Deutsch.

- Plugin-Code: `src/app/` (Lua 5.1/LuaJIT). Module über `import("lib/x")`, **nie `require`** (bricht Hot-Reload).
- Launcher `src/Conformer.lua` möglichst nicht ändern (wird nur per Update ersetzt).
- Benutzerdaten nur über `lib/storage.lua` → `~/Library/Application Support/Conformer/userdata/`. Nie aus Update-/Install-Code anfassen.
- Dev-Loop: `make dev` einmalig, danach lädt das offene Plugin-Fenster Änderungen automatisch neu.
- Tests schlank halten: kleine Änderungen nur `scripts/test.sh --quick` (Sekunden). Den vollen Lauf (inkl. Resolve-E2E) nur nach großen Umbauten bzw. vor Build/Release. Das Resolve-Testprojekt „Conformer Testprojekt“ bleibt danach geöffnet.
- Neue Logik bekommt schnelle Unit-Tests (`tests/unit/`). Keine neuen schweren Testsuiten ohne Auftrag.
- Conform-Kern: `src/app/lib/conform/` (session → calibration/job → viewer [Playhead + ExportCurrentFrameAsStill] → GPU-Engine `engine/` [Rust/wgpu], die Referenz per ffmpeg/VideoToolbox dekodiert). Kein Rendern (Nutzerwunsch). Engine bauen: `make engine`; Rust-Tests: `cargo test --release` in `engine/`.
- Lua-Tests laufen mit fuscript: `/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript`.
- Release: CHANGELOG-Abschnitt `## [x.y.z]` anlegen, dann `make release V=x.y.z NOTES="…"`.
- Offizielle API-Doku: `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/Scripting/README.txt`.
