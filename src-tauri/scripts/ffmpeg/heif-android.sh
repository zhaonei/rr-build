#!/usr/bin/env bash
# Builds libde265 + libheif for Android arm64 so HEIF keeps its 10/12-bit samples.
# Usage: heif-android.sh <ndk-root> <out-dir>
set -euo pipefail

NDK="${1:?ndk root}"
OUT="$(realpath -m "${2:?output dir}")"
LIBDE265_VERSION=1.1.3
LIBHEIF_VERSION=1.23.7
API=26
TOOLCHAIN="$NDK/build/cmake/android.toolchain.cmake"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PREFIX="$WORK/prefix"
mkdir -p "$PREFIX" "$OUT"

curl -fsSL "https://github.com/strukturag/libde265/releases/download/v$LIBDE265_VERSION/libde265-$LIBDE265_VERSION.tar.gz" \
  -o "$WORK/de265.tar.gz"
tar -xzf "$WORK/de265.tar.gz" -C "$WORK"
cmake -S "$WORK/libde265-$LIBDE265_VERSION" -B "$WORK/de265-build" \
  -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-$API \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_EXE_LINKER_FLAGS="-llog" -DCMAKE_SHARED_LINKER_FLAGS="-llog" \
  -DBUILD_SHARED_LIBS=ON -DENABLE_SDL=OFF -DENABLE_DECODER=ON
cmake --build "$WORK/de265-build" -j"$(nproc)"
cmake --install "$WORK/de265-build"

# libheif locates its HEVC decoder through pkg-config; the NDK toolchain only searches the sysroot
# by default, so publish a .pc file ourselves and point pkg-config straight at it.
mkdir -p "$PREFIX/lib/pkgconfig"
cat > "$PREFIX/lib/pkgconfig/libde265.pc" <<PC
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: libde265
Description: Open h.265 video codec implementation
Version: $LIBDE265_VERSION
Libs: -L\${libdir} -lde265
Cflags: -I\${includedir}
PC

curl -fsSL "https://github.com/strukturag/libheif/releases/download/v$LIBHEIF_VERSION/libheif-$LIBHEIF_VERSION.tar.gz" \
  -o "$WORK/heif.tar.gz"
tar -xzf "$WORK/heif.tar.gz" -C "$WORK"
PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" \
PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" \
cmake -S "$WORK/libheif-$LIBHEIF_VERSION" -B "$WORK/heif-build" \
  -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-$API \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_FIND_ROOT_PATH="$PREFIX" \
  -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
  -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
  -DLIBDE265_INCLUDE_DIR="$PREFIX/include" -DLIBDE265_LIBRARY="$PREFIX/lib/libde265.so" \
  -DBUILD_SHARED_LIBS=ON \
  -DWITH_LIBDE265=ON -DWITH_LIBDE265_PLUGIN=OFF -DWITH_X265=OFF \
  -DWITH_AOM_DECODER=OFF -DWITH_AOM_ENCODER=OFF -DWITH_RAV1E=OFF -DWITH_DAV1D=OFF \
  -DCMAKE_SHARED_LINKER_FLAGS="-llog" -DCMAKE_EXE_LINKER_FLAGS="-llog" \
  -DWITH_JPEG_DECODER=OFF -DWITH_JPEG_ENCODER=OFF -DWITH_OpenJPEG_DECODER=OFF \
  -DWITH_OpenJPEG_ENCODER=OFF -DWITH_UNCOMPRESSED_CODEC=OFF -DWITH_EXAMPLES=OFF \
  -DENABLE_PLUGIN_LOADING=OFF -DLIBHEIF_BUILD_TESTS=OFF -DLIBHEIF_BUILD_EXAMPLES=OFF
cmake --build "$WORK/heif-build" -j"$(nproc)"
cmake --install "$WORK/heif-build"

# Refuse to publish a libheif without its HEVC decoder: that combination decodes nothing and the
# app then reports "compression format has not been built in" at runtime.
if ! readelf -d "$PREFIX/lib/libheif.so" | grep -q "libde265"; then
  echo "libheif was built without libde265 (HEVC); aborting" >&2
  readelf -d "$PREFIX/lib/libheif.so" >&2 || true
  exit 1
fi

cp -aL "$PREFIX/lib/libheif.so" "$OUT/libheif.so"
cp -aL "$PREFIX/lib/libde265.so" "$OUT/libde265.so"
cp -a "$WORK/libheif-$LIBHEIF_VERSION/COPYING" "$OUT/LICENSE-libheif.txt"
cp -a "$WORK/libde265-$LIBDE265_VERSION/COPYING" "$OUT/LICENSE-libde265.txt"

test -f "$OUT/libheif.so" && test -f "$OUT/libde265.so" || { echo "missing heif libraries" >&2; exit 1; }
