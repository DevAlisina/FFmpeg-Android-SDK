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

The default build requests the external codecs, TLS, SRT, subtitle rendering and image libraries listed in scripts/full.features. Dependencies are built as static PIC libraries and linked into the seven FFmpeg shared objects. The dependency prefix is cached per ABI/API and build recipe. Set BUILD_EXTERNAL_DEPS=0 to troubleshoot the upstream-only configuration locally; CI always builds the extended SDK. The API 24 profile includes Vulkan and libplacebo; API 21 includes optional OpenCL but not Vulkan. Source revisions and dependency notices are included in the SDK.

## Extended portable libraries

The extended profile additionally builds libxml2 (DASH/XML), LC3 audio, QR generation, vid.stab stabilization, XZ/liblzma, Game Music Emu and iLBC. These are required in both API profiles; configure checks their actual activation. All are appended after the existing SRT checkpoint. No FFmpeg command-line programs are built.

Upstream references: [FFmpeg configure](https://github.com/FFmpeg/FFmpeg/blob/master/configure), [FFmpeg license](https://github.com/FFmpeg/FFmpeg/blob/master/LICENSE.md), [Android native APIs](https://developer.android.com/ndk/guides/stable_apis). The SDK remains GPL v3 or later; nonfree configurations are not enabled.

### Deferred compatibility work

JPEG XL, SVT-AV1, VMAF, Rubber Band, libssh, librist, Theora, and other portable optional integrations require separate dependency and ABI validation. Desktop-only capture/audio drivers and vendor-specific PC accelerators are not targeted. No claim is made that all portable libraries have been integrated or that device runtime tests have passed.

## GPU profile (API 24)

API 24 builds Vulkan and libplacebo by default; API 21 retains the portable profile with optional OpenCL. Set `ENABLE_GPU=0` for an API 24 build without Vulkan/libplacebo. No Vulkan loader is bundled: FFmpeg dynamically opens Android's system loader and supplies its function pointers to libplacebo. The GPU profile uses Vulkan-Headers 1.4.321, SPIRV-Headers 1.4.321.0, glslang 15.4.0 and libplacebo 7.351.0, with static PIC target dependencies. The host glslang executable compiles FFmpeg's embedded shaders; the target glslang library compiles libplacebo shaders at runtime. The host compiler can be supplied via `HOST_GLSLC` (absolute executable path).

Android API 24 is the loader minimum, not a guarantee of suitable hardware. FFmpeg 9.1 requests Vulkan 1.3 at instance creation, libplacebo requires Vulkan 1.2 or later, and individual shaders/filters and Vulkan Video require additional features/extensions. Applications must probe device initialization and fall back to CPU/MediaCodec if unavailable. The AAR manifest does not require Vulkan hardware. No CLI tools are enabled.

References: [Android NDK native APIs](https://developer.android.com/ndk/guides/stable_apis), [FFmpeg 9.1 configure](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure), [libplacebo 7.351.0](https://github.com/haasn/libplacebo/tree/v7.351.0), [glslang 15.4.0](https://github.com/KhronosGroup/glslang/tree/15.4.0).

## Optional OpenCL (API 21 and 24)

Both profiles enable FFmpeg OpenCL filters independently of Vulkan. Set `ENABLE_OPENCL=0` to omit OpenCL. FFmpeg 9.1 requires OpenCL 1.2-compatible headers; pinned Khronos headers are v2025.07.22. A private static dispatcher forwards OpenCL 1.x core calls and the optional OpenCL 2.0 command queue constructor to an accessible vendor implementation loaded by public library name at runtime. No vendor binary or ICD loader is bundled, no system paths are bypassed, and no mandatory DT_NEEDED for libOpenCL.so is introduced. The Khronos ICD loader alone is not a device implementation; using the device's public OpenCL entry point accommodates ICD and direct implementations.

The dispatcher checks platform availability once, retains its handle for process lifetime, and returns errors/null for missing symbols. The AAR declares libOpenCL.so and libOpenCL-pixel.so optional with uses-native-library (Android 12+ target SDK requirements). Native SDK users must add equivalent optional declarations to their application manifest where applicable. These declarations cannot grant access to a private driver. API 21 is the SDK build floor, not an OpenCL availability guarantee. Applications should try av_hwdevice_ctx_create with AV_HWDEVICE_TYPE_OPENCL and fall back to software filters on failure. Device image support and extensions remain device-specific. No automatic GPU fallback is provided by FFmpeg itself.

Host dispatch tests exercise available and unavailable mock drivers and missing symbols on each CI build. Actual GPU execution requires device testing.

References: [FFmpeg 9.1 configure](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure), [Khronos OpenCL headers](https://github.com/KhronosGroup/OpenCL-Headers/tree/v2025.07.22), [Khronos ICD loader](https://github.com/KhronosGroup/OpenCL-ICD-Loader), [Android uses-native-library](https://developer.android.com/guide/topics/manifest/uses-native-library-element).
