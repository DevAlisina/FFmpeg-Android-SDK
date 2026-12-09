#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ABI=${1:?ABI required}; API=${2:?API required}
VERSION=${FFMPEG_VERSION:-9.1}
[[ $VERSION =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || exit 2
case "$API" in 21|24) ;; *) echo 'API must be 21 or 24' >&2; exit 2;; esac
case "$ABI" in
 arm64-v8a) arch=aarch64; triple=aarch64-linux-android; cpu=armv8-a;;
 armeabi-v7a) arch=arm; triple=armv7a-linux-androideabi; cpu=armv7-a;;
 x86) arch=x86; triple=i686-linux-android; cpu=i686;;
 x86_64) arch=x86_64; triple=x86_64-linux-android; cpu=x86-64;;
 *) echo 'Invalid ABI' >&2; exit 2;;
esac
NDK=${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK r28c}
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"; B="$TC/bin"
[[ -x "$B/$triple$API-clang" ]] || { echo 'NDK compiler missing' >&2; exit 1; }
WORK="$ROOT/work/$VERSION/$API/$ABI"; OUT="$ROOT/dist/api$API/$ABI"; mkdir -p "$WORK"; rm -rf "$OUT"; mkdir -p "$OUT"
SRC="$WORK/ffmpeg-$VERSION"
if [[ ! -f "$SRC/configure" ]]; then
 if [[ ! -s "$WORK/source.tar.xz" ]]; then
  curl --fail --location --retry 3 "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz" -o "$WORK/source.tar.xz.tmp"
  mv "$WORK/source.tar.xz.tmp" "$WORK/source.tar.xz"
 fi
 if [[ -n ${FFMPEG_SHA256:-} ]]; then echo "$FFMPEG_SHA256  $WORK/source.tar.xz" | sha256sum -c -; fi
 tar -xJf "$WORK/source.tar.xz" -C "$WORK"
fi
if [[ -n ${FFMPEG_SHA256:-} ]]; then echo "$FFMPEG_SHA256  $WORK/source.tar.xz" | sha256sum -c -; fi
rm -rf "$WORK/build"; mkdir -p "$WORK/build"; cd "$WORK/build"
# Never allow host pkg-config dependencies into the Android build.
export PKG_CONFIG_LIBDIR=/nonexistent PKG_CONFIG_PATH= PKG_CONFIG_SYSROOT_DIR="$TC/sysroot"
args=(--prefix="$OUT" --target-os=android --arch="$arch" --cpu="$cpu" --enable-cross-compile
 --cc="$B/$triple$API-clang" --cxx="$B/$triple$API-clang++" --ar="$B/llvm-ar" --ranlib="$B/llvm-ranlib" --nm="$B/llvm-nm" --strip="$B/llvm-strip" --ld="$B/$triple$API-clang" --sysroot="$TC/sysroot"
 --enable-shared --disable-static --disable-programs --disable-doc --disable-debug --enable-pic --disable-autodetect --enable-network --enable-jni --enable-mediacodec --enable-zlib --extra-ldflags=-Wl,-z,max-page-size=16384)
# 32-bit x86 external and inline assembly can emit non-PIC relocations.
# Use portable C paths for this ABI; keep assembly enabled on other ABIs.
if [[ $ABI == x86 ]]; then args+=(--disable-asm); fi
if [[ $API == 21 ]]; then args+=(--disable-indev=android_camera); else args+=(--enable-indev=android_camera); fi
if [[ ${BUILD_EXTERNAL_DEPS:-1} == 1 ]]; then
 bash "$ROOT/scripts/build-deps.sh" "$ABI" "$API"
 DEPS_PREFIX="$ROOT/work/deps/$API/$ABI/prefix"
 FEATURES_FILE="$ROOT/scripts/full.features"
fi
# Target-built static PIC libraries.
if [[ -n ${DEPS_PREFIX:-} ]]; then
 export PKG_CONFIG_LIBDIR="$DEPS_PREFIX/lib/pkgconfig:$DEPS_PREFIX/share/pkgconfig" PKG_CONFIG_SYSROOT_DIR=
 # Use one NDK shared C++ runtime across the FFmpeg shared libraries.
 # Package it explicitly rather than embedding separate STL copies in each DSO.
 args+=(--ld="$B/$triple$API-clang++" --pkg-config-flags=--static --extra-cflags="-I$DEPS_PREFIX/include" --extra-ldflags="-L$DEPS_PREFIX/lib -Wl,-z,max-page-size=16384" --extra-libs="-lm")
 if [[ -f "$DEPS_PREFIX/lib/pkgconfig/x265.pc" ]]; then
  # CMake may emit host-style runtime names or absolute implicit library paths.
  # The NDK C++ driver supplies these itself. Preserve other private libraries.
  python3 - "$DEPS_PREFIX/lib/pkgconfig/x265.pc" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
