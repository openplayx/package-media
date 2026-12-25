#!/usr/bin/env bash
# Builds libmpv for one target from the pinned sources in tool/mpv-deps.tsv.
# Its own dependencies (libass, libplacebo, freetype, harfbuzz, fribidi) are
# linked statically; FFmpeg is package-ffmpeg's shared build, so the app has
# one FFmpeg for media processing and playback.
#
#   tool/build_mpv.sh <target>
#   targets: macos-arm64 macos-x86_64 ios-arm64 ios-sim-arm64 ios-sim-x86_64
#            tvos-arm64 tvos-sim-arm64
#            android-arm64-v8a android-armeabi-v7a android-x86_64 (ANDROID_NDK_HOME)
#            linux-x86_64 linux-arm64 (on a matching Linux host)
#            windows-x86_64 (MSYS2 with MinGW-w64 gcc, meson, ninja, pkgconf)
#
# Env:    OPX_FFMPEG_PACKAGE  package-ffmpeg checkout (default ../ffmpeg-package)
# Output: third_party/mpv/<target>/lib/libmpv.2.dylib (git-ignored), whose
#         FFmpeg references are @rpath/lib<name>.<major>.dylib;
#         tool/make_mpv_frameworks.sh maps them to the FFmpeg frameworks.
set -euo pipefail
target="${1:?usage: build_mpv.sh <target>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
ffmpeg_package="$(cd "${OPX_FFMPEG_PACKAGE:-$root/../ffmpeg-package}" && pwd)"
work="$root/third_party"
deps="$work/mpv-deps/$target"
prefix="$work/mpv/$target"
ffmpeg="$ffmpeg_package/third_party/ffmpeg/$target"
source "$root/tool/native_sdk_guard.sh"
opx_sdk_only "$prefix/BUILDINFO" "$prefix/BUILD_FINGERPRINT" "$prefix/lib"
for tool in meson ninja pkg-config python3; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done

MPV_GIT_URL="${OPX_MPV_GIT_URL:-https://github.com/openplayx/mirror-mpv.git}"
MPV_REVISION=75f4c92d45ba9681ffa19e7cf01bee2f8d6e98ea

fingerprint="$( { echo "$target"; echo "$MPV_REVISION"; cat "$0" "$root/tool/mpv-deps.tsv" "$root/tool/android/mediakitandroidhelper.c" "$root/tool/patches/android-egl-hdr.patch" "$root/tool/patches/libmpv-renderer-capabilities.patch" "$root/tool/patches/dvd-menu-buttons.patch" "$root/tool/patches/still-menu-seek.patch"; cat "$ffmpeg/BUILD_FINGERPRINT" 2>/dev/null || true; } |
  { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi; } | cut -d ' ' -f 1)"
# opx:apple-mobile-only-begin (not part of other targets' SDK recipe, see build's sdk.py)
case "$target" in ios-*|tvos-*)
  fingerprint="$({ echo "$fingerprint"; cat "$root/tool/patches/apple-mobile.patch"; } | shasum -a 256 | cut -d ' ' -f 1)" ;;
esac
# opx:apple-mobile-only-end
# opx:windows-only-begin
case "$target" in windows-*)
  fingerprint="$({ echo "$fingerprint"; cat "$root/tool/patches/dvd-subtitle-palette.patch"; } |
    { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi; } | cut -d ' ' -f 1)" ;;
esac
# opx:windows-only-end
# opx:linux-only-begin
case "$target/${OPX_MPV_WAYLAND:-0}" in linux-*/1) fingerprint="$fingerprint-wayland" ;; esac
# opx:linux-only-end
# Windows: libmpv staged inside libs/media_kit_libs_windows_video (its CMake
# looks there; see below).
stage_windows() {
  local staged="$root/libs/media_kit_libs_windows_video/windows/libmpv"
  rm -rf "$staged" && cp -R "$prefix/media_kit" "$staged"
}
if [ -f "$prefix/BUILD_FINGERPRINT" ] && [ "$(cat "$prefix/BUILD_FINGERPRINT")" = "$fingerprint" ]; then
  echo "libmpv $target is current"
  [[ "$target" != windows-* ]] || stage_windows
  exit 0
fi

