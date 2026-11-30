# Conformer – Entwickler-Pipeline. `make help` zeigt alle Befehle.
.PHONY: help engine ffmpeg dev install reinstall restart uninstall build test logs release

help:
	@echo "make engine     GPU-Engine (Rust) bauen"
	@echo "make ffmpeg     mitgeliefertes ffmpeg aus dem Quellcode bauen"
	@echo "make dev        Dev-Modus: Repo verlinken, Live-Hot-Reload im offenen Fenster"
	@echo "make install    Wie ein Endnutzer installieren (Kopie aus ZIP)"
	@echo "make reinstall  Alte Version entfernen + installieren + Resolve neu starten"
	@echo "make restart    Projekt speichern, Resolve beenden und neu starten"
	@echo "make uninstall  Plugin entfernen (Benutzerdaten bleiben)"
	@echo "make build      dist/conformer-vX.Y.Z.zip bauen"
	@echo "make test       Smoke-Tests gegen das laufende Resolve"
	@echo "make logs       Plugin-Log live verfolgen"
	@echo "make release V=0.2.0 [RESTART=1] NOTES='…'  GitHub-Release veröffentlichen"

engine:    ; @scripts/build-engine.sh
ffmpeg:    ; @scripts/build-ffmpeg.sh
dev:       ; @scripts/dev-link.sh
install:   ; @scripts/install.sh
reinstall: ; @scripts/uninstall.sh && scripts/install.sh --restart
restart:   ; @scripts/restart-resolve.sh
uninstall: ; @scripts/uninstall.sh
build:     ; @scripts/build.sh
test:      ; @scripts/test.sh
logs:      ; @tail -n 50 -F "$$HOME/Library/Application Support/Conformer/logs/conformer.log"
release:   ; @scripts/release.sh $(V) $(if $(RESTART),--restart,) "$(NOTES)"
