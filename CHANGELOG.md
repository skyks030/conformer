# Changelog

Alle nennenswerten Änderungen an Conformer. Format: [Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach [SemVer](https://semver.org/lang/de/).

## [0.2.3] - 2026-11-30

### Neu
- **Läuft auf Intel-Macs** (z. B. Mac Pro 2019, macOS 12+): GPU-Engine und mitgeliefertes ffmpeg sind jetzt Universal Binaries (Apple Silicon + Intel). Der Intel-Teil von ffmpeg nutzt x86-SIMD (AVX2) für schnelles Software-Dekodieren, VideoToolbox bleibt aktiv.

## [0.2.2] - 2026-11-30

### Neu
- **ffmpeg ist im Plugin enthalten** – keine Installation mehr nötig. Minimaler, eigenständiger Build von ffmpeg 9.1 aus dem offiziellen, PGP-geprüften Quellcode (LGPL, 6 MB, nur macOS-Systembibliotheken; MOV/MP4/MXF/MKV, H.264/HEVC/ProRes/DNxHD/MPEG-2/4, VideoToolbox). Lizenz und Build-Angaben liegen unter `app/licenses/`.

## [0.2.1] - 2026-11-30

### Neu
- Fehlt ffmpeg, zeigt das Fenster einen fertigen Installationsbefehl (Homebrew, sonst statischer Build passend zur Mac-Architektur nach `~/Library/Application Support/Conformer/tools/`) mit „Im Terminal ausführen“ und „Befehl kopieren“. Nach der Installation wird ffmpeg automatisch erkannt.

### Behoben
- Mehrzeilige Hinweise und lange Timeline-/Referenznamen wurden abgeschnitten. Textfelder passen ihre Höhe jetzt an; die Ergebnistabelle nimmt den restlichen Platz ein, die Fenstergröße bleibt wie eingestellt.

## [0.2.0] - 2026-11-30

### Neu
- **Läufe pro Timeline:** Jeder Vergleich wird gespeichert. Beim Öffnen bzw. Timeline-Wechsel erscheint der letzte Lauf der aktiven Timeline; ein Dropdown zeigt alle früheren Läufe.
- **Marker pro Lauf:** „Marker entfernen“ betrifft nur den angezeigten Lauf, „Alle Conformer-Marker entfernen“ alle Plugin-Marker der Timeline. Eigene Marker werden nie angefasst.
- Knopf **„Nach Updates suchen“** im Fenster.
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