lines = p.read_text().splitlines()
runtime = re.compile(r'(?:-l(?:stdc\+\+|c\+\+(?:_static|_shared)?|c\+\+abi|unwind|gcc(?:_s)?|atomic|rt|pthread)|(?:/[^\s]+/)?lib(?:c\+\+(?:_static|_shared)?|c\+\+abi|unwind|stdc\+\+|gcc(?:_s)?|atomic|rt|pthread)\.(?:a|so)(?:\.\d+)*)')
for i, line in enumerate(lines):
    if line.startswith("Libs.private:"):
        libs = line.split(":", 1)[1].split()
        # x265 prepends -l to CMake implicit linker flags, including
        # the NDK's -l:libunwind.a. Normalize the duplicated prefix.
        libs = [re.sub(r"^-l(?=-l:)", "", x) for x in libs]
        # Exact-filename runtime flags are also supplied by the C++ driver.
        libs = [x for x in libs if not runtime.fullmatch(x) and
                not (x.startswith("-l:") and runtime.fullmatch(x[3:]))]
        lines[i] = "Libs.private: " + " ".join(libs)
p.write_text("\n".join(lines) + "\n")
PY
  # Fail early with the actual linker diagnostic rather than FFmpeg's
  # generic "not found" message. Use a C object and the target C++ driver.
  pkg-config --print-errors --static --cflags --libs x265
  read -r -a x265_cflags <<< "$(pkg-config --static --cflags x265)"
  read -r -a x265_libs <<< "$(pkg-config --static --libs x265)"
  printf '%s\n' '#include <x265.h>' 'int main(void) { return x265_api_get(0) == 0; }' > x265-probe.c
  "$B/$triple$API-clang" "${x265_cflags[@]}" -c x265-probe.c -o x265-probe.o
  "$B/$triple$API-clang++" x265-probe.o "${x265_libs[@]}" -lm -o x265-probe
  rm -f x265-probe.c x265-probe.o x265-probe
 fi
fi
# OpenCL forwarding glue is rebuilt outside dependency checkpoints.
OPENCL=0
if [[ ${BUILD_EXTERNAL_DEPS:-1} == 1 && ${ENABLE_OPENCL:-1} == 1 ]]; then
 OPENCL=1
 python3 "$ROOT/scripts/generate_opencl.py" "$DEPS_PREFIX/include/CL/cl.h" opencl-dispatch.c
 bash "$ROOT/scripts/test_opencl.sh" "$DEPS_PREFIX/include"
 "$B/$triple$API-clang" -O2 -fPIC -fvisibility=hidden -I"$DEPS_PREFIX/include" -c opencl-dispatch.c -o opencl-dispatch.o
 "$B/llvm-ar" rcs "$DEPS_PREFIX/lib/libOpenCL.a" opencl-dispatch.o
 cat > "$DEPS_PREFIX/lib/pkgconfig/OpenCL.pc" <<EOF
prefix=$DEPS_PREFIX
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: OpenCL
Description: Optional Android vendor OpenCL dispatch
Version: 3.0
Libs: -L\${libdir} -lOpenCL -ldl
Cflags: -I\${includedir}
EOF
 args+=(--enable-opencl)
else
 args+=(--disable-opencl)
