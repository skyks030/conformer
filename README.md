# Conformer

Plugin für **DaVinci Resolve Studio** (getestet mit 20.3.3 Build 10, macOS).

Aktueller Stand (v0.1.0, Testversion): Ein Fenster zeigt alle Videospuren der aktuellen Timeline. Die
Liste aktualisiert sich live, wenn Spuren hinzugefügt, entfernt, umbenannt, deaktiviert oder gesperrt
werden. Spuren lassen sich an- und abwählen, die Auswahl wird pro Timeline gespeichert.

> Benötigt **DaVinci Resolve Studio**. Seit Resolve 19.1 funktionieren Skript-Fenster in der Free-Version
> nicht mehr. Hintergründe stehen in [docs/RESEARCH.md](docs/RESEARCH.md).

## Installation (Nutzer)

1. `conformer-vX.Y.Z.zip` von den [Releases](https://github.com/skyks030/conformer/releases) laden und entpacken.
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

### Testreihe (Build-Gate)

`make build` baut **nur**, wenn alle Stufen bestehen:

| Stufe | Was wird geprüft |
|---|---|
| `static` | bash -n, shellcheck, UTF-8, CRLF, Leerzeichen, Secrets, Hygiene, SemVer, CHANGELOG |
| `unit` | Kompilierung in LuaJIT (wie in Resolve), keine Globals, Utils, Versionsvergleich, Shell-Quoting, Serialisierung (inkl. Fuzzing und Schadcode-Abwehr), Storage, Spur-Erkennung (Mock) |
| `package` | ZIP-Inhalt exakt wie erwartet, keine Fremddateien, Rechte, reproduzierbar |
| `install` | Fake-HOME mit Leerzeichen und Apostroph: Installation, Update, Rollback-Kopie, kaputte Pakete, Dev-Modus, Deinstallation, Endnutzer-Installer, Launcher |
| `updater` | Lokaler Fake-GitHub-Server: neuere/gleiche/ältere Version, 403/404/500, Offline, Timeout, kaputtes ZIP, Installation mit Erhalt der Benutzerdaten |
| `resolve` | Im echten Resolve, in einem temporären Projekt: alle API-Funktionen, das echte Fenster mit Live-Änderungen, Checkboxen, Timeline-Wechsel, Update-Dialog (Klick auf „Updaten“, „Später“, „Überspringen“), Dev-Hot-Reload, Einzelinstanz |

Bericht: `dist/test-report.txt`. Schnelllauf während der Entwicklung: `scripts/test.sh --quick`.

## Aufbau

```
src/Conformer.lua          Launcher (liegt in Resolve: Fusion/Scripts/Edit/)
src/app/                   Plugin-Code (→ ~/Library/Application Support/Conformer/app/)
  main.lua, config.lua, VERSION
  lib/  util, storage, tracks, updater
  ui/   main_window
  bin/  update.sh, relaunch_resolve.sh
scripts/                   Dev-, Build-, Install- und Release-Pipeline
tests/                     Testreihe (siehe oben)
```

Benutzerdaten: `~/Library/Application Support/Conformer/userdata/`. Sie bleiben bei Updates, Neu- und
Deinstallation immer erhalten.
