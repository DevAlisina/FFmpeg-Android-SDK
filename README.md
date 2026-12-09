# FFmpeg Android SDK

FFmpeg shared libraries for Android with CMake and AAR/Prefab integration. Default FFmpeg 9.1, Android NDK r28c.

## Build

Four ABIs: arm64-v8a, armeabi-v7a, x86, x86_64. API profiles: 21 and 24. Both request MediaCodec and JNI; API 24 adds Android camera input.

Install the Linux x86_64 Android NDK, make, curl, xz, nasm, pkg-config, Python 3, CMake, Ninja, Meson, Git, Perl, Autoconf, Automake, Libtool and gettext.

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

The default build requests the external codecs, TLS, SRT, subtitle rendering and image libraries listed in scripts/full.features. Dependencies are built as static PIC libraries and linked into the seven FFmpeg shared objects. The dependency prefix is cached per ABI/API and build recipe. Set BUILD_EXTERNAL_DEPS=0 to troubleshoot the upstream-only configuration locally; CI always builds the extended SDK. GPU backends and additional dependencies are tracked for subsequent integration. Source revisions and dependency notices are included in the SDK.

## Extended portable libraries

The extended profile additionally builds libxml2 (DASH/XML), LC3 audio, QR generation, vid.stab stabilization, XZ/liblzma, Game Music Emu and iLBC. These are required in both API profiles; configure checks their actual activation. All are appended after the existing SRT checkpoint. No FFmpeg command-line programs are built.

Upstream references: [FFmpeg configure](https://github.com/FFmpeg/FFmpeg/blob/master/configure), [FFmpeg license](https://github.com/FFmpeg/FFmpeg/blob/master/LICENSE.md), [Android native APIs](https://developer.android.com/ndk/guides/stable_apis). The SDK remains GPL v3 or later; nonfree configurations are not enabled.

### Deferred compatibility work

Vulkan (Android API 24+ loader, runtime device capability and modern headers/shader compiler), OpenCL (no portable public Android NDK loader), libplacebo, JPEG XL, SVT-AV1, VMAF, Rubber Band, libssh, librist, Theora, and other portable optional integrations require separate dependency and ABI validation. Desktop-only capture/audio drivers and vendor-specific PC accelerators are not targeted. No claim is made that all portable libraries have been integrated or that device runtime tests have passed.