fi
# GPU profile is available only with the extended dependencies on API 24.
GPU=0
if [[ "$API" == 24 && ${BUILD_EXTERNAL_DEPS:-1} == 1 && ${ENABLE_GPU:-1} == 1 ]]; then
 GPU=1
 # Host shader compiler must not be confused with the Android target library.
 # Build a pinned host glslang if the caller has not supplied a compiler.
 if [[ -z ${HOST_GLSLC:-} ]]; then
  GLSLANG_SRC="$ROOT/work/deps/$API/$ABI/src/glslang"
  # Checkpoint restore can skip the source checkout; extract its cached archive.
  if [[ ! -f "$GLSLANG_SRC/CMakeLists.txt" ]]; then
   glslang_key=$(printf '%s\n' https://github.com/KhronosGroup/glslang.git 15.4.0 | sha256sum | cut -d' ' -f1)
   mkdir -p "$GLSLANG_SRC"
   tar -xzf "$ROOT/work/deps/$API/$ABI/cache/sources/glslang-$glslang_key.tar.gz" -C "$GLSLANG_SRC"
  fi
  HOST_BUILD="$WORK/host-glslang"
  cmake -S "$GLSLANG_SRC" -B "$HOST_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release -DGLSLANG_TESTS=OFF -DENABLE_GLSLANG_BINARIES=ON -DENABLE_OPT=OFF -DENABLE_HLSL=OFF -DENABLE_SPVREMAPPER=OFF -DBUILD_EXTERNAL=OFF -DENABLE_PCH=OFF
  cmake --build "$HOST_BUILD" --target glslang-standalone -j "${JOBS:-$(nproc)}"
  HOST_GLSLC="$HOST_BUILD/StandAlone/glslang"
 fi
 test -x "$HOST_GLSLC"
 args+=(--glslc="$HOST_GLSLC")
 while IFS= read -r line || [[ -n $line ]]; do [[ -z $line || $line == \#* ]] || args+=("$line"); done < "$ROOT/scripts/gpu.features"
else
 args+=(--disable-vulkan --disable-libplacebo)
fi
# Extra configure flags, one per line, no shell evaluation.
if [[ -n ${FEATURES_FILE:-} ]]; then
 while IFS= read -r line || [[ -n $line ]]; do [[ -z $line || $line == \#* ]] || args+=("$line"); done < "$FEATURES_FILE"
fi
if [[ ${USE_CCACHE:-0} == 1 ]]; then
 command -v ccache >/dev/null
 args+=(--cc="ccache $B/$triple$API-clang" --cxx="ccache $B/$triple$API-clang++")
fi
"$SRC/configure" "${args[@]}" || {
 [[ ! -f ffbuild/config.log ]] || tail -n 160 ffbuild/config.log >&2
 exit 1
}
# Fail if a requested optional library was silently disabled by configure.
if [[ ${BUILD_EXTERNAL_DEPS:-1} == 1 ]]; then
 for feature in LIBXML2 LIBLC3 LIBQRENCODE LIBVIDSTAB LZMA LIBGME LIBILBC; do
  grep -Eq "^#define CONFIG_${feature} 1$" config.h || { echo "Requested feature missing: $feature" >&2; exit 1; }
 done
fi
if [[ "$GPU" == 1 ]]; then
 for feature in VULKAN LIBPLACEBO LIBPLACEBO_FILTER SCALE_VULKAN_FILTER OVERLAY_VULKAN_FILTER; do
  grep -Eq "^#define CONFIG_${feature} 1$" config.h config_components.h || { echo "Requested GPU feature missing: $feature" >&2; exit 1; }
 done
fi
if [[ "$OPENCL" == 1 ]]; then
 for feature in OPENCL SCALE_FILTER OVERLAY_OPENCL_FILTER TONEMAP_OPENCL_FILTER UNSHARP_OPENCL_FILTER; do
  grep -Eq "^#define CONFIG_${feature} 1$" config.h config_components.h || { echo "Requested OpenCL feature missing: $feature" >&2; exit 1; }
 done
fi
make -j"${JOBS:-$(nproc)}"
make install
mkdir -p "$OUT/licenses" "$OUT/build-info"
if [[ -n ${DEPS_PREFIX:-} ]]; then
 # NDK's compiler resolves the correct runtime for this target ABI.
 runtime=$("$B/$triple$API-clang++" -print-file-name=libc++_shared.so)
 test -f "$runtime"
 cp -L "$runtime" "$OUT/lib/libc++_shared.so"
 mkdir -p "$OUT/licenses/android-ndk"
 for notice in "$NDK/NOTICE" "$NDK/NOTICE.toolchain"; do
  [[ ! -f "$notice" ]] || cp "$notice" "$OUT/licenses/android-ndk/"
 done
fi
cp "$SRC"/COPYING* "$OUT/licenses/"
if [[ -n ${DEPS_PREFIX:-} ]]; then
 cp -R "$DEPS_PREFIX/share/licenses/." "$OUT/licenses/"
 cp "$DEPS_PREFIX/source-revisions.txt" "$OUT/build-info/"
fi
if [[ "$OPENCL" == 1 ]]; then
 # Public FFmpeg hwcontext_opencl.h includes these headers.
 cp -R "$DEPS_PREFIX/include/CL" "$OUT/include/"
fi
cp ffbuild/config.log ffbuild/config.mak config.h config_components.h "$OUT/build-info/"
printf '%s\n' "version=$VERSION" "abi=$ABI" "api=$API" > "$OUT/build-info/version.txt"
mkdir -p "$OUT/lib/cmake/FFmpeg"; cp "$ROOT/cmake/FFmpegConfig.cmake" "$OUT/lib/cmake/FFmpeg/"
python3 "$ROOT/scripts/validate.py" "$OUT" "$ABI" "$B/llvm-readelf"
