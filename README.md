# FFmpeg Android SDK

FFmpeg shared libraries for Android with CMake and AAR/Prefab integration. Default FFmpeg 9.1, Android NDK r28c.

## Build

Four ABIs: arm64-v8a, armeabi-v7a, x86, x86_64. API profiles: 21 and 24. Both request MediaCodec and JNI; API 24 adds Android camera input.

Install the Linux x86_64 Android NDK, make, curl, xz, nasm, pkg-config, Python 3 and CMake.

```sh
export ANDROID_NDK_HOME=/path/to/ndk/28.2.13676358
bash scripts/build.sh arm64-v8a 21
```

Set FFMPEG_VERSION to select a release and FFMPEG_SHA256 to check a trusted source digest. Output: dist/api21/arm64-v8a/.

## CMake

```cmake
find_package(FFmpeg CONFIG REQUIRED)
target_link_libraries(my_native_target PRIVATE FFmpeg::avformat FFmpeg::avcodec FFmpeg::avutil)
```

Set FFmpeg_DIR to the SDK's lib/cmake/FFmpeg directory and package the shared libraries for the corresponding ABI. Select one API profile per application build.

## CI

GitHub Actions builds eight ABI/API combinations, validates ELF metadata and links a consumer smoke library. Each build uploads a native SDK archive; a second job assembles an AAR per API profile.

The CI caches the NDK, release source archives, and C/C++ compiler objects using ccache, isolated by ABI and API. On 32-bit x86, external and inline assembly optimizations are disabled to avoid non-PIC relocations; x86_64 and ARM retain their existing optimizations.

## Dependencies

The baseline enables built-in codecs, formats, filters, network support and zlib. Use DEPS_PREFIX and FEATURES_FILE to add target-built external libraries and configure flags. External TLS, subtitle rendering and codec dependencies are not bundled yet. Include applicable license notices and corresponding source when distributing binaries.