# FFmpeg first: libmpv links exactly the build the app embeds.
case "$target" in
  macos-*) bash "$ffmpeg_package/tool/ensure_ffmpeg_apple.sh" macos ;;
  ios-*) bash "$ffmpeg_package/tool/ensure_ffmpeg_apple.sh" ios ;;
  tvos-*) bash "$ffmpeg_package/tool/ensure_ffmpeg_apple.sh" tvos ;;
  windows-*)
    if [ ! -f "$ffmpeg/BUILDINFO" ] ||
      [ "$(cat "$ffmpeg/BUILD_FINGERPRINT" 2>/dev/null)" != "$(bash "$ffmpeg_package/tool/build_fingerprint.sh" "$target")" ]; then
      bash "$ffmpeg_package/tool/build_ffmpeg.sh" "$target"
    fi ;;
  android-*|linux-*)
    if [ ! -f "$ffmpeg/lib/libavformat.so" ] ||
      [ "$(cat "$ffmpeg/BUILD_FINGERPRINT" 2>/dev/null)" != "$(bash "$ffmpeg_package/tool/build_fingerprint.sh" "$target")" ]; then
      bash "$ffmpeg_package/tool/build_ffmpeg.sh" "$target"
    fi ;;
  *) echo "unsupported target $target" >&2; exit 1 ;;
esac

