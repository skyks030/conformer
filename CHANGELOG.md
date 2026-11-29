# Changelog

Alle nennenswerten Änderungen an Conformer. Format: [Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach [SemVer](https://semver.org/lang/de/).

## [Unreleased]

### Neu
- Conform-Prüfung gegen die **mit der Timeline verknüpfte** Offline-Referenz (wird automatisch erkannt; ohne Verknüpfung steht das im Fenster).
- **Kein Rendern:** Bilder kommen direkt aus dem Resolve-Viewer. Playhead-Helfer umgehen Resolves feste Wartezeit von ~0,45 s pro `SetCurrentTimecode` → ca. 23 fps statt 2 fps (gemessen, jeder Frame).
- **GPU-Engine in Rust** (wgpu/Metal): Skalierung, Luma, Weichzeichnen; Übereinstimmung in % mit Helligkeitsangleich pro Frame (keine Kalibrierung mehr nötig). Referenz per Dekoder-Stream (VideoToolbox) statt Neustart pro Frame.
- **Check Current Frame:** zeigt die Übereinstimmung des aktuellen Frames und markiert sie am Regler.
- **Schwelle 0–100 %**, nachträglich änderbar ohne neuen Lauf.
- Prüfmodus **Shots** (Anfang/Mitte/Ende) oder **Jeder Frame**; **parallele Operationen** einstellbar (Standard 1).
- **Geschwindigkeitsanzeige:** fps und Zeitaufteilung pro Frame (Playhead, Viewer-Export, Bild, Referenz, GPU, Metrik).
- Vereinfachte Oberfläche; Cancel jederzeit; Playhead und Seite werden zurückgestellt.

### Entfernt
- Test-Spurenliste aus v0.1.0, Calibrate Difference, Referenz-Auswahlliste.

## [0.1.0] - 2026-11-29

### Neu
- Erstes Test-Plugin: Fenster mit allen Videospuren der aktuellen Timeline (live aktualisiert, an-/abwählbar, Auswahl pro Timeline gespeichert).
- Update-System über GitHub-Releases (Prüfung beim Öffnen, Installation per Klick, Benutzerdaten bleiben erhalten).
- Dev-Modus mit Hot-Reload, Installations-/Release-Pipeline und vollständige Testreihe als Build-Gate.
