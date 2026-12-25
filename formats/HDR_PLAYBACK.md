# HDR playback

## Native output by platform

The shipping mpv backend now bypasses Flutter's SDR external textures where a
native HDR path is available. Decoded source metadata and output state are
reported separately; a 10-bit source or HDR-capable display alone is insufficient.

| Platform | Output | Requirements / fallback |
|---|---|---|
| iOS | GLES half-float → shared IOSurface → native Metal RGBA16Float, linear BT.2020 EDR | iOS 16+, physical device and working half-float framebuffer; otherwise existing SDR texture |
| tvOS | GLES half-float → shared IOSurface → Core Image → tagged P010 PQ → AVSampleBufferDisplayLayer | Native 10-bit delivery; tvOS 17+ requests match-content criteria and restores previous criteria on removal; actual HDMI mode still needs verification |
| Android | Native SurfaceView / hybrid composition, RGB10_A2 EGL BT.2020 PQ | API 28+, HDR10 display capability, reported luminance, 10-bit EGL configuration and PQ extension; old native SDKs or unsupported devices retain SDR textures |
| macOS | Native Cocoa floating-point EDR layer | Existing default implementation below |
| Windows | Independent gpu-next / D3D11 video window | Rebuild libmpv with shaderc, SPIRV-Cross and D3D11; enable HDR in Windows; native display determines HDR/SDR output |
| Linux / Wayland | SDR texture, as on X11. Opt-in: independent gpu-next / Vulkan Wayland window (`MpvBackend(nativeDesktopWindow: true)`) | The window needs libmpv built with `OPX_MPV_WAYLAND=1`, which the shipped one is not; HDR/color-management support in the compositor and display required |
| Linux / X11 | Existing SDR texture with explicit fallback reporting | No generic X11 HDR signalling is claimed |

The desktop native-window mode was explicitly selected for this implementation.
App play/pause, seek, volume, tracks and subtitles still use the same mpv core.
The video window accepts mpv keyboard controls; closing it stops playback rather
than terminating the core. This output mode also renders SDR in the native
window. Flutter-only transforms and overlays are not transferred to that window.

Apple render targets follow the visible pixel footprint and preserve source
aspect ratio. Shared IOSurface buffers are recycled only after GPU completion;
a bounded floating-point readback/upload is retained if cross-API sharing is
unavailable. Neither route quantizes the HDR image to an 8-bit Flutter texture.
Display headroom is sampled while rendering on iOS. The 203-nit reference is a
rendering convention, not a measurement of physical panel luminance.

Android's patched EGL context refuses a PQ target without a 10-bit PQ swapchain.
It tags both EGL buffers and the native-window dataspace, and supplies a rendered
signal MaxCLL ceiling where EGL supports it. No source mastering-display metadata
or frame-average luminance is invented. The Java/native version handshake keeps
older staged libraries on SDR. Rebuild/stage with
`ANDROID_NDK_HOME=/path/to/ndk bash tool/ensure_mpv_android.sh arm64-v8a` (and the
other shipped ABIs before release).

The desktop builds additionally require target-platform shader compiler packages.
On native MSYS2/MinGW install shaderc and SPIRV-Cross; cross-builds may specify
`OPX_DESKTOP_HDR_PKGCONFIG` pointing to the target `.pc` files. The existing DLL
import audit still rejects unbundled DLL dependencies, so static shader libraries
are required unless packaging is extended. Linux needs Vulkan/shaderc development
packages, Wayland client/scanner >=1.23 and wayland-protocols >=1.38, and
`OPX_MPV_WAYLAND=1`: that build fails on missing dependencies, and without the
variable these outputs are off whatever is installed. When libmpv cannot open a
video output on Linux or Windows, the media fails over to libVLC instead of
playing sound with a black picture.

