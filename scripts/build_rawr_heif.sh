#!/usr/bin/env bash
set -euo pipefail

# Build static x265 (10-bit Main10) + libheif (HEVC encoder only) for Android
# arm64-v8a and stage them under third_party/heif/<abi> for Rawr's CMake.
SRC_DIR="${1:?usage: build_rawr_heif.sh <rawr-source-dir>}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must point at the NDK}"
ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
ABI=arm64-v8a
PLATFORM=android-26
PREFIX="${SRC_DIR}/third_party/heif/${ABI}"
WORK="${RUNNER_TEMP:-/tmp}/rawr-heif-encoder-build"
X265_URL="https://github.com/videolan/x265/archive/refs/heads/stable.tar.gz"
HEIF_URL="https://github.com/strukturag/libheif/archive/refs/tags/v1.23.7.tar.gz"
TOOLCHAIN="${ANDROID_NDK_HOME}/build/cmake/android.toolchain.cmake"
JOBS="$(nproc 2>/dev/null || echo 4)"
CMAKE="$(command -v cmake)"
for candidate in "${ANDROID_HOME}/cmake/3.31.6/bin/cmake" "${ANDROID_HOME}/cmake/3.22.1/bin/cmake"; do
  if [ -x "$candidate" ]; then CMAKE="$candidate"; break; fi
done

rm -rf "${WORK}" "${PREFIX}"
mkdir -p "${WORK}" "${PREFIX}/include" "${PREFIX}/lib"

echo "==> Downloading x265 stable and libheif v1.23.7"
curl -fsSL --retry 8 --retry-delay 3 "$X265_URL" -o "${WORK}/x265.tar.gz"
curl -fsSL --retry 8 --retry-delay 3 "$HEIF_URL" -o "${WORK}/libheif.tar.gz"
tar -xzf "${WORK}/x265.tar.gz" -C "${WORK}"
tar -xzf "${WORK}/libheif.tar.gz" -C "${WORK}"
mv "${WORK}/x265-stable" "${WORK}/x265"
mv "${WORK}/libheif-"* "${WORK}/libheif"

echo "==> Building x265 (10-bit Main10, static, ${ABI})"
"${CMAKE}" -S "${WORK}/x265/source" -B "${WORK}/build-x265" \
  -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN}" \
  -DANDROID_ABI="${ABI}" \
  -DANDROID_PLATFORM="${PLATFORM}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DENABLE_SHARED=OFF \
  -DENABLE_CLI=OFF \
  -DENABLE_ASSEMBLY=OFF \
  -DENABLE_PIC=ON \
  -DHIGH_BIT_DEPTH=ON \
  -DMAIN12=OFF \
  -DENABLE_LIBNUMA=OFF \
  -DENABLE_LIBVMAF=OFF \
  -DENABLE_HDR10_PLUS=OFF \
  -DENABLE_SVT_HEVC=OFF \
  -DENABLE_TESTS=OFF
"${CMAKE}" --build "${WORK}/build-x265" --target install -- -j"${JOBS}"

echo "==> Building libheif (static, HEVC/x265 encoder only)"
export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="${PREFIX}/lib/pkgconfig"
"${CMAKE}" -S "${WORK}/libheif" -B "${WORK}/build-heif" \
  -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN}" \
  -DANDROID_ABI="${ABI}" \
  -DANDROID_PLATFORM="${PLATFORM}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
  -DCMAKE_PREFIX_PATH="${PREFIX}" \
  -DCMAKE_FIND_ROOT_PATH="${PREFIX};${ANDROID_NDK_HOME}/sysroot" \
  -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
  -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
  -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DBUILD_SHARED_LIBS=OFF \
  -DWITH_REDUCED_VISIBILITY=OFF \
  -DENABLE_PLUGIN_LOADING=OFF \
  -DWITH_X265=ON \
  -DWITH_X265_PLUGIN=OFF \
  -DWITH_LIBDE265=OFF \
  -DWITH_LIBDE265_PLUGIN=OFF \
  -DWITH_AOM_DECODER=OFF \
  -DWITH_AOM_ENCODER=OFF \
  -DWITH_DAV1D=OFF \
  -DWITH_SvtEnc=OFF \
  -DWITH_RAV1E=OFF \
  -DWITH_KVAZAAR=OFF \
  -DWITH_X264=OFF \
  -DWITH_OpenH264_DECODER=OFF \
  -DWITH_UVG266=OFF \
  -DWITH_VVDEC=OFF \
  -DWITH_VVENC=OFF \
  -DWITH_JPEG_DECODER=OFF \
  -DWITH_JPEG_ENCODER=OFF \
  -DWITH_OpenJPEG_ENCODER=OFF \
  -DWITH_OpenJPEG_DECODER=OFF \
  -DWITH_OPENJPH_ENCODER=OFF \
  -DWITH_FFMPEG_DECODER=OFF \
  -DWITH_UNCOMPRESSED_CODEC=OFF \
  -DWITH_LIBSHARPYUV=OFF \
  -DWITH_EXAMPLES=OFF \
  -DWITH_EXAMPLE_HEIF_THUMB=OFF \
  -DWITH_EXAMPLE_HEIF_VIEW=OFF \
  -DWITH_GDK_PIXBUF=OFF \
  -DBUILD_TESTING=OFF \
  -DBUILD_DOCUMENTATION=OFF \
  -DBUILD_DEVELOPMENT_TOOLS=OFF
"${CMAKE}" --build "${WORK}/build-heif" --target install -- -j"${JOBS}"

echo "==> Verifying staged HEIF encoder libraries"
ls -lh "${PREFIX}/lib/libx265.a" "${PREFIX}/lib/libheif.a" \
  "${PREFIX}/include/libheif/heif.h" "${PREFIX}/include/x265.h"
