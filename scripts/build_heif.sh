#!/usr/bin/env bash
set -euo pipefail

# Build static libde265 + libheif for Android arm64-v8a and stage them where
# calibraw-core/build.rs looks for them.
SRC_DIR="${1:?usage: build_heif.sh <calibraw-source-dir>}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must point at the NDK}"
ANDROID_HOME="${ANDROID_HOME:?ANDROID_HOME must point at the Android SDK}"
ANDROID_CMAKE_VERSION="${ANDROID_CMAKE_VERSION:-3.22.1}"
CMAKE="${ANDROID_HOME}/cmake/${ANDROID_CMAKE_VERSION}/bin/cmake"
if [ ! -x "$CMAKE" ]; then
  CMAKE="$(command -v cmake)"
fi
ABI=arm64-v8a
PLATFORM=android-26
PREFIX="${SRC_DIR}/android/native/heif/${ABI}"
WORK="${RUNNER_TEMP:-/tmp}/calibraw-heif-build"
DE265_VERSION=v1.0.19
HEIF_VERSION=v1.23.7
TOOLCHAIN="${ANDROID_NDK_HOME}/build/cmake/android.toolchain.cmake"
JOBS="$(nproc 2>/dev/null || echo 4)"

rm -rf "${WORK}/libde265" "${WORK}/libheif" "${WORK}/build-de265" "${WORK}/build-heif"
mkdir -p "${WORK}" "${PREFIX}/include" "${PREFIX}/lib"

echo "==> Downloading libde265 ${DE265_VERSION} and libheif ${HEIF_VERSION}"
curl -fsSL --retry 8 --retry-delay 3 \
  "https://github.com/strukturag/libde265/archive/refs/tags/${DE265_VERSION}.tar.gz" \
  -o "${WORK}/libde265.tar.gz"
curl -fsSL --retry 8 --retry-delay 3 \
  "https://github.com/strukturag/libheif/archive/refs/tags/${HEIF_VERSION}.tar.gz" \
  -o "${WORK}/libheif.tar.gz"
tar -xzf "${WORK}/libde265.tar.gz" -C "${WORK}"
tar -xzf "${WORK}/libheif.tar.gz" -C "${WORK}"
mv "${WORK}/libde265-"* "${WORK}/libde265"
mv "${WORK}/libheif-"* "${WORK}/libheif"

echo "==> Building libde265 (static, ${ABI}, API ${PLATFORM})"
"${CMAKE}" -S "${WORK}/libde265" -B "${WORK}/build-de265" \
  -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN}" \
  -DANDROID_ABI="${ABI}" \
  -DANDROID_PLATFORM="${PLATFORM}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DBUILD_SHARED_LIBS=OFF \
  -DENABLE_SDL=OFF \
  -DENABLE_DECODER=ON \
  -DENABLE_ENCODER=OFF
"${CMAKE}" --build "${WORK}/build-de265" --target install -- -j"${JOBS}"

echo "==> Building libheif (static, libde265 decoder only)"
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
  -DWITH_LIBDE265=ON \
  -DWITH_LIBDE265_PLUGIN=OFF \
  -DWITH_X265=OFF \
  -DWITH_X264=OFF \
  -DWITH_OpenH264_DECODER=OFF \
  -DWITH_AOM_DECODER=OFF \
  -DWITH_AOM_ENCODER=OFF \
  -DWITH_DAV1D=OFF \
  -DWITH_SvtEnc=OFF \
  -DWITH_RAV1E=OFF \
  -DWITH_KVAZAAR=OFF \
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

echo "==> Verifying staged HEIF libraries"
ls -lh "${PREFIX}/lib/libde265.a" "${PREFIX}/lib/libheif.a" \
  "${PREFIX}/include/libheif/heif.h"
