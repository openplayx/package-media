# Display orientation regression

This suite validates displayed pixels, not the decoder's screenshot command.
The original defect was an upside-down iOS Metal surface while the controls
and decoder snapshots remained upright. Its production shader is executed on
a macOS Metal GPU; a negative control restores the original UV expression and
must fail. This offscreen test does not certify an iPhone display.

## Cases and assertions

`tool/prepare_orientation.py` creates original four-quadrant videos without
downloads or service credentials. The matrix includes SDR landscape and
portrait, 90°/180°/270° MP4 display matrices, ten-bit BT.2020/PQ HDR10 and HLG.
FFprobe checks the actual matrices and HDR bitstream metadata. FFmpeg-decoded
reference frames independently verify the expected rotated quadrant order.
Each fixture includes a SHA-256 so captures from different fixture revisions
can be distinguished.

The default router and VLC play each fixture in `example/lib/orientation_probe.dart`.
The host captures the actual display when paused and after seeking, then checks
four interior color patches using HDR-tolerant chroma dominance. The pixel
unit tests reject vertical flips, horizontal mirrors, unexpected quarter-turns
and blank video, and cover portrait/landscape letterboxing and dim HDR captures.
The probe reports its renderer, source format, video dimensions and position.
A missing capture or completion marker cannot produce a green report.

Capture defaults to Flutter's rendering layer (`RenderRepaintBoundary.toImage`,
which uses `OffsetLayer.toImage`). Android retrieves that app-generated PNG with
`adb run-as`; it does not take a system screenshot. Native platform views and
independent video windows cannot be certified by a Flutter-layer capture and
are reported as blocked. They must not count as passed or as black-frame decoder
failures. Only after explicit user authorization may `--desktop-capture` enable
the existing Android/iOS/tvOS/macOS/Linux/Windows system capture adapters.
The Windows adapter has not been executed on a Windows host.

The shipping iOS Metal shader and tvOS Core Image import helper also have
independent native GPU regressions. Both include a negative control that restores
the original defect. The tvOS test checks raw BGRA and ten-bit YUV pixel-buffer
rows for landscape/portrait and float16/float32 textures (eight combinations),
without taking screenshots or converting output back through Core Image.

## Commands

Prepare the repository's native SDK dependencies using its existing build
workflow, then run from the package-media root:

```sh
bash tool/test_orientation.sh --unit
bash tool/test_orientation.sh DEVICE OUTPUT --platform=android
bash tool/test_orientation.sh DEVICE OUTPUT --platform=ios
bash tool/test_orientation.sh DEVICE OUTPUT --platform=tvos --engines=auto --flutter=/path/to/flutter-tvos
bash tool/test_orientation.sh macos OUTPUT --engines=auto,mpv-texture,vlc
bash tool/test_orientation.sh linux OUTPUT --platform=linux
bash tool/test_orientation.sh windows OUTPUT --platform=windows
```

`--only=sdr-landscape,rotate-90` selects fixtures. `--engines=auto,vlc` is the
default; `mpv-texture` selects the explicit texture path on macOS. tvOS uses
its own Flutter toolchain and a separate test-host copy, as in the format
suite. A Linux headless run needs Xvfb with a 1280×720 screen; set
`OPX_ORIENTATION_SCREEN` for another resolution. Retain `report.json`,
`defines.json`, `flutter.log`, fixture references and PNG captures together.

The browser test runs the sibling OpenPlayX repository's actual HTML/CSS/JS
with fixture-only, loopback mock library endpoints. It captures the rendered
`video` element in desktop and mobile viewports. Unsupported codecs are listed
explicitly; those observations do not count as tested HDR output.

```sh
python3 tool/prepare_orientation.py /tmp/orientation-fixtures
PLAYWRIGHT_MODULE=/path/to/playwright-core/index.mjs node tool/test_web_orientation.mjs /tmp/orientation-fixtures /tmp/orientation-web
cd example
dart run tool/check_orientation_report.dart /tmp/orientation-web/report.json
```

## Platform analysis and fixes — 2026-12-11

Three separate production changes are required in addition to the existing iOS
shader correction:

- **tvOS native HDR/SDR surface:** importing a top-down Metal texture as a Core
  Image image reverses pixel rows when rendered into the AVFoundation pixel
  buffer. `AppleHdrFrameImage` applies `.downMirrored` at that boundary, for both
  IOSurface float16 and float32 readback inputs. The production helper passes
  all eight native GPU cases; removing the correction fails the negative test.
