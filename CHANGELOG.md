# Changelog

Alle nennenswerten Änderungen an Conformer. Format: [Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach [SemVer](https://semver.org/lang/de/).

## [Unreleased]

### Neu
- Conform-Prüfung gegen die Offline-Referenz: Referenz wird automatisch erkannt (Timecode-Abdeckung, Name), Auswahl pro Timeline.
- **Kein Rendern:** Die Bilder kommen direkt aus dem Resolve-Viewer (Playhead setzen → Viewer-Bild), Frame für Frame; jedes Bild wird nach der Prüfung sofort gelöscht.
- Prüfmodus wählbar: **Shots** (Anfang/Mitte/Ende jedes Shots, Standard) oder **Jeder Frame**.
- **GPU-Engine in Rust** (wgpu → Metal): Skalierung, Luma, Kalibrierungs-LUT, Weichzeichnen, Difference und Blockwerte als Compute-Shader; Referenz-Dekodierung per VideoToolbox.
- **Parallele Operationen** im Fenster einstellbar (Standard 1).
- „Calibrate Difference“: Helligkeitsabgleich + Grundrauschen je Bildblock aus 16 Viewer-Bildern.
- Fortschritt mit Shot-Anzeige und Restzeit, Cancel jederzeit, Ergebnisliste, Sprung, rote Marker, Empfindlichkeit nachträglich änderbar. Playhead und Seite werden danach zurückgestellt.

### Entfernt
- Test-Spurenliste aus v0.1.0.

## [0.1.0] - 2026-11-29

### Neu
- Erstes Test-Plugin: Fenster mit allen Videospuren der aktuellen Timeline (live aktualisiert, an-/abwählbar, Auswahl pro Timeline gespeichert).
- Update-System über GitHub-Releases (Prüfung beim Öffnen, Installation per Klick, Benutzerdaten bleiben erhalten).
- Dev-Modus mit Hot-Reload, Installations-/Release-Pipeline und vollständige Testreihe als Build-Gate.
