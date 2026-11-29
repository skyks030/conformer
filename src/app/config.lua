-- Zentrale Konfiguration. Wird mit jedem Update ausgeliefert (KEINE Benutzerdaten hier!).
return {
  name            = "Conformer",
  -- Öffentliches GitHub-Repository, in dem Releases veröffentlicht werden.
  github_repo     = os.getenv("CONFORMER_REPO") or "skyks030/conformer",
  -- GitHub-API (per Umgebungsvariable überschreibbar – nur für Tests)
  api_base        = os.getenv("CONFORMER_API_BASE") or "https://api.github.com",
  -- Name des Release-Assets: conformer-v<version>.zip
  asset_pattern   = "conformer%-v?[%d%.]+%.zip",
  -- Abfrage-Intervall für Timeline/Spuren (ms)
  poll_interval   = 500,
  -- Mindestversion von Resolve, gegen die getestet wurde
  tested_resolve  = "20.3.3.10",
  -- Anzahl paralleler Vergleichsprozesse (nil = automatisch: Performance-Kerne - 2)
  workers         = tonumber(os.getenv("CONFORMER_WORKERS") or ""),
  -- Frames pro Vergleichsabschnitt (kleiner = feinerer Fortschritt, mehr Prozessstarts)
  chunk_frames    = tonumber(os.getenv("CONFORMER_CHUNK") or ""),
  -- Eigener Pfad zu ffmpeg (nil = automatisch suchen)
  ffmpeg_path     = os.getenv("CONFORMER_FFMPEG"),
  -- Max. Wartezeit für die Update-Prüfung (s)
  update_timeout  = tonumber(os.getenv("CONFORMER_UPDATE_TIMEOUT") or "") or 15,
}
