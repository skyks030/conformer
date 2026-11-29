# Changelog

Alle nennenswerten Änderungen an Conformer. Format: [Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach [SemVer](https://semver.org/lang/de/).

## [Unreleased]

### Neu
- Conform-Prüfung: Offline-Referenz wird automatisch erkannt (Timecode-Abdeckung, Name, Verknüpfung), Auswahl pro Timeline.
- „Calibrate Difference“: Helligkeitsabgleich (Log/709/Grade) + Grundrauschen je Bildblock (Burn-ins, Kompression) an einer passenden Stelle.
- „Start Comparison“: Resolve rendert die Timeline als kleine JPEG-Sequenz, mehrere ffmpeg-Prozesse vergleichen parallel per Difference; Frames werden sofort nach der Prüfung gelöscht.
- Fortschrittsbalken mit Restzeit, Cancel, Ergebnisliste mit Timecodes, Sprung zur Stelle, rote Marker, Empfindlichkeit nachträglich änderbar.
- Render-Einstellungen, Render-Queue und Seite werden nach jedem Lauf wiederhergestellt.

### Entfernt
- Test-Spurenliste aus v0.1.0.

## [0.1.0] - 2026-11-29

### Neu
- Erstes Test-Plugin: Fenster mit allen Videospuren der aktuellen Timeline (live aktualisiert, an-/abwählbar, Auswahl pro Timeline gespeichert).
- Update-System über GitHub-Releases (Prüfung beim Öffnen, Installation per Klick, Benutzerdaten bleiben erhalten).
- Dev-Modus mit Hot-Reload, Installations-/Release-Pipeline und vollständige Testreihe als Build-Gate.
