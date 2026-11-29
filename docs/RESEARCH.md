# Research: Ist ein voll integriertes DaVinci-Resolve-Plugin machbar?

Stand: 29.11.2026 · Zielversion: **DaVinci Resolve Studio 20.3.3 Build 10** (macOS, Apple Silicon)

## Kurzfazit

**Ja, mit klar umrissenen Grenzen.** Für ein Werkzeug, das mit Projekten, Timelines, Spuren, Clips,
Markern, Render-Jobs usw. arbeitet, ist die offizielle **Scripting-API (Lua/Python) mit dem eingebauten
UIManager** der richtige Weg. Damit läuft das Plugin vollständig innerhalb von Resolve und öffnet
eigene Fenster. Code-Änderungen und Updates werden **ohne Neustart von Resolve** wirksam.

Die wichtigsten Hürden sind:

1. **Nur Studio.** Seit Resolve 19.1 funktionieren UIManager-Fenster nur noch in der kostenpflichtigen
   Studio-Version. Workflow-Integration-Plugins waren schon immer Studio-only. Nutzer der Free-Version
   können das Plugin also nicht verwenden.
2. **Keine Ereignisse für Timeline-Änderungen.** Die API meldet nicht, wenn eine Spur hinzugefügt oder
   umbenannt wird. Das Plugin muss den Zustand regelmäßig abfragen (Polling). Wir machen das alle 500 ms,
   ein Durchlauf dauert im Test wenige Millisekunden.
3. **Kein Andocken an die Resolve-Oberfläche.** Plugin-Fenster sind freie Fenster. Man kann kein Panel in
   die Edit-Seite einbetten und keine eigenen Einträge ins Timeline-Kontextmenü setzen. Aufgerufen wird
   das Plugin über **Workspace › Scripts**. Ein Tastenkürzel kann der Nutzer selbst vergeben.
4. **Kein Pixelzugriff aus Skripten.** Für den geplanten Vergleich von Videospuren liefert die API keine
   Bilddaten. Möglich sind Standbilder (`Timeline.GrabStill()` + `ExportStills()`,
   `Project.ExportCurrentFrameAsStill()`), Renderjobs (`AddRenderJob`) oder ein OpenFX-Plugin in C++.
   Die eigentliche Analyse gehört dann in eine **externe Begleit-App** (z. B. mit ffmpeg/OpenCV). Das passt
   zur Idee, später eine externe Anwendung anzubinden.

## Offizielle Erweiterungsmöglichkeiten (laut Blackmagic-Dokumentation)

Quelle: die mit Resolve installierten Developer-Dokumente unter
`/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/`
(`Scripting/README.txt`, Stand 7. Okt. 2025; `Workflow Integrations/README.txt`; beide CHANGELOGs, Stand 13. Okt. 2025).

| Weg | Technik | Wofür | Bewertung für Conformer |
|---|---|---|---|
| **Scripts + UIManager** | Lua/Python, Qt-basierte Fenster | Automatisierung von Projekt/Timeline/Media Pool/Render | ✅ **gewählt**: läuft in Resolve, kein Neustart nötig |
| Workflow Integration Plugins | Electron-App + `WorkflowIntegration.node` (JS-API) | HTML-Oberflächen, Anbindung an externe Systeme | 🟡 später für komplexe UI denkbar; liegt in `/Library/…` (Admin-Rechte), wird nur beim Resolve-Start registriert |
| OpenFX | C++-SDK | Effekte/Generatoren mit Pixelzugriff | 🟡 nur für Bildanalyse im Renderpfad |
| DCTL | GPU-Shader | Farb-/Bildtransformationen | ❌ kein UI, keine Projektlogik |
| Fusion Fuses | Lua im Fusion-Graph | Fusion-Werkzeuge | ❌ nicht für Timeline-Werkzeuge |
| Externes Scripting | Python/Lua außerhalb von Resolve (`fuscript`) | Fernsteuerung, Begleit-App | ✅ für die spätere externe App und unsere Tests; Voraussetzung: *Einstellungen › System › Allgemein › Externes Scripting: Lokal* |

### Warum Lua statt Python?

- Lua 5.1 (LuaJIT) ist **in Resolve eingebaut**. Python muss der Nutzer separat installieren (laut README
  für alle Nutzer, Python ≥ 3.6), sonst läuft nichts.
- Gleiche API, gleicher UIManager. Netzwerk (Updates) erledigen wir über das vorinstallierte macOS-`curl`.
- Für eine spätere externe App kann trotzdem Python oder eine andere Sprache genutzt werden.

### Relevante API für Phase 1 (alles in 20.3.3 vorhanden und getestet)

`Timeline.GetTrackCount/GetTrackName/SetTrackName/GetIsTrackEnabled/SetTrackEnable/GetIsTrackLocked/SetTrackLock/AddTrack/DeleteTrack/GetUniqueId`,
`Project.GetCurrentTimeline`, `ProjectManager.GetCurrentProject/SaveProject`, `Resolve.Quit/GetVersionString`.

