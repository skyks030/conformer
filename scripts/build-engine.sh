#!/bin/bash
# Baut die GPU-Engine (Rust) und legt sie nach src/app/bin/conformer-engine.
#   scripts/build-engine.sh [--if-missing]
source "$(dirname "$0")/_common.sh"
BIN="$SRC/app/bin/conformer-engine"
if [[ "${1:-}" == "--if-missing" && -x "$BIN" && "$BIN" -nt "$REPO/engine/src" ]]; then exit 0; fi
command -v cargo >/dev/null || { c_warn "Rust fehlt (brew install rust)"; exit 1; }
c_info "Baue GPU-Engine …"
cargo build --release --quiet --manifest-path "$REPO/engine/Cargo.toml"
cp "$REPO/engine/target/release/conformer-engine" "$BIN"
chmod +x "$BIN"
c_ok "Engine: $BIN"
