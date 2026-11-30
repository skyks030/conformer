#!/bin/bash
# Baut ein minimales, eigenständiges ffmpeg (LGPL) aus dem offiziellen Quellcode
# und legt es als Universal Binary (Apple Silicon + Intel) nach src/app/bin/ffmpeg –
# damit Nutzer nichts installieren müssen. Intel-Teil mit x86-SIMD (benötigt nasm).
#   scripts/build-ffmpeg.sh [--if-missing]
# Enthalten ist nur, was Conformer zum Lesen der Offline-Referenz braucht:
# Container MOV/MP4/MXF/MKV/AVI/MPEG-TS/MPEG-PS, Decoder H.264/HEVC/ProRes/DNxHD/
# MPEG-2/MPEG-4/MJPEG/VP9, VideoToolbox-Hardwaredekodierung, Skalierung.
source "$(dirname "$0")/_common.sh"

FFVER="9.1"
SHA256="1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433"   # geprüft per PGP (FFmpeg release signing key)
BIN="$SRC/app/bin/ffmpeg"
LIC="$SRC/app/licenses"
WORK="$REPO/build/ffmpeg"

if [[ "${1:-}" == "--if-missing" && -x "$BIN" ]] && lipo "$BIN" -verify_arch arm64 x86_64 2>/dev/null; then exit 0; fi
command -v nasm >/dev/null || { c_warn "nasm fehlt (brew install nasm) – nötig für den Intel-Build"; exit 1; }
mkdir -p "$WORK" "$LIC"
TARBALL="$WORK/ffmpeg-$FFVER.tar.xz"
if [[ ! -f "$TARBALL" ]]; then
  c_info "Lade ffmpeg $FFVER (Quellcode) …"
  curl -fsSL --max-time 600 -o "$TARBALL" "https://ffmpeg.org/releases/ffmpeg-$FFVER.tar.xz"
fi
echo "$SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { c_warn "Prüfsumme des ffmpeg-Quellcodes stimmt nicht!"; rm -f "$TARBALL"; exit 1; }

rm -rf "$WORK/src" && mkdir -p "$WORK/src"
tar -xJf "$TARBALL" -C "$WORK/src" --strip-components 1

# Kommas gehören zu den ffmpeg-Optionen (Listen), keine Array-Trennung:
# shellcheck disable=SC2054
CONFIGURE=(
  --disable-gpl --disable-nonfree --disable-autodetect
  --disable-doc --disable-network --disable-debug --disable-ffplay --disable-ffprobe --disable-avdevice
  --disable-everything
  --enable-zlib --enable-videotoolbox
  --enable-protocol=file,pipe
  --enable-demuxer=mov,mxf,matroska,avi,mpegts,mpegps,h264,hevc,m4v,mpegvideo
  --enable-decoder=h264,hevc,prores,dnxhd,mpeg2video,mpeg1video,mpeg4,mjpeg,vp9,rawvideo
  --enable-parser=h264,hevc,mpeg4video,mpegvideo,dnxhd,mjpeg,vp9
  --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,prores_videotoolbox,mpeg2_videotoolbox,mpeg4_videotoolbox,vp9_videotoolbox
  --enable-filter=buffer,buffersink,format,scale,null,copy,anull,abuffer,abuffersink,aformat
  --enable-muxer=rawvideo,null
  --enable-encoder=rawvideo,wrapped_avframe
  --extra-cflags=-mmacosx-version-min=12.0 --extra-ldflags=-mmacosx-version-min=12.0
)
# Pro Architektur ein eigener Build-Ordner (Out-of-tree), danach lipo
OUTS=()
for arch in arm64 x86_64; do
  B="$WORK/build-$arch"
  rm -rf "$B" && mkdir -p "$B" && cd "$B" || exit 1
  c_info "Konfiguriere ffmpeg $FFVER für $arch (minimal, LGPL) …"
  "$WORK/src/configure" "${CONFIGURE[@]}" --enable-cross-compile --target-os=darwin --arch="$arch" \
    --cc="clang -arch $arch" --host-cc=clang > "$WORK/configure-$arch.log" 2>&1 \
    || { tail -20 "$WORK/configure-$arch.log"; exit 1; }
  c_info "Kompiliere $arch … (einige Minuten)"
  make -j"$(sysctl -n hw.ncpu)" ffmpeg > "$WORK/make-$arch.log" 2>&1 || { tail -30 "$WORK/make-$arch.log"; exit 1; }
  strip ffmpeg
  OUTS+=("$B/ffmpeg")
done
lipo -create "${OUTS[@]}" -output "$BIN.tmp" && mv "$BIN.tmp" "$BIN"
chmod +x "$BIN"
lipo "$BIN" -verify_arch arm64 x86_64 || { c_warn "ffmpeg ist kein Universal Binary"; exit 1; }
cd "$WORK/src" || exit 1

# Lizenz + Quellangabe (LGPL-Pflicht beim Weitergeben)
cp COPYING.LGPLv2.1 "$LIC/ffmpeg-LGPL-2.1.txt"
{
  echo "Conformer enthält ffmpeg $FFVER (https://ffmpeg.org), lizenziert unter der LGPL v2.1 (siehe ffmpeg-LGPL-2.1.txt)."
  echo "Unverändert aus dem offiziellen Quellcode gebaut: https://ffmpeg.org/releases/ffmpeg-$FFVER.tar.xz"
  echo "SHA-256 des Quellcodes: $SHA256"
  echo "Konfiguration: ${CONFIGURE[*]}"
  echo "Architekturen: arm64 + x86_64 (Universal Binary, je --arch=<arch> --enable-cross-compile)"
} > "$LIC/ffmpeg-BUILD.txt"

c_ok "ffmpeg: $BIN ($(lipo -archs "$BIN"), $(du -h "$BIN" | cut -f1), $(otool -L "$BIN" | tail -n +2 | grep -v ':$' | grep -cv '/System/\|/usr/lib/') fremde Bibliotheken)"