## Hindernisse & Risiken im Detail

| Risiko | Auswirkung | Umgang |
|---|---|---|
| UIManager nur in Studio (seit 19.1, im Changelog nicht dokumentiert) | Free-Nutzer ausgeschlossen | Plugin prüft beim Start und zeigt eine klare Meldung |
| Keine Callbacks für Timeline-Änderungen (WI-Plugins kennen nur `RenderStart`, `RenderStop`, `ResolveQuit`) | Polling nötig | Timer alle 500 ms, Änderungserkennung per Signatur |
| Keine API für die *in der UI markierten* Spuren | „Auswahl“ lebt im Plugin, nicht in Resolve | Auswahl pro Timeline in den Benutzerdaten gespeichert |
| Kein Einbetten in die Resolve-UI | Eigenes, freies Fenster | Fensterposition wird gespeichert; nur eine Instanz |
| Skriptmenü wird beim Start gescannt | Ein *neu* angelegter Menüeintrag braucht einmalig einen Neustart | Launcher ändert sich praktisch nie; Code liegt außerhalb und wird bei jedem Aufruf frisch geladen |
| API ändert sich zwischen Versionen (siehe CHANGELOG 20.0–20.2.2) | Neue Versionen müssen getestet werden | Automatische Testreihe prüft jede benötigte API-Funktion im echten Resolve |
| Blockierende Aufrufe frieren die UI ein | Ruckeln | Update-Prüfung läuft im Hintergrund (`curl … &`) |
| Electron-Sandbox seit 19.0.2 | WI-Plugins brauchen Preload/IPC-Muster | Nur relevant, falls wir später auf Electron wechseln |
| GitHub-API-Limit (60 Anfragen/h ohne Login) | Update-Prüfung kann scheitern | Wird als Status angezeigt, Plugin funktioniert weiter |

## Live-Testen während der Entwicklung

**Echtes Live-Reload ist möglich.** Resolve lädt Skripte bei jedem Aufruf neu von der Festplatte. Wir
nutzen das so:

- Im Resolve-Skriptordner liegt nur ein winziger **Launcher** (`Conformer.lua`).
- Der eigentliche Code liegt in `~/Library/Application Support/Conformer/app/`. Im Dev-Modus ist das ein
  **Symlink auf dieses Git-Repo**.
- Das offene Plugin-Fenster prüft im Dev-Modus jede Sekunde, ob sich Quelldateien geändert haben, und
  **lädt sich dann selbst neu**. Datei speichern genügt, nach etwa einer Sekunde ist die Änderung in
  Resolve sichtbar.
- Ein Neustart von Resolve ist dafür nie nötig.

## Update-System

- Beim Öffnen fragt das Plugin im Hintergrund `GET /repos/skyks030/conformer/releases/latest` ab.
- Ist die Version neuer, erscheint ein Banner mit „Ja, jetzt updaten“, „Später“ und
  „Diese Version überspringen“.
- Die Installation lädt das ZIP-Asset herunter, prüft es, tauscht **nur** `app/` aus (die alte Version
  wird als `app.previous` gesichert) und lädt sich sofort neu. **Kein Resolve-Neustart nötig.**
- Enthält ein Release in den Notizen `[requires-restart]`, speichert das Plugin das Projekt, beendet
  Resolve über die API und ein losgelöster Helfer startet es neu.
- **Benutzerdaten** liegen in `~/Library/Application Support/Conformer/userdata/` und werden von Updates,
  Neuinstallation und Deinstallation nie angefasst (außer mit `--purge`). Sie werden mit einem eigenen
  Parser gelesen, es wird kein Code ausgeführt.

## Ausblick: Neuere Resolve-Versionen

Aufwand pro neuer Resolve-Version: `make test` im neuen Resolve ausführen. Die Resolve-Stufe prüft jede
benutzte API-Funktion und das echte Fenster. Brüche zeigen sich sofort. Zusätzlich lohnt ein Blick in
`Developer/Scripting/CHANGELOG.txt`.

## Quellen

- Blackmagic Design: `Developer/Scripting/README.txt` + `CHANGELOG.txt` (mit Resolve 20.3.3 installiert)
- Blackmagic Design: `Developer/Workflow Integrations/README.txt` + `CHANGELOG.txt` + Beispiele
- [Blackmagic Forum: UIManager has been disabled in Resolve Free in v19.1](https://forum.blackmagicdesign.com/viewtopic.php?p=1141423)
- [Blackmagic Forum: Features quietly removed from Resolve Free?](https://forum.blackmagicdesign.com/viewtopic.php?p=1147620)
- [r/davinciresolve: 19.1 broken scripts megathread](https://reddit.birdcat.cafe/r/davinciresolve/comments/1gpo20i/191_broken_scripts_megathread/lwrqp5x/?context=3)
- [Blackmagic: About DaVinci Resolve 19 (Readme)](https://www.blackmagicdesign.com/us/support/content/readme/18efd850233543c49be844570f204852)
