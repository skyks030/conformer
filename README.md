# Conformer

### ⬇️ [Installer herunterladen (neueste Version)](https://github.com/skyks030/conformer/releases/latest/download/Conformer-Installer.zip)

ZIP entpacken → **`Install Conformer.command`** doppelklicken (beim ersten Mal: Rechtsklick › Öffnen) →
DaVinci Resolve neu starten → Edit-Seite › **Workspace › Scripts › Conformer**.
Voraussetzungen: DaVinci Resolve **Studio** auf einem Apple-Silicon-Mac und in Resolve › Einstellungen › System ›
Allgemein „Externes Scripting verwenden: **Lokal**“. ffmpeg ist bereits enthalten – nichts weiter zu installieren.
Updates meldet das Plugin danach selbst.

---

Plugin für **DaVinci Resolve Studio** (getestet mit 20.3.3 Build 10, macOS).

Conformer prüft den Conform eines Films gegen die **Offline-Referenz** (z. B. Avid-Export): Jeder Frame
der Timeline wird per Difference mit dem Frame gleichen Timecodes der Referenz verglichen. Abweichungen
(falscher Shot, Flash-Frame, anderer Bildausschnitt, fehlende VFX …) landen als Liste mit Timecodes bzw.
als rote Marker in der Timeline.

Ablauf: In Resolve die Offline-Referenz mit der Timeline verknüpfen (Media Pool › Rechtsklick auf die
Timeline › Timelines › Link Offline Reference Clip) → Plugin öffnen → an einer passenden Stelle
**Check Current Frame** → Schwelle knapp unter den angezeigten Wert → **Start Comparison**.

Es wird nichts gerendert: Conformer holt die Bilder direkt aus dem Viewer und vergleicht sie in einer
GPU-Engine (Rust, `engine/`). Ein minimales ffmpeg (LGPL, aus dem offiziellen Quellcode gebaut) liegt bei.
Für volle Geschwindigkeit „Externes Scripting: Lokal“ in den Resolve-Einstellungen. Zum Bauen aus dem Repo:
Rust (`brew install rust`) und Xcode-Kommandozeilentools; `make engine` bzw. `make ffmpeg`.

> Benötigt **DaVinci Resolve Studio**. Seit Resolve 19.1 funktionieren Skript-Fenster in der Free-Version
> nicht mehr. Hintergründe stehen in [docs/RESEARCH.md](docs/RESEARCH.md).

## Installation (Nutzer)

1. [Installer herunterladen](https://github.com/skyks030/conformer/releases/latest/download/Conformer-Installer.zip) (oder eine bestimmte Version unter [Releases](https://github.com/skyks030/conformer/releases)) und entpacken.
2. `Install Conformer.command` doppelklicken. Beim ersten Mal: Rechtsklick › Öffnen.
3. DaVinci Resolve neu starten.
4. Auf der **Edit-Seite**: **Workspace › Scripts › Conformer**.

Updates meldet das Plugin danach selbst.

## Entwicklung

```bash
make dev        # Dev-Modus: Repo verlinken. Offenes Fenster lädt Änderungen nach ~1 s neu
make test       # komplette Testreihe (Resolve muss laufen)
make build      # Release-Gate: alle Tests, dann dist/conformer-vX.Y.Z.zip
make reinstall  # alte Version entfernen + gegatet installieren + Resolve neu starten
make restart    # Projekt speichern, Resolve beenden und neu starten
make logs       # Plugin-Log verfolgen
make release V=0.2.0 NOTES="…"   # Gate, Tag, GitHub-Release (RESTART=1 für Neustart-Updates)
```

Voraussetzung für Tests und `make restart`: In Resolve unter *Einstellungen › System › Allgemein ›
Externes Scripting verwenden* „Lokal“ einstellen.

### Tests

`scripts/test.sh --quick` (Sekunden) für den Alltag. `make build` führt einmal alles aus: statische
Prüfungen, Unit-Tests, Paket, Installation, Updater (Fake-GitHub) und einen Ende-zu-Ende-Conform-Test im
echten Resolve. Dieser legt das Projekt **„Conformer Testprojekt“** an (Testmaterial in
`~/Movies/Conformer-Testmaterial`) und lässt es geöffnet.

## Aufbau

```
src/Conformer.lua          Launcher (liegt in Resolve: Fusion/Scripts/Edit/)
src/app/                   Plugin-Code (→ ~/Library/Application Support/Conformer/app/)
  main.lua, config.lua, VERSION
  lib/  util, storage, updater, conform/ (session, calibration, job, viewer, sampler, engine, reference, timecode)
  bin/conformer-engine     GPU-Engine (gebaut aus engine/, nicht im Git)
  bin/ffmpeg               mitgeliefertes ffmpeg 9.1 (scripts/build-ffmpeg.sh, nicht im Git)
  licenses/                Lizenz + Build-Angaben zu ffmpeg (LGPL 2.1)
engine/                    Rust-Quellcode der GPU-Engine (wgpu-Compute-Shader in src/shaders/)
  ui/   main_window
  bin/  update.sh, relaunch_resolve.sh
scripts/                   Dev-, Build-, Install- und Release-Pipeline
tests/                     Testreihe (siehe oben)
```

Benutzerdaten: `~/Library/Application Support/Conformer/userdata/`. Sie bleiben bei Updates, Neu- und
Deinstallation immer erhalten.

## Lizenzen Dritter

Conformer liefert ein unverändert aus dem offiziellen Quellcode gebautes **ffmpeg** mit (LGPL v2.1, ohne GPL-
Bestandteile). Lizenztext, Quell-URL, Prüfsumme und Konfiguration liegen in `src/app/licenses/` und im Paket
unter `app/licenses/`. Nachbauen: `make ffmpeg`.