jobs="${OPX_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || nproc)}"
swift_flags=''
apple_link=''
# Font provider for libass: Core Text on Apple platforms (default).
libass_options=(-Dfontconfig=disabled -Ddirectwrite=disabled)
case "$target" in
  macos-*|ios-*|tvos-*)
    arch="${target##*-}"
    case "$target" in
      macos-*) sdk=macosx; min=12.0; deployment="-mmacosx-version-min=$min" ;;
      ios-sim-*) sdk=iphonesimulator; min=15.0; deployment="-mios-simulator-version-min=$min" ;;
      ios-*) sdk=iphoneos; min=15.0; deployment="-miphoneos-version-min=$min" ;;
      tvos-sim-*) sdk=appletvsimulator; min=15.0; deployment="-target $arch-apple-tvos$min-simulator" ;;
      tvos-*) sdk=appletvos; min=15.0; deployment="-target $arch-apple-tvos$min" ;;
    esac
    sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
    cc="$(xcrun --sdk "$sdk" -f clang)"; cxx="$(xcrun --sdk "$sdk" -f clang++)"
    ar="$(xcrun --sdk "$sdk" -f ar)"; strip_tool="$(xcrun --sdk "$sdk" -f strip)"
    flags="-arch $arch -isysroot $sysroot $deployment"
    system=darwin; cpu="$arch"
    if [ "$arch" = arm64 ]; then family=aarch64; else family=x86_64; fi
    # Room for make_mpv_frameworks.sh to rewrite the install names.
    apple_link="-Wl,-headerpad_max_install_names $flags"
    case "$target" in
      macos-*)
        # Cocoa parts of mpv are Swift; compile them for the target architecture.
        swift_flags="-target $arch-apple-macos$min -sdk $sysroot"
        platform_options=(-Dvideotoolbox-gl=enabled -Dcoreaudio=enabled) ;;
      *)
        # OpenGL ES with VideoToolbox interop, AudioUnit output; no Cocoa/Swift.
        platform_options=(-Dios-gl=enabled -Daudiounit=enabled -Dcocoa=disabled
          -Dswift-build=disabled -Dcoreaudio=disabled -Davfoundation=disabled
          -Dvideotoolbox-gl=disabled) ;;
    esac
    ;;
  android-*)
    abi="${target#android-}"
    ndk="${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME}"
    tc="$ndk/toolchains/llvm/prebuilt/$(uname -s | tr A-Z a-z)-x86_64/bin"
    case "$abi" in
      arm64-v8a) triple=aarch64-linux-android; family=aarch64; cpu=aarch64 ;;
      armeabi-v7a) triple=armv7a-linux-androideabi; family=arm; cpu=armv7 ;;
      x86_64) triple=x86_64-linux-android; family=x86_64; cpu=x86_64 ;;
      *) echo "unknown ABI $abi" >&2; exit 1 ;;
    esac
    cc="$tc/${triple}24-clang"; cxx="$tc/${triple}24-clang++"
    ar="$tc/llvm-ar"; strip_tool="$tc/llvm-strip"
    # 16 KB pages (Android 15+); C++ dependencies use the static runtime.
    flags="-fPIC"
    link_flags="-Wl,-z,max-page-size=16384 -static-libstdc++"
    system=android
    # No system font provider on Android: fonts come from mpv's font options.
    libass_options+=(-Drequire-system-font-provider=false)
    # EGL/GLES output for media_kit's Surface, AAudio/OpenSL ES/AudioTrack.
    platform_options=(-Degl-android=enabled -Dandroid-media-ndk=enabled -Daaudio=enabled
      -Dopensles=enabled -Daudiotrack=enabled -Diconv=disabled)
    ;;
  windows-x86_64)
    if [ "$(uname -s)" = Linux ]; then
      win() { printf '%s' "$1"; }
      cc=x86_64-w64-mingw32-gcc; cxx=x86_64-w64-mingw32-g++
      ar=x86_64-w64-mingw32-ar; strip_tool=x86_64-w64-mingw32-strip
      windres_bin=x86_64-w64-mingw32-windres
      dlltool_bin=x86_64-w64-mingw32-dlltool
      pkgconf_bin=pkg-config; objdump_bin=x86_64-w64-mingw32-objdump
      mingw_cc=x86_64-w64-mingw32-gcc; objcopy_bin=x86_64-w64-mingw32-objcopy
    else
      # Native MinGW-w64 tools see Windows paths only: every path meson, gcc or
      # pkgconf gets is converted, and pkgconf derives prefixes from the .pc
      # location (package-ffmpeg's .pc files carry MSYS paths).
      win() { cygpath -m "$1"; }
      cc="$(win "$(command -v gcc)")"; cxx="$(win "$(command -v g++)")"
      ar="$(win "$(command -v ar)")"; strip_tool="$(win "$(command -v strip)")"
      windres_bin=""
      pkgconf_bin="$(win "$(command -v pkgconf)")"; objdump_bin=objdump
      mingw_cc=gcc; objcopy_bin=objcopy
    fi
    # DWARF for crash reports; split from the shipped DLL after install.
    flags="-g"
    # One DLL without libgcc/libstdc++/winpthread DLLs (as package-ffmpeg's).
    # Not a global -static: it would take MSYS2's static FFmpeg archives for
    # -lavcodec instead of package-ffmpeg's DLL import libraries. Static
    # copies of the runtime libraries (winpthread also as libpthread) sit in
    # the first -L directory, found before MinGW's DLL import libraries.
    runtime="$work/mpv-build/$target/runtime"
    mkdir -p "$runtime"
    for lib in winpthread stdc++; do cp "$("$mingw_cc" -print-file-name=lib$lib.a)" "$runtime/"; done
    cp "$runtime/libwinpthread.a" "$runtime/libpthread.a"
    link_flags="-L$(win "$runtime") -static-libgcc -static-libstdc++ -lstdc++ -Wl,--build-id"
    system=windows; cpu=x86_64; family=x86_64
    libass_options=(-Dfontconfig=disabled -Ddirectwrite=enabled)
    # Render API over the app's OpenGL (ANGLE in media_kit_video); WASAPI.
    # MSYS2's packages (pulled in by its ffmpeg for the sample tools) must not
    # be autodetected (meson also looks through CMake): shaderc, disc and
    # SDL/OpenAL/JACK support are not used by the render API.
    platform_options=(-Dgl-win32=enabled -Dwasapi=enabled -Dd3d11=disabled
      -Dd3d-hwaccel=enabled -Diconv=disabled -Dwin32-smtc=disabled
      -Dshaderc=disabled -Dspirv-cross=disabled -Dlibbluray=disabled -Ddvdnav=disabled
      -Dcdda=disabled -Dopenal=disabled -Djack=disabled -Dsdl2-audio=disabled
      -Dsdl2-video=disabled -Dsdl2-gamepad=disabled -Dsixel=disabled -Dcaca=disabled
      -Djpeg=disabled)
    ;;
  linux-*)
    case "$target/$(uname -m)" in linux-arm64/aarch64|linux-x86_64/x86_64) ;; *) echo "build $target on a matching Linux host" >&2; exit 1 ;; esac
    cc=gcc; cxx=g++; ar=ar; strip_tool=strip
    flags="-fPIC"
    # Next to FFmpeg in the app's lib/; C++ dependencies keep libstdc++ static.
    link_flags="-Wl,-rpath,\$ORIGIN -static-libstdc++"
    system=linux; cpu="$(uname -m)"; family="$cpu"
    # System Fontconfig for libass; render API over EGL; PulseAudio/ALSA.
    libass_options=(-Dfontconfig=enabled -Ddirectwrite=disabled)
    platform_options=(-Degl=enabled -Dpulse=enabled -Dalsa=enabled -Dx11=disabled
      -Dwayland=disabled -Ddrm=disabled -Dgbm=disabled -Dvaapi=disabled -Dvdpau=disabled)
    ;;
