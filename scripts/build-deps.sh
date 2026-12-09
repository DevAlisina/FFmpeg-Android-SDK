#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ABI=${1:?ABI}; API=${2:?API}
case "$API" in 21|24) ;; *) exit 2;; esac
case "$ABI" in
 arm64-v8a) triple=aarch64-linux-android; host=$triple; family=aarch64; cpu=aarch64; ssl=android-arm64; vpx=arm64-android-gcc;;
 armeabi-v7a) triple=armv7a-linux-androideabi; host=arm-linux-androideabi; family=arm; cpu=armv7; ssl=android-arm; vpx=armv7-android-gcc;;
 x86) triple=i686-linux-android; host=$triple; family=x86; cpu=i686; ssl=android-x86; vpx=x86-android-gcc;;
 x86_64) triple=x86_64-linux-android; host=$triple; family=x86_64; cpu=x86_64; ssl=android-x86_64; vpx=x86_64-android-gcc;;
 *) exit 2;;
esac
NDK=${ANDROID_NDK_HOME:?}; TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"; B="$TC/bin"
P="$ROOT/work/deps/$API/$ABI/prefix"; S="$ROOT/work/deps/$API/$ABI/src"
JOBS=${JOBS:-$(nproc)}
CACHE="$ROOT/work/deps/$API/$ABI/cache"
mkdir -p "$CACHE/sources" "$CACHE/checkpoints"
mkdir -p "$P/lib/pkgconfig" "$P/share/licenses" "$S"
export PATH="$B:$PATH" CC="$B/$triple$API-clang" CXX="$B/$triple$API-clang++" AR="$B/llvm-ar" RANLIB="$B/llvm-ranlib" NM="$B/llvm-nm" STRIP="$B/llvm-strip"
export CFLAGS="-O3 -fPIC" CXXFLAGS="-O3 -fPIC" CPPFLAGS="-I$P/include" LDFLAGS="-L$P/lib -Wl,-z,max-page-size=16384"
export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig:$P/share/pkgconfig" PKG_CONFIG_PATH= PKG_CONFIG_SYSROOT_DIR=
export ANDROID_NDK_ROOT="$NDK"
rm -rf "$P"; mkdir -p "$P/lib/pkgconfig" "$P/share/licenses"
# Android supplies zlib in its public NDK sysroot, but not necessarily a .pc file.
# FreeType exposes zlib in Requires.private, so static consumers need this metadata.
cat > "$P/lib/pkgconfig/zlib.pc" <<EOF
prefix=$TC/sysroot/usr
includedir=\${prefix}/include
libdir=\${prefix}/lib
Name: zlib
Description: Android NDK system zlib
Version: 1.3.0.1
Libs: -lz
Cflags:
EOF
# Sources are version-pinned; a failed dependency must stop the build.
source_repo() {
 local name=$1 url=$2 ref=$3
 rm -rf "$S/$name"
 local key archive
 key=$(printf "%s\n" "$url" "$ref" | sha256sum | cut -d" " -f1)
 archive="$CACHE/sources/$name-$key.tar.gz"
 if [[ -s "$archive" ]]; then
  mkdir -p "$S/$name"
  tar -xzf "$archive" -C "$S/$name"
 else
  git clone --quiet --depth 1 --branch "$ref" --recurse-submodules --shallow-submodules "$url" "$S/$name"
  tar -czf "$archive.tmp" -C "$S/$name" .
  mv "$archive.tmp" "$archive"
 fi
 cd "$S/$name"
 printf '%s %s %s\n' "$name" "$ref" "$(git rev-parse HEAD)" >> "$P/source-revisions.txt"
}
fetch() {
 local name=$1 url ref
 read -r _ url ref < <(awk -v n="$name" '$1==n {print; exit}' "$ROOT/scripts/dependencies.lock")
 if [[ "$url" == *.tar.gz ]]; then
  rm -rf "$S/$name"; mkdir -p "$S/$name"
  local archive="$CACHE/sources/$name-$ref.tar.gz"
  if [[ ! -s "$archive" ]]; then
   curl --fail --location --retry 3 "$url" -o "$archive.tmp"
   printf "%s  %s\n" "$ref" "$archive.tmp" | sha256sum -c -
   mv "$archive.tmp" "$archive"
  fi
  printf "%s  %s\n" "$ref" "$archive" | sha256sum -c -
  tar -xzf "$archive" --strip-components=1 -C "$S/$name"
  cd "$S/$name"
  printf "%s %s %s\n" "$name" "$url" "$ref" >> "$P/source-revisions.txt"
 else
  source_repo "$name" "$url" "$ref"
 fi
}
license() {
 local name=$1 f
 mkdir -p "$P/share/licenses/$name"
 for f in COPYING COPYING.* LICENSE LICENSE.* LICENSES AUTHORS NOTICE Copyright copyright; do
  [[ ! -f "$f" ]] || cp "$f" "$P/share/licenses/$name/"
 done
}
cmake_build() {
 cmake -S "${1}" -B _android -G Ninja -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI="$ABI" -DANDROID_PLATFORM=android-"$API" -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_PREFIX_PATH="$P" -DCMAKE_FIND_ROOT_PATH="$P;$TC/sysroot" -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF "${@:2}"
 cmake --build _android -j "$JOBS"
 cmake --install _android
}
auto_build() {
 if [[ ! -x configure ]]; then autoreconf -fi; fi
 ./configure --host="$host" --prefix="$P" --enable-static --disable-shared "$@"
 make -j"$JOBS"; make install
}
cat > "$S/android.ini" <<EOF
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$AR'
strip = '$STRIP'
pkg-config = 'pkg-config'
[host_machine]
system = 'android'
cpu_family = '$family'
cpu = '$cpu'
endian = 'little'
[properties]
needs_exe_wrapper = true
pkg_config_libdir = ['$P/lib/pkgconfig', '$P/share/pkgconfig']
[built-in options]
c_args = ['-O3', '-fPIC', '-I$P/include']
cpp_args = ['-O3', '-fPIC', '-I$P/include']
c_link_args = ['-L$P/lib']
cpp_link_args = ['-L$P/lib']
EOF
meson_build() {
 meson setup _android --cross-file "$S/android.ini" --prefix "$P" --libdir lib --default-library static -Dbuildtype=release -Db_staticpic=true "$@"
 meson compile -C _android -j "$JOBS"; meson install -C _android
}
# Cache successful cumulative prefixes, keyed by the exact recipe and all prior
# recipes. Later failures never mark a partially installed dependency complete.
# The common setup is hashed separately so changing only a later recipe keeps
# all earlier checkpoints valid. Restore only the longest matching prefix.
chain=$( { sed '/^# BEGIN DEPENDENCY RECIPES$/,$d' "$ROOT/scripts/build-deps.sh"; cat "$NDK/source.properties"; printf '%s\n' "$ABI" "$API" "$P" "$TC"; } | sha256sum | cut -d' ' -f1)
names=(); keys=(); checkpoint_index=-1
register_stage() {
 local name=$1 recipe=$2 entry
 entry=$(awk -v n="$name" '$1==n {print; exit}' "$ROOT/scripts/dependencies.lock")
 [[ -n "$entry" ]]
 chain=$( { printf '%s\n' "$chain" "$entry"; declare -f "$recipe"; } | sha256sum | cut -d' ' -f1)
 names+=("$name"); keys+=("$chain")
}
run_stages() {
 local i name archive
 for ((i=${#names[@]}-1; i>=0; i--)); do
  archive="$CACHE/checkpoints/${names[i]}-${keys[i]}.tar.gz"
  if [[ -s "$archive" ]]; then
   rm -rf "$P"; mkdir -p "$P"
   if tar -xzf "$archive" -C "$P"; then
    checkpoint_index=$i; echo "Restored dependency checkpoint: ${names[i]}"; break
   fi
   rm -f "$archive"; rm -rf "$P"; mkdir -p "$P"
   # A corrupted checkpoint must not leave a partial prefix.
   return 1
  fi
 done
 for ((i=checkpoint_index+1; i<${#names[@]}; i++)); do
  name=${names[i]}; archive="$CACHE/checkpoints/$name-${keys[i]}.tar.gz"
  echo "Building dependency: $name"
  "build_$name"
  tar -czf "$archive.tmp" -C "$P" .
  mv "$archive.tmp" "$archive"
  find "$CACHE/checkpoints" -maxdepth 1 -name "$name-*.tar.gz" ! -name "$(basename "$archive")" -delete
  echo "Saved dependency checkpoint: $name"
 done
}
# BEGIN DEPENDENCY RECIPES
build_openssl() {
 fetch openssl; license openssl
 # OpenSSL detects the API through its Android target configuration.
 env CC=clang CXX=clang++ ./Configure "$ssl" -D__ANDROID_API__="$API" no-shared no-tests no-apps --prefix="$P" --libdir=lib
 make -j"$JOBS"; make install_sw
}

build_ogg() {
 fetch ogg; license ogg; cmake_build . -DBUILD_TESTING=OFF
}

build_opus() {
 fetch opus; license opus; cmake_build . -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF
}

build_vorbis() {
 fetch vorbis; license vorbis
 # FindOgg uses these cache variables; point directly at the target install.
 test -f "$P/lib/libogg.a"
 test -f "$P/include/ogg/ogg.h"
 cmake_build . -DBUILD_TESTING=OFF -DOGG_LIBRARY="$P/lib/libogg.a" -DOGG_INCLUDE_DIR="$P/include"
}

build_lame() {
 fetch lame; license lame; auto_build --disable-frontend --disable-decoder
}

build_speex() {
 fetch speex; license speex; auto_build --disable-binaries
}

build_soxr() {
 fetch soxr; license soxr; cmake_build . -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF -DWITH_OPENMP=OFF
}

build_freetype() {
 fetch freetype; license freetype; cmake_build . -DFT_DISABLE_HARFBUZZ=TRUE -DFT_DISABLE_BZIP2=TRUE -DFT_DISABLE_BROTLI=TRUE -DFT_DISABLE_PNG=TRUE -DFT_DISABLE_ZLIB=FALSE
}

build_fribidi() {
 fetch fribidi; license fribidi; meson_build -Ddocs=false -Dtests=false -Dbin=false
 test -f "$P/lib/libfreetype.a"
 test -f "$P/lib/pkgconfig/freetype2.pc"
 pkg-config --print-errors --static --cflags --libs freetype2
}

build_harfbuzz() {
 fetch harfbuzz; license harfbuzz; meson_build -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dglib=disabled -Dgobject=disabled -Dicu=disabled -Dfreetype=enabled
}

build_libass() {
 fetch libass; license libass; auto_build --disable-fontconfig --disable-require-system-font-provider
}

build_webp() {
 fetch webp; license webp; cmake_build . -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF
}

build_openjpeg() {
 fetch openjpeg; license openjpeg; cmake_build . -DBUILD_CODEC=OFF -DBUILD_TESTING=OFF
}

build_zimg() {
 fetch zimg; license zimg; auto_build
}

build_x264() {
 fetch x264; license x264
 x264flags=(); [[ "$ABI" != x86 ]] || x264flags+=(--disable-asm)
 # x264 uses the cross prefix for binutils, including strings and strip.
 local tools_dir="$S/x264-tools" tool
 mkdir -p "$tools_dir"
 for tool in ar ranlib nm strip strings objdump readelf; do
  test -x "$B/llvm-$tool"
  ln -sf "$B/llvm-$tool" "$tools_dir/$host-$tool"
 done
 ln -sf "$CC" "$tools_dir/$host-gcc"
 ln -sf "$CXX" "$tools_dir/$host-g++"
 env CC="$CC" CXX="$CXX" AR="$AR" RANLIB="$RANLIB" STRIP="$STRIP" ./configure --host="$host" --cross-prefix="$tools_dir/$host-" --sysroot="$TC/sysroot" --prefix="$P" --enable-static --enable-pic --disable-cli "${x264flags[@]}"
 make -j"$JOBS"; make install
}

build_x265() {
 fetch x265; license x265
 cmake_build source -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DENABLE_ASSEMBLY=OFF
}

build_dav1d() {
 fetch dav1d; license dav1d
 davflags=(); [[ "$ABI" != x86 ]] || davflags+=(-Denable_asm=false)
 meson_build -Denable_tools=false -Denable_tests=false "${davflags[@]}"
}

build_aom() {
 fetch aom; license aom
 aomcpu=$cpu; [[ "$ABI" != x86 ]] || aomcpu=generic
 cmake_build . -DAOM_TARGET_CPU="$aomcpu" -DENABLE_TESTS=OFF -DENABLE_EXAMPLES=OFF -DENABLE_TOOLS=OFF -DENABLE_DOCS=OFF
}

build_vpx() {
 fetch vpx; license vpx
 # generic-gnu uses portable C and does not accept --disable-asm.
 # Its default linker is host gcc even when CC points at Android Clang.
 env CC="$CC" CXX="$CXX" LD="$CC" AR="$AR" AS="$CC" STRIP="$STRIP" \
  ./configure --target=generic-gnu --prefix="$P" --enable-pic --disable-shared --enable-static --disable-examples --disable-tools --disable-docs --disable-unit-tests --disable-webm-io --disable-libyuv || {
   [[ ! -f config.log ]] || tail -n 120 config.log >&2
   return 1
  }
 make -j"$JOBS"; make install
}

build_srt() {
 fetch srt; license srt; cmake_build . -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DENABLE_APPS=OFF -DENABLE_TESTING=OFF -DUSE_OPENSSL_PC=ON -DOPENSSL_ROOT_DIR="$P" -DOPENSSL_USE_STATIC_LIBS=TRUE
}

build_xml2() {
 fetch xml2; license xml2
 cmake_build . -DLIBXML2_WITH_PROGRAMS=OFF -DLIBXML2_WITH_TESTS=OFF -DLIBXML2_WITH_PYTHON=OFF -DLIBXML2_WITH_ICONV=OFF -DLIBXML2_WITH_ICU=OFF -DLIBXML2_WITH_LZMA=OFF -DLIBXML2_WITH_MODULES=OFF
 pkg-config --print-errors --static --exists libxml-2.0
}

build_lc3() {
 fetch lc3; license lc3
 meson_build -Dtools=false -Dpython=false
 pkg-config --print-errors --static --exists lc3
}

build_qrencode() {
 fetch qrencode; license qrencode
 cmake_build . -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITHOUT_PNG=ON
 pkg-config --print-errors --static --exists libqrencode
}

build_vidstab() {
 fetch vidstab; license vidstab
 cmake_build . -DUSE_OMP=OFF -DSSE2_FOUND=FALSE
 pkg-config --print-errors --static --exists vidstab
}

build_xz() {
 fetch xz; license xz
 cmake_build . -DXZ_NLS=OFF -DXZ_ASM_I386=OFF -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF -DXZ_TOOL_LZMAINFO=OFF -DXZ_TOOL_SCRIPTS=OFF -DBUILD_TESTING=OFF
 test -f "$P/lib/liblzma.a"
 pkg-config --print-errors --static --exists liblzma
}

build_gme() {
 fetch gme; license gme
 cmake_build . -DGME_BUILD_SHARED=OFF -DGME_BUILD_STATIC=ON -DGME_BUILD_TESTING=OFF -DGME_BUILD_EXAMPLES=OFF -DGME_ZLIB=ON -DLIB_SUFFIX=
 # Android uses libc++, supplied by the FFmpeg C++ link driver.
 sed -i 's/-lstdc++\([[:space:]]\|$\)/\1/g' "$P/lib/pkgconfig/libgme.pc"
 pkg-config --print-errors --static --exists libgme
}

build_ilbc() {
 fetch ilbc; license ilbc
 cmake_build .
 test -f "$P/lib/libilbc.a"
}

# GPU dependencies are appended to the portable checkpoint chain, API 24 only.
build_vulkan_headers() {
 fetch vulkan_headers; license vulkan_headers
 cmake_build . -DVULKAN_HEADERS_ENABLE_TESTS=OFF -DVULKAN_HEADERS_ENABLE_INSTALL=ON
 test -f "$P/include/vulkan/vulkan.h"
 test -f "$P/share/vulkan/registry/vk.xml"
}

build_spirv_headers() {
 fetch spirv_headers; license spirv_headers
 cmake_build . -DSPIRV_HEADERS_ENABLE_TESTS=OFF -DSPIRV_HEADERS_ENABLE_INSTALL=ON
 test -f "$P/include/spirv/unified1/spirv.h"
}

build_glslang() {
 fetch glslang; license glslang
 # Target library for libplacebo's runtime GLSL compilation. No target executables,
 # HLSL frontend or SPIRV-Tools optimizer needed. Host compiler is separate.
 cmake_build . -DGLSLANG_ENABLE_INSTALL=ON -DGLSLANG_TESTS=OFF -DENABLE_GLSLANG_BINARIES=OFF -DENABLE_OPT=OFF -DENABLE_HLSL=OFF -DENABLE_SPVREMAPPER=OFF -DBUILD_EXTERNAL=OFF -DENABLE_PCH=OFF
 test -f "$P/lib/libglslang.a"
 test -f "$P/lib/libSPIRV.a"
 test -f "$P/include/glslang/build_info.h"
}

build_placebo() {
 fetch placebo; license placebo
 # Use the same pinned Vulkan headers and registry in FFmpeg and libplacebo.
 # Upstream prefers its bundled headers, so replace that checkout deliberately.
 rm -rf 3rdparty/Vulkan-Headers
 mkdir -p 3rdparty/Vulkan-Headers/include 3rdparty/Vulkan-Headers/registry
 cp -R "$P/include/vulkan" "$P/include/vk_video" 3rdparty/Vulkan-Headers/include/
 cp "$P/share/vulkan/registry/vk.xml" 3rdparty/Vulkan-Headers/registry/
 # Meson find_library does not reliably search cross-file -L link arguments.
 # Pass the target prefix directly to every glslang archive lookup. The
 # upstream glslang 15.x recipe already succeeded; do not invalidate it.
 python3 - "$P/lib" <<'PY'
import pathlib, re, sys
p = pathlib.Path("src/glsl/meson.build")
s = p.read_text()
s, count = re.subn(r"cxx\.find_library\(('[^']+'),", lambda m: "cxx.find_library(" + m[1] + ", dirs: [" + repr(sys.argv[1]) + "],", s)
if count != 9:
    raise SystemExit(f"Unexpected libplacebo glslang lookup count: {count}")
s = s.replace("'glslang-default-resource-limits', dirs: [" + repr(sys.argv[1]) + "], required: false", "'glslang-default-resource-limits', dirs: [" + repr(sys.argv[1]) + "], static: true, required: true")
p.write_text(s)
PY
 for archive in libSPIRV.a libglslang.a libglslang-default-resource-limits.a; do
  test -f "$P/lib/$archive"
 done
 # Force static glslang; no host Vulkan loader, no desktop graphics backends.
 # FFmpeg passes vkGetInstanceProcAddr from its dynamically loaded Android loader.
 meson setup _android --cross-file "$S/android.ini" --prefix "$P" --libdir lib --default-library static -Dbuildtype=release -Db_staticpic=true -Dprefer_static=true -Dvulkan=enabled -Dvk-proc-addr=disabled -Dglslang=enabled -Dshaderc=disabled -Dopengl=disabled -Dgl-proc-addr=disabled -Dd3d11=disabled -Dlcms=disabled -Dlibdovi=disabled -Dunwind=disabled -Dxxhash=disabled -Ddemos=false -Dtests=false -Dbench=false -Dfuzz=false || {
  [[ ! -f _android/meson-logs/meson-log.txt ]] || tail -n 180 _android/meson-logs/meson-log.txt >&2
  return 1
 }
 meson compile -C _android -j "$JOBS"
 meson install -C _android
 test -f "$P/lib/libplacebo.a"
 pkg-config --print-errors --static --exists 'libplacebo >= 7.351.0'
 test "$(pkg-config --variable=pl_has_vulkan libplacebo)" = 1
 test "$(pkg-config --variable=pl_has_glslang libplacebo)" = 1
 # Ensure the static C++ archives are visible in the FFmpeg configure link probe.
 # Meson may omit find_library dependencies from the generated .pc file.
 # Explicitly append the required libraries in dependent-first order.
 sed -i '/^Libs.private:/s/$/ -lglslang-default-resource-limits -lSPIRV -lglslang -lm/' "$P/lib/pkgconfig/libplacebo.pc"
 if ! grep -q '^Libs.private:' "$P/lib/pkgconfig/libplacebo.pc"; then
  printf '%s\n' 'Libs.private: -lglslang-default-resource-limits -lSPIRV -lglslang -lm' >> "$P/lib/pkgconfig/libplacebo.pc"
 fi
 # A real target link probe catches missing C++/SPIRV dependencies before
 # saving this checkpoint or starting FFmpeg's generic configure probes.
 read -r -a pl_cflags <<< "$(pkg-config --static --cflags libplacebo)"
 read -r -a pl_libs <<< "$(pkg-config --static --libs libplacebo)"
 printf '%s\n' '#include <libplacebo/vulkan.h>' 'int main(void) { return pl_vulkan_create(0, 0) == 0; }' > _android/placebo-probe.c
 "$CC" "${pl_cflags[@]}" -c _android/placebo-probe.c -o _android/placebo-probe.o
 "$CXX" _android/placebo-probe.o "${pl_libs[@]}" -lm -o _android/placebo-probe
}

build_opencl_headers() {
 fetch opencl_headers; license opencl_headers
 cmake_build . -DBUILD_TESTING=OFF -DOPENCL_HEADERS_BUILD_TESTING=OFF -DOPENCL_HEADERS_BUILD_CXX_TESTS=OFF
 test -f "$P/include/CL/cl.h"
}

register_stage openssl build_openssl
register_stage ogg build_ogg
register_stage opus build_opus
register_stage vorbis build_vorbis
register_stage lame build_lame
register_stage speex build_speex
register_stage soxr build_soxr
register_stage freetype build_freetype
register_stage fribidi build_fribidi
register_stage harfbuzz build_harfbuzz
# Only invalidate the x86 checkpoint chain: other ABIs keep their recipe.
if [[ "$ABI" == x86 ]]; then
 build_libass() {
  fetch libass; license libass; auto_build --disable-fontconfig --disable-require-system-font-provider --disable-asm
 }
fi
register_stage libass build_libass
register_stage webp build_webp
register_stage openjpeg build_openjpeg
register_stage zimg build_zimg
register_stage x264 build_x264
register_stage x265 build_x265
register_stage dav1d build_dav1d
register_stage aom build_aom
register_stage vpx build_vpx
register_stage srt build_srt
register_stage xml2 build_xml2
register_stage lc3 build_lc3
register_stage qrencode build_qrencode
register_stage vidstab build_vidstab
register_stage xz build_xz
register_stage gme build_gme
register_stage ilbc build_ilbc
if [[ "$API" == 24 && ${ENABLE_GPU:-1} == 1 ]]; then
 register_stage vulkan_headers build_vulkan_headers
 register_stage spirv_headers build_spirv_headers
 register_stage glslang build_glslang
 register_stage placebo build_placebo
fi
# OpenCL is independent of Vulkan and available for both API profiles.
if [[ ${ENABLE_OPENCL:-1} == 1 ]]; then
 register_stage opencl_headers build_opencl_headers
fi
# Disable background Git maintenance (including submodules) while archiving clones.
# This affects only source acquisition, not installed dependency contents, so keep
# the common build fingerprint stable and reuse earlier valid checkpoints.
export GIT_CONFIG_COUNT=3
export GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false
export GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
export GIT_CONFIG_KEY_2=gc.autoDetach GIT_CONFIG_VALUE_2=false
# An interrupted tar must never be reused as a completed source archive.
find "$CACHE/sources" -maxdepth 1 -name "*.tmp" -delete
run_stages

# Keep dependency archives internal to the SDK shared objects.
if find "$P/lib" -maxdepth 1 -name '*.so*' | grep -q .; then echo "Unexpected shared dependency" >&2; exit 1; fi
cp "$ROOT/scripts/dependencies.lock" "$P/.complete"
