#!/bin/bash
# Baut die GPU-Engine (Rust) als Universal Binary (Apple Silicon + Intel)
# und legt sie nach src/app/bin/conformer-engine.
#   scripts/build-engine.sh [--if-missing]
# Für Intel braucht es das Rust-Ziel x86_64-apple-darwin, z. B. über rustup:
#   brew install rustup && $(brew --prefix rustup)/bin/rustup target add x86_64-apple-darwin
source "$(dirname "$0")/_common.sh"
BIN="$SRC/app/bin/conformer-engine"
ARCHS=(aarch64-apple-darwin x86_64-apple-darwin)
MANIFEST="$REPO/engine/Cargo.toml"
if [[ "${1:-}" == "--if-missing" && -x "$BIN" && "$BIN" -nt "$REPO/engine/src" ]] \
   && lipo "$BIN" -verify_arch arm64 x86_64 2>/dev/null; then exit 0; fi

# rustup bevorzugen (bringt das Intel-Ziel mit), sonst cargo aus dem PATH
RUSTUP_BIN=""
for d in "$HOME/.cargo/bin" "$(brew --prefix rustup 2>/dev/null)/bin"; do
  [[ -x "$d/rustup" ]] && { RUSTUP_BIN="$d"; break; }
done
if [[ -n "$RUSTUP_BIN" ]]; then
  export PATH="$RUSTUP_BIN:$PATH"
  "$RUSTUP_BIN/rustup" target add "${ARCHS[@]}" >/dev/null 2>&1 || true
fi
command -v cargo >/dev/null || { c_warn "Rust fehlt (brew install rustup)"; exit 1; }

# Mindest-macOS für beide Architekturen (Intel-Macs wie Mac Pro 2019 mit macOS 12+)
export MACOSX_DEPLOYMENT_TARGET=11.0
OUTS=()
for t in "${ARCHS[@]}"; do
  c_info "Baue GPU-Engine ($t) …"
  cargo build --release --quiet --target "$t" --manifest-path "$MANIFEST" \
    || { c_warn "Engine-Build für $t fehlgeschlagen (Rust-Ziel installiert? rustup target add $t)"; exit 1; }
  OUTS+=("$REPO/engine/target/$t/release/conformer-engine")
done
lipo -create "${OUTS[@]}" -output "$BIN.tmp" && mv "$BIN.tmp" "$BIN"
chmod +x "$BIN"
lipo "$BIN" -verify_arch arm64 x86_64 || { c_warn "Engine ist kein Universal Binary"; exit 1; }
c_ok "Engine: $BIN ($(lipo -archs "$BIN"))"