- **Shared libmpv software output:** `vo_libmpv` advertised rotation/vertical-flip
  support even when its selected software renderer only scaled pixels. The
  tracked upstream patch takes capabilities from the actual renderer and stores
  the driver per VO instance. This enables mpv's automatic orientation filters
  for software output while retaining GPU renderer capabilities. The build
  fingerprint includes this patch for every target. The previous Linux binary
  failed all three rotation fixtures; the patched binary passes all five native
  software cases. This affects simulator/fallback paths on Apple, Linux and
  Windows; Android normally uses its separate GPU surface.
- **Linux/Windows VLC texture fit:** the shared Dart texture wrapper now expands
  to its viewport before applying `FittedBox`. Previously low-resolution video
  remained small, making viewport samples appear black. Actual VLC RGBA buffers
  were healthy. Four widget regressions cover landscape/portrait on both target
  platforms. Native VLC decoding was not changed.

| Platform/path | Evidence and remaining scope |
|---|---|
| iOS Metal native | Existing production shader GPU positive/negative tests pass. Physical iPhone display acceptance remains pending; the app's local-network prompt was not approved. |
| tvOS native AVFoundation | Production Core Image helper GPU tests pass, including ten-bit YUV; unsigned tvOS arm64 app compiles. Physical Apple TV deployment/visual acceptance remains pending provisioning. |
| iOS/tvOS simulator software | Patched local SDK slices rebuilt. **14/14 Flutter-layer frame checks pass on each simulator**, including all three real display-matrix rotations. This cannot certify physical HDR output. |
| macOS | GPU texture default path passed all 14 frame checks across the interrupted batch (12) and a separate 270° run (2). The interrupted batch itself remains failed; the single-case rerun completed successfully. **Explicit mpv texture matrix passes 14/14** with the updated probe. Software fallback receives the shared mpv fix. Cocoa EDR window is a separate native surface requiring separate acceptance. |
| Linux arm64 / Ubuntu 24.04, Xvfb | **28/28 Flutter-layer frame checks pass** after the shared software and VLC-fit fixes: all seven fixtures × default/VLC × paused/seek. No hardware GPU/Wayland certification. |
| Windows | Shared software mpv and VLC-fit code paths covered by the patches; Linux/Windows widget variants pass. No Windows host available, as confirmed by the user; native build and display remain untested. |
| Android 17 / Pixel 9 | Previous real-device run passed 28/28 checks, including verified HDR10/HLG inputs. No Android-specific orientation defect found. The new common SDK build patch is included for future builds; Android SDK binaries were not rebuilt in this round. |
| Web / Chrome 158 | Previous production web player test passed 20 rendered-frame checks in desktop/mobile viewports. Four HEVC/HDR observations unsupported; no HDR output certification. Browser owns video orientation; no custom row conversion found. |
| Apple VLC native views | No shared custom Metal/Core Image conversion with the faulty default surfaces. Earlier gray/black system captures were inconsistent and do not establish a decoder defect. Native view acceptance remains pending; Flutter-layer output cannot certify these views. |

The Apple SDK binaries and XCFrameworks were rebuilt locally for device and
simulator slices (macOS arm64/x86_64, iOS device/simulator, tvOS device/simulator).
These are local test artifacts, not a published Native SDK release. A consumer
that downloads an older prebuilt SDK still needs the rebuilt SDK distributed
through the normal release workflow. No release or SDK lock update is claimed.

Run the direct software regression against the exact library under test:

```sh
OPX_MPV_LIBRARY=/absolute/path/to/libmpv.so.2 python3 -m unittest discover -s tool -p test_software_orientation.py
```

Without that explicit library the five native software tests report skipped;
fixture validation, pixel negative controls and Apple GPU checks still run.
A failed, blocked, skipped or unsupported path is never counted as passed.

Reports retained under `build/orientation/` (local ignored artifacts):
`linux-layer-fixed/report.json`, `ios-layer-fixed/report.json`,
`tvos-layer-fixed/report.json`, `macos-layer-fixed/report.json`,
`macos-layer-remaining/report.json`, `macos-texture-fixed/report.json` and
`patched-sdk/report.json`. The last report records rebuilt slice and patch
SHA-256 values. Missing markers keep an interrupted batch failed even if all
frames collected before interruption were upright. The probe now bounds frame
settling and backend cleanup instead of waiting indefinitely.

Base regression results: seven fixture/Apple GPU tests and eleven pixel assertion
tests pass; five native software-render tests pass against the patched Linux
library; four Linux/Windows VLC widget variants pass. The default unit command
explicitly skips the five library-dependent cases without `OPX_MPV_LIBRARY`.
Logs are retained as `unit.log`, `software-native.log` and `vlc-widget.log` in
`build/orientation/`. Static analysis of the probe and host runner passes.