esac
mkdir -p "$work/downloads" "$deps/lib/pkgconfig"
cross="$deps/cross.txt"
quote() { local out='' w; for w in $1; do out="$out'$w', "; done; printf '[%s]' "${out%, }"; }
{
  echo "[binaries]"
  echo "c = '$cc'"; echo "cpp = '$cxx'"; echo "objc = '$cc'"; echo "objcpp = '$cxx'"
  echo "ar = '$ar'"; echo "strip = '$strip_tool'"
  if [ "$system" = windows ]; then
    [ -z "${windres_bin:-}" ] || echo "windres = '$windres_bin'"
    [ -z "${dlltool_bin:-}" ] || echo "dlltool = '$dlltool_bin'"
    echo "pkg-config = ['$pkgconf_bin', '--define-prefix']"
  else
    echo "pkg-config = 'pkg-config'"
  fi
  # x86 assembly (libass, dav1d-style code) needs nasm named in the cross file.
  if command -v nasm >/dev/null; then
    nasm_bin="$(command -v nasm)"; [ "$system" = windows ] && command -v cygpath >/dev/null 2>&1 && nasm_bin="$(cygpath -m "$nasm_bin")"
    echo "nasm = '$nasm_bin'"
  fi
  echo "[built-in options]"
  for lang in c cpp objc objcpp; do
    echo "${lang}_args = $(quote "$flags")"; echo "${lang}_link_args = $(quote "$flags ${link_flags:-}")"
  done
  echo "[host_machine]"
  echo "system = '$system'"; echo "cpu_family = '$family'"; echo "cpu = '$cpu'"; echo "endian = 'little'"
} > "$cross"
# Our dependencies exist only as static libraries. On Linux, desktop system
# libraries (Fontconfig, ...) must link dynamically: their static archives are
# not position-independent, so meson must not prefer them.
prefer_static=--prefer-static
[ "$system" = linux ] && prefer_static=''
# Only the pinned dependencies and package-ffmpeg are visible, never the host's.
# Paths for native tools: Windows form on Windows, unchanged elsewhere.
tp() { if [ "$system" = windows ] && command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
if [ "$system" = windows ]; then
  # With --prefer-static, meson resolves -lavformat to a static archive in any
  # library directory and took MSYS2's static FFmpeg (C:/msys64/mingw64/lib)
  # over package-ffmpeg's DLL import libraries. Copies of the import libraries
  # named lib*.a, in package-ffmpeg's lib directory (searched first), win.
  for implib in "$ffmpeg"/lib/lib*.dll.a; do
    [ -e "$implib" ] || { echo "no FFmpeg import libraries in $ffmpeg/lib" >&2; exit 1; }
    cp "$implib" "${implib%.dll.a}.a"
  done
fi
# The FFmpeg prefix may come from a CI cache built in another checkout, and
# FFmpeg writes absolute libdir/includedir into its pkg-config files: point
# them at this location (otherwise the headers "are not found").
for pc in "$ffmpeg"/lib/pkgconfig/*.pc; do
  [ -e "$pc" ] || continue
  sed -i.orig -e "s#^prefix=.*#prefix=$(tp "$ffmpeg")#" -e "s#^libdir=.*#libdir=$(tp "$ffmpeg/lib")#" \
    -e "s#^includedir=.*#includedir=$(tp "$ffmpeg/include")#" "$pc" && rm -f "$pc.orig"
done
export PKG_CONFIG_LIBDIR="$deps/lib/pkgconfig:$ffmpeg/lib/pkgconfig"
if [ "$system" = windows ] && command -v cygpath >/dev/null 2>&1; then
  PKG_CONFIG_LIBDIR="$(tp "$deps/lib/pkgconfig");$(tp "$ffmpeg/lib/pkgconfig")"
fi
if [ "$system" = linux ]; then
  # Desktop system libraries (Fontconfig, EGL, PulseAudio, ALSA) are linked
  # dynamically from the distribution.
  PKG_CONFIG_LIBDIR="$PKG_CONFIG_LIBDIR:$(pkg-config --variable pc_path pkg-config)"
fi
if [ "$system" = windows ]; then
  # Native D3D11 output additionally needs target shaderc / SPIRV-Cross.
  # Keep our FFmpeg first; never fall back to host-Linux shader libraries.
  if command -v cygpath >/dev/null 2>&1; then
    PKG_CONFIG_LIBDIR="$PKG_CONFIG_LIBDIR;${OPX_DESKTOP_HDR_PKGCONFIG:-$(pkgconf --variable pc_path pkg-config)}"
  else
    PKG_CONFIG_LIBDIR="$PKG_CONFIG_LIBDIR:${OPX_DESKTOP_HDR_PKGCONFIG:-/usr/x86_64-w64-mingw32/lib/pkgconfig}"
  fi
fi
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"
unset CC CXX CFLAGS CXXFLAGS LDFLAGS CPPFLAGS OBJC OBJCFLAGS

fetch() { # name → extracted source directory
  local name="$1" checksum url archive dir
  read -r _ checksum url < <(awk -v n="$name" '$1 == n' "$root/tool/mpv-deps.tsv")
  archive="$work/downloads/$checksum.tar"
  if [ ! -f "$archive" ]; then
    local downloaded=0
    if [ -n "${OPX_SOURCE_MIRROR:-}" ]; then
      if curl -fsSL --retry 3 "${OPX_SOURCE_MIRROR%/}/sha256/$checksum/$name.tar" -o "$archive.part"; then
        downloaded=1
      elif [ "${OPX_SOURCE_MIRROR_ONLY:-0}" = 1 ]; then
        rm -f "$archive.part"
        echo "Source mirror miss (OPX_SOURCE_MIRROR_ONLY=1): $name ($checksum)" >&2
        exit 1
      fi
    fi
    if [ "$downloaded" -eq 0 ]; then
      if [ "${OPX_SOURCE_MIRROR_ONLY:-0}" = 1 ]; then
        echo "OPX_SOURCE_MIRROR is required when OPX_SOURCE_MIRROR_ONLY=1" >&2
        exit 1
      fi
      curl -fL --retry 3 "$url" -o "$archive.part"
    fi
    mv "$archive.part" "$archive"
  fi
  local actual; actual="$(shasum -a 256 "$archive" 2>/dev/null || sha256sum "$archive")"
  [ "${actual%% *}" = "$checksum" ] || { echo "$name checksum mismatch" >&2; exit 1; }
  dir="$work/mpv-src/$target/$name"
  rm -rf "$dir" && mkdir -p "$dir"
  tar xf "$archive" -C "$dir" --strip-components=1
  printf '%s' "$dir"
}
meson_build() { # name source [meson options...]
  local name="$1" source="$2"; shift 2
  local build="$work/mpv-build/$target/$name"
  rm -rf "$build"
  echo "Building $name for $target (log: $build.log)"
  mkdir -p "$(dirname "$build")"
  if ! { meson setup "$(tp "$build")" "$(tp "$source")" --cross-file "$(tp "$cross")" --prefix="$(tp "$deps")" --libdir=lib \
      --buildtype=release --default-library=static ${prefer_static} -Db_staticpic=true "$@" &&
    meson compile -C "$(tp "$build")" -j "$jobs" && meson install -C "$(tp "$build")"; } > "$build.log" 2>&1; then
    tail -40 "$build.log" >&2; exit 1
  fi
}
# libass has assembly for x86 and 64-bit ARM only (armeabi-v7a fails with
# "Assembly was requested, but cannot be built").
asm=enabled
case "$family" in x86_64|aarch64) ;; *) asm=disabled ;; esac
[ "$family" = x86_64 ] && ! command -v nasm >/dev/null && asm=disabled

meson_build freetype "$(fetch freetype)" -Dharfbuzz=disabled -Dpng=disabled -Dbzip2=disabled \
  -Dbrotli=disabled -Dzlib=internal -Dtests=disabled
meson_build fribidi "$(fetch fribidi)" -Ddocs=false -Dbin=false -Dtests=false
hb_src="$(fetch harfbuzz)"
# Release tarballs ship pre-generated Ragel headers; skip regenerating them so
# ARM64 host ragel does not emit unsigned-char tables rejected by x86_64 g++.
sed -i.orig "s/find_program('ragel', version: '6.10', required: false)/disabler()/" "$hb_src/src/meson.build" && rm -f "$hb_src/src/meson.build.orig"
meson_build harfbuzz "$hb_src" -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled \
  -Dcairo=disabled -Dicu=disabled -Dchafa=disabled -Dtests=disabled -Ddocs=disabled \
  -Dutilities=disabled -Dintrospection=disabled
meson_build libass "$(fetch libass)" "${libass_options[@]}" \
  -Dlibunibreak=disabled -Dasm="$asm" -Dtest=disabled -Dprofile=disabled

# Optical disc directories/images: pinned static readers, no host/Homebrew runtime
# dependency. BD-J menus and decryption libraries are not bundled.
disc_options=(-Ddvda=disabled)
case "$target" in macos-*|linux-*|android-*|ios-*|tvos-*)
  meson_build libdvdread "$(fetch libdvdread)" -Dlibdvdcss=disabled -Denable_docs=false
  meson_build libdvdnav "$(fetch libdvdnav)" -Denable_docs=false -Denable_examples=false
  # The release tarball includes its pinned libudfread subproject.
  bluray_src="$(fetch libbluray)"
  case "$target" in ios-*|tvos-*)
    # DiskArbitration and macOS java_home (vfork/execl) are macOS-only;
    # iOS/tvOS use CoreFoundation + generic mount.c and no BD-J JVM.
    python3 -I - "$bluray_src/meson.build" "$bluray_src/src/meson.build" "$bluray_src/src/libbluray/bdj/bdj.c" <<'PY'
import pathlib, sys
p1, p2, p3 = (pathlib.Path(a) for a in sys.argv[1:4])
p1.write_text(p1.read_text().replace("['CoreFoundation', 'DiskArbitration']", "['CoreFoundation']"))
p2.write_text(p2.read_text().replace("'file/mount_darwin.c'", "'file/mount.c'"))
p3.write_text(p3.read_text().replace("defined(__APPLE__) && !defined(HAVE_BDJ_J2ME)", "0"))
PY
  ;; esac
  meson_build libbluray "$bluray_src" -Denable_tools=false -Dbdj_jar=disabled \
    -Dfreetype=disabled -Dfontconfig=disabled -Dlibxml2=disabled
  disc_options=(-Dlibbluray=enabled -Ddvdnav=enabled -Ddvda=disabled)
;; esac
# opx:windows-only-begin (not part of other targets' SDK recipe, see build's sdk.py)
if [[ "$target" = windows-* ]]; then
  meson_build libdvdread "$(fetch libdvdread)" -Dlibdvdcss=disabled -Denable_docs=false
  meson_build libdvdnav "$(fetch libdvdnav)" -Denable_docs=false -Denable_examples=false
  meson_build libbluray "$(fetch libbluray)" -Denable_tools=false -Dbdj_jar=disabled \
    -Dfreetype=disabled -Dfontconfig=disabled -Dlibxml2=disabled
  # Given after platform_options, so these replace its disabled values.
  disc_options=(-Dlibbluray=enabled -Ddvdnav=enabled -Ddvda=disabled)
fi
# opx:windows-only-end

placebo="$(fetch libplacebo)"
# The release archive lacks libplacebo's git submodules; Vulkan headers are
# needed by its stubs even with Vulkan disabled.
for sub in glad jinja markupsafe fast_float vulkan-headers; do
  dir="$sub"; [ "$sub" = vulkan-headers ] && dir=Vulkan-Headers
  rm -rf "$placebo/3rdparty/$dir"
  mv "$(fetch "$sub")" "$placebo/3rdparty/$dir"
done
# Enable native desktop HDR swapchains when the target toolchain provides
# shaderc (and spirv-cross on Windows / wayland+vulkan on Linux).
placebo_gpu=(-Dvulkan=disabled -Dd3d11=disabled -Dshaderc=disabled)
mpv_vulkan=disabled
case "$target" in
  windows-*)
    if pkg-config --exists shaderc && pkg-config --exists spirv-cross-c-shared; then
      placebo_gpu=(-Dvulkan=disabled -Dd3d11=enabled -Dshaderc=enabled)
      platform_options=(-Dgl-win32=enabled -Dwasapi=enabled -Dd3d11=enabled
        -Dd3d-hwaccel=enabled -Diconv=disabled -Dwin32-smtc=disabled
        -Dshaderc=enabled -Dspirv-cross=enabled -Dlibbluray=disabled -Ddvdnav=disabled
        -Dcdda=disabled -Dopenal=disabled -Djack=disabled -Dsdl2-audio=disabled
        -Dsdl2-video=disabled -Dsdl2-gamepad=disabled -Dsixel=disabled -Dcaca=disabled
        -Djpeg=disabled)
    fi
    ;;
  linux-*)
    if pkg-config --exists shaderc && pkg-config --exists vulkan && pkg-config --exists wayland-client; then
      placebo_gpu=(-Dvulkan=enabled -Dd3d11=disabled -Dshaderc=enabled)
      mpv_vulkan=enabled
      platform_options=(-Degl=enabled -Dpulse=enabled -Dalsa=enabled -Dx11=disabled
        -Dwayland=enabled -Ddrm=disabled -Dgbm=disabled -Dvaapi=disabled -Dvdpau=disabled)
    fi
    ;;
esac
# opx:linux-only-begin (not part of other targets' SDK recipe, see build's sdk.py)
# The build says which outputs libmpv has, not the packages that happen to be
# installed: the player's native Wayland window played sound with a black
# picture on a libmpv that had silently been built without it.
if [[ "$target" = linux-* ]]; then
  case "${OPX_MPV_WAYLAND:-0}" in
    1)
      for package in shaderc vulkan wayland-client; do
        pkg-config --exists "$package" || { echo "OPX_MPV_WAYLAND=1 needs $package (pkg-config)" >&2; exit 1; }
      done ;;
    0)
      placebo_gpu=(-Dvulkan=disabled -Dd3d11=disabled -Dshaderc=disabled)
      mpv_vulkan=disabled
      platform_options=(-Degl=enabled -Dpulse=enabled -Dalsa=enabled -Dx11=disabled
        -Dwayland=disabled -Ddrm=disabled -Dgbm=disabled -Dvaapi=disabled -Dvdpau=disabled) ;;
    *) echo "OPX_MPV_WAYLAND must be 0 or 1" >&2; exit 2 ;;
  esac
fi
# opx:linux-only-end
meson_build libplacebo "$placebo" "${placebo_gpu[@]}" -Dopengl=enabled \
  -Dglslang=disabled -Dlcms=disabled -Ddovi=enabled -Dlibdovi=disabled \
  -Dxxhash=disabled -Dunwind=disabled -Ddemos=false -Dtests=false -Dbench=false -Dfuzz=false

if [ "$system" = windows ]; then
  # Dependencies ask for -lgcc_s (x265, also in FFmpeg's Libs.private); with --prefer-static meson
  # resolves it to MinGW's libgcc_s.a, the import library of
  # libgcc_s_seh-1.dll (not shipped). libgcc is linked statically anyway.
  for pc in "$deps"/lib/pkgconfig/*.pc; do
    if grep -q -- '-lgcc_s' "$pc"; then
      echo "dropping -lgcc_s from $(basename "$pc")"
      sed -i 's/[[:space:]]*-lgcc_s\b//g' "$pc"
    fi
  done
  # libmpv links package-ffmpeg's shared DLLs (via lib*.dll.a), not static FFmpeg:
  # drop Libs.private/Requires.private so --prefer-static does not pull static codec
  # dependencies (such as -lz or -lgcc_s) into libmpv-2.dll.
  for pc in "$ffmpeg"/lib/pkgconfig/*.pc; do
    [ -e "$pc" ] || continue
    sed -i -e '/^Libs\.private:/d' -e '/^Requires\.private:/d' "$pc"
  done
fi
# libmpv itself: shared, embedding its static dependencies. Features for the
# render API embedding (OpenGL, VideoToolbox interop, Core Audio); Cocoa
# (with its Swift parts) is required on macOS.
mpv_build="$work/mpv-build/$target/mpv"
rm -rf "$mpv_build" "$prefix"
echo "Building mpv for $target (log: $mpv_build.log)"
mpv_src="$work/mpv-src/$target/mpv"
if [ ! -d "$mpv_src/.git" ]; then
  rm -rf "$mpv_src"
  git init -q "$mpv_src"
  git -C "$mpv_src" remote add origin "$MPV_GIT_URL"
else
  git -C "$mpv_src" remote set-url origin "$MPV_GIT_URL"
fi
if ! git -C "$mpv_src" cat-file -e "$MPV_REVISION^{commit}" 2>/dev/null; then
  git -C "$mpv_src" fetch -q --depth 1 origin "$MPV_REVISION"
fi
git -C "$mpv_src" checkout -q --force --detach "$MPV_REVISION"
git -C "$mpv_src" clean -fdx -q
git -C "$mpv_src" apply "$root/tool/patches/libmpv-renderer-capabilities.patch"
if [[ "$target" = android-* ]]; then
  git -C "$mpv_src" apply "$root/tool/patches/android-egl-hdr.patch"
fi
# opx:apple-mobile-only-begin
case "$target" in ios-*|tvos-*)
  git -C "$mpv_src" apply "$root/tool/patches/apple-mobile.patch" ;;
esac
# opx:apple-mobile-only-end
git -C "$mpv_src" apply "$root/tool/patches/dvd-menu-buttons.patch"
git -C "$mpv_src" apply "$root/tool/patches/still-menu-seek.patch"
# opx:windows-only-begin
if [[ "$target" = windows-* ]]; then
  git -C "$mpv_src" apply "$root/tool/patches/dvd-subtitle-palette.patch"
fi
# opx:windows-only-end
if ! { meson setup "$(tp "$mpv_build")" "$(tp "$mpv_src")" --cross-file "$(tp "$cross")" --prefix="$(tp "$prefix")" --libdir=lib \
    --buildtype=release --default-library=shared ${prefer_static} \
    -Dlibmpv=true -Dcplayer=false -Dtests=false -Dfuzzers=false \
    -Dmanpage-build=disabled -Dhtml-build=disabled -Dpdf-build=disabled \
    -Dlua=disabled -Djavascript=disabled -Dlibarchive=disabled -Duchardet=disabled \
    -Drubberband=disabled -Dzimg=disabled -Dlcms2=disabled -Dvapoursynth=disabled \
    -Dlibcurl=disabled -Dlibavdevice=disabled -Dvulkan="$mpv_vulkan" \
    ${swift_flags:+-Dswift-flags="$swift_flags"} \
    -Dgl=enabled "${platform_options[@]}" "${disc_options[@]}" \
    ${apple_link:+-Dc_link_args="$apple_link"} &&
  meson compile -C "$(tp "$mpv_build")" -j "$jobs" && meson install -C "$(tp "$mpv_build")"; } > "$mpv_build.log" 2>&1; then
  tail -40 "$mpv_build.log" >&2; exit 1
fi
if [[ "$target" = windows-* ]]; then
  # Both files keep the debug ID (--build-id) that crash reports match.
  dll="$prefix/bin/libmpv-2.dll"
  mkdir -p "$prefix/debug"
  "$objcopy_bin" --only-keep-debug "$dll" "$prefix/debug/libmpv-2.dll.debug"
  "$strip_tool" "$dll"
  "$objdump_bin" -h "$dll" | grep '\.buildid' >/dev/null || { echo 'libmpv-2.dll has no debug ID' >&2; exit 1; }
  # The layout media_kit_video expects (libs/media_kit_libs_windows_video
  # copies it to <build>/libmpv): flat headers, import library, DLL.
  rm -rf "$prefix/media_kit" && mkdir -p "$prefix/media_kit/include"
  cp "$prefix"/include/mpv/*.h "$prefix/media_kit/include/"
  cp "$prefix/lib/libmpv.dll.a" "$prefix/bin/libmpv-2.dll" "$prefix/media_kit/"
  # libmpv-2.dll may import only Windows' own DLLs and package-ffmpeg's: a DLL
  # from MSYS2 (zlib1, libiconv, libwinpthread, ...) is not shipped with the
  # app, and loading libmpv then fails as "cannot find libmpv-2.dll".
  imports="$("${objdump_bin:-objdump}" -p "$prefix/bin/libmpv-2.dll" | sed -n 's/^[[:space:]]*DLL Name: //p' | sort -u)"
  echo "libmpv-2.dll imports: $(echo $imports)"
  foreign="$(printf '%s\n' "$imports" | grep -viE '^(av(codec|filter|format|util)|sw(resample|scale))-[0-9]+\.dll$' |
    grep -viE '^(kernel32|user32|gdi32|advapi32|shell32|ole32|oleaut32|ws2_32|bcrypt|crypt32|secur32|ntdll|shlwapi|imm32|winmm|avrt|dwmapi|uxtheme|version|pathcch|shcore|uuid|dxgi|d3d9|d3d11|dxva2|mfplat|propsys|dwrite|usp10|opengl32|comctl32|comdlg32|setupapi|powrprof|userenv|msvcrt|ucrtbase)\.dll$' |
    grep -viE '^api-ms-win-.*\.dll$' || true)"
  if [ -n "$foreign" ]; then
    echo "libmpv-2.dll imports DLLs the app does not ship: $(echo $foreign)" >&2
    exit 1
  fi
  stage_windows
fi
if [[ "$target" = linux-* ]]; then
  # Users link the shared libmpv only: its static dependencies are inside, so
  # the private requirements (not installed anywhere) must not be checked.
  # Linking against it needs package-ffmpeg's libraries (its NEEDED entries).
  sed -i -e '/^Requires.private:/d' -e '/^Libs.private:/d' \
    -e "s#^Libs: \(.*\)#Libs: \1 -Wl,-rpath-link,$ffmpeg/lib#" "$prefix/lib/pkgconfig/mpv.pc"
  # Executables linking a library that needs libmpv resolve FFmpeg through
  # libmpv's RUNPATH ($ORIGIN): FFmpeg next to it, as in the app bundle.
  ln -sf "$ffmpeg"/lib/lib*.so.[0-9]* "$prefix/lib/"
  # A real file named by soname for the app bundle (lib/, next to FFmpeg).
  mkdir -p "$prefix/bundle"
  cp -L "$prefix/lib/libmpv.so.2" "$prefix/bundle/libmpv.so.2"
fi
if [[ "$target" = android-* ]]; then
  # media_kit loads libmpv.so and its JNI helper from the APK.
  # mpv names the library libmpv.so on Android (no versioned soname).
  cp -L "$prefix/lib/libmpv.so" "$prefix/lib/libmpv.so.packaged"
  "$cc" -shared -fPIC -O2 -fvisibility=hidden -Wl,-z,max-page-size=16384 \
    "$root/tool/android/mediakitandroidhelper.c" -landroid -llog -ldl \
    -o "$prefix/lib/libmediakitandroidhelper.so"
fi
version="$(awk '$1 == "mpv" {n = split($3, part, "/"); print part[n]}' "$root/tool/mpv-deps.tsv")"
{
  echo "mpv=$version"
  echo "target=$target"
  echo "ffmpeg=$(sed -n 's/^version=//p' "$ffmpeg/BUILDINFO")"
  echo "ffmpeg_prefix=$ffmpeg"
  echo "features=$(grep -m1 'List of enabled features' "$mpv_build.log" | sed 's/.*features: //')"
} > "$prefix/BUILDINFO"
printf '%s\n' "$fingerprint" > "$prefix/BUILD_FINGERPRINT"
echo "libmpv installed to $prefix"
