#!/usr/bin/env bash
# Builds the lean LGPL FFmpeg 9.0.2 shared libraries for Android arm64.
# Usage: android.sh <ndk-root> <out-dir>
set -euo pipefail

NDK="${1:?ndk root}"
OUT="$(realpath -m "${2:?output dir}")"
VERSION=9.0.2
API=26

TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
export PATH="$TOOLCHAIN/bin:$PATH"
export CC="$TOOLCHAIN/bin/aarch64-linux-android${API}-clang"
export CXX="$TOOLCHAIN/bin/aarch64-linux-android${API}-clang++"
export AR="$TOOLCHAIN/bin/llvm-ar"
export RANLIB="$TOOLCHAIN/bin/llvm-ranlib"
export NM="$TOOLCHAIN/bin/llvm-nm"
export STRIP="$TOOLCHAIN/bin/llvm-strip"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SRC="$WORK/ffmpeg-$VERSION"

curl -fsSL "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz" -o "$WORK/src.tar.xz"
tar -xJf "$WORK/src.tar.xz" -C "$WORK"

cd "$SRC"
./configure \
  --target-os=android --arch=aarch64 --enable-cross-compile \
  --sysroot="$TOOLCHAIN/sysroot" --cross-prefix="$TOOLCHAIN/bin/llvm-" \
  --cc="$CC" --cxx="$CXX" --ar="$AR" --ranlib="$RANLIB" --nm="$NM" --strip="$STRIP" \
  --prefix="$WORK/prefix" \
  --enable-shared --disable-static --enable-pic \
  --disable-programs --disable-doc --disable-debug --disable-avdevice --disable-network \
  --disable-autodetect --disable-everything --disable-symver \
  --enable-jni --enable-protocol=file,android_content \
  --enable-demuxer=mov,matroska,mpegts,mpegps,avi,image2 \
  --enable-parser=h264,hevc,aac,av1,vp9,mjpeg,png \
  --enable-decoder=h264,hevc,av1,vp8,vp9,mpeg4,prores,mjpeg,png,aac,mp3,opus,vorbis,flac,pcm_s16le,pcm_s24le,pcm_f32le,pcm_s32le \
  --enable-encoder=aac,pcm_s16le,prores_ks \
  --enable-filter=scale,format,null,aresample,aformat,atrim,asetpts,fps,transpose,hflip,vflip,volume,apad,anull \
  --enable-muxer=mp4,matroska,webm \
  --enable-bsf=extract_extradata \
  --enable-swscale --enable-swresample --enable-avfilter

make -j"$(nproc)"
make install

mkdir -p "$OUT"
for lib in avutil swresample swscale avcodec avformat avfilter; do
  cp -aL "$WORK/prefix/lib/lib$lib.so" "$OUT/lib$lib.so"
done
cp -a "$WORK/prefix/LICENSE.txt" "$OUT/" 2>/dev/null || cp -a "$SRC/COPYING.LGPLv2.1" "$OUT/LICENSE.txt"

for lib in avutil swresample swscale avcodec avformat avfilter; do
  test -f "$OUT/lib$lib.so" || { echo "missing $OUT/lib$lib.so" >&2; exit 1; }
done