HDR10/HLG output is distinct from full Dolby Vision or HDR10+ dynamic-metadata
support. The new mobile paths do not certify those dynamic formats. iOS PiP keeps
the existing background-safe CPU/SDR output, restoring native HDR on foreground
return; HDR PiP itself is not implemented or certified. Simulators retain the
existing software path and cannot certify HDR display output.

See [HDR_NATIVE_20261208.md](HDR_NATIVE_20261208.md) for observed device results,
remaining hardware checks, and reproducible test entry points.

## macOS native EDR

The default `RoutedPlayerBackend` creates `MacOSMpvBackend` on macOS through
`createMpvBackend()`. Direct `MpvBackend()` construction remains the low-level
texture API. Other platforms use the native or fallback paths described above.

The native NSView is allocated before mpv initialization and embedded through
`wid`. Cocoa uses `gpu-next`, a 10-bit GL context and an RGBA16Float display layer
with EDR requested. The PQ/BT.2020 target uses ST 2094-40 tone mapping, allowing
HDR10+ scene metadata to affect mapping. HDR10 and HLG use their decoded transfer
functions. Text/ASS and bitmap subtitles are rendered by mpv on native output.

Every second the player reads the active view's screen headroom and layer state,
then updates the integer `target-peak` (203 × current headroom, capped at 10000).
203 nits is a rendering reference, not a measured panel peak. Moving a window or
changing display brightness does not reopen media or reset tracks/position.
`PlayerSnapshot.videoOutput` reports source metadata separately from actual
HDR output; HDR requires an attached floating-point EDR layer and headroom > 1.
Dolby Vision recognition is not a claim of complete Dolby Vision support.

mpv's Cocoa callback context supports one native player per process. A native
lease covers engine destruction. The router sends simultaneous native players
to VLC: AppHub has global state, so even a texture mpv core can interfere with
an active Cocoa core's lifecycle. A direct MacOSMpvBackend reports an error in
this case. An unavailable native plugin uses gpu-next's SDR texture instead,
with a fallback reason in the snapshot.
Fatal media startup errors retain the router's existing VLC fallback. This does
not guarantee recovery from a GPU driver crash. Audio-only media stays unknown.
Engine switches and opens are serialized and stale opens are discarded. Await
`backend.close()` for confirmed native teardown; `dispose()` also starts teardown
without blocking Flutter's main thread.

The app media-info panel displays decoded source dynamic range, actual output
range and renderer, with English and Chinese localization.

## Validation

Cross-platform physical-output acceptance and version/device evidence are tracked
separately in [HDR_ACCEPTANCE.md](HDR_ACCEPTANCE.md) (ALL-28).

From package-media: `flutter test`.
From package-media/example:
```sh
flutter test integration_test/macos_hdr_playback_test.dart -d macos \
  --dart-define=OPX_HDR_FIXTURES="$PWD/../../test-materials/playback/fixtures/advanced"
```
The integration test uses shared HDR10 and HLG fixtures, checks
source/output reporting, pause/seek, external subtitles and repeated native
teardown and a simultaneous player's VLC fallback. Pass
`--dart-define=OPX_HDR10PLUS_SAMPLE=/absolute/path/to/valid-hdr10plus.mp4`
to include HDR10+. The current synthetic hdr10plus.mp4 lacks HEVC PQ/BT.2020
VUI tags, despite carrying dynamic SEI; do not infer its format from its filename.
A bitstream-only fixture repair (no re-encoding or dynamic SEI removal) is:

```sh
ffmpeg -i ../test-materials/playback/fixtures/advanced/hdr10plus.mp4 -map 0 -c copy \
  -bsf:v hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9 \
  /tmp/opx-production-hdr10plus.mp4
```

The prototype's separate four-arm metadata test checks original public
video metadata effects; see HDR_PROTOTYPE.md.

The current test monitor has current/potential EDR headroom 1. Native floating
point output and SDR reporting can be checked here. Physical highlight luminance,
HDR display transitions and visual fullscreen/PiP/rotation correctness still
require appropriate display hardware and visual acceptance testing.
