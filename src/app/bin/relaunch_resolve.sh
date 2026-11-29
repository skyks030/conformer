#!/bin/bash
# Wartet, bis DaVinci Resolve beendet ist, und startet es dann neu.
# Läuft losgelöst (nohup), damit es das Beenden von Resolve überlebt.
trap '' HUP
BUNDLE_ID="com.blackmagic-design.DaVinciResolve"
PROC="${CONFORMER_PROC_NAME:-Resolve}"        # überschreibbar für Tests
OPEN_CMD="${CONFORMER_OPEN_CMD:-open}"
STEPS="${CONFORMER_WAIT_STEPS:-240}"          # 240 x 0.5 s = 120 s

for _ in $(seq 1 "$STEPS"); do
  pgrep -x "$PROC" >/dev/null || break
  sleep 0.5
done
if pgrep -x "$PROC" >/dev/null; then
  echo "Resolve wurde nicht beendet – kein Neustart." >&2
  exit 1
fi
sleep "${CONFORMER_RELAUNCH_DELAY:-1}"
$OPEN_CMD -b "$BUNDLE_ID"
