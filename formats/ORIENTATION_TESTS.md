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

Native captures use Android `adb screencap`, iOS/tvOS system screenshots,
macOS window capture, Linux X11 capture and a Windows window capture adapter.
The Windows adapter is supplied but has not been executed on a Windows host.
macOS capture performs an explicit system permission preflight and records
`blocked` rather than pretending that an uncaptured native layer passed.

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

## Verification snapshot — 2026-12-09

| Platform/path | Actual result and scope |
|---|---|
| Android 17 / Pixel 9 | All 28 display checks passed: seven fixtures, default router and VLC, paused and after seek. HDR10/HLG repeated with verified bitstream metadata; source reports HDR10/HLG on the default path. |
| Web / Chrome 158 | 20 rendered-frame checks passed across desktop/mobile. Four HEVC/HDR capability observations unsupported; no HDR display certification. |
| iOS 26.5 simulator / default software output | SDR landscape/portrait and actual HDR inputs displayed in the correct orientation. All six display-matrix rotation checks failed: unrotated pixels or samples outside the expected portrait image. |
| iOS simulator / VLC | Rotation generally applies, but a 180° first paused frame repeatedly appeared corrupt/gray and recovered after seeking. HLG was black in one batched run and passed in isolation. These failures remain visible, not allowed failures. |
| tvOS 27.2 simulator / software output | Landscape/portrait and genuine HDR10/HLG checks passed; six rotation checks failed. Simulator output does not exercise the physical TV HDR surface. |
| Linux arm64 / Ubuntu 24.04 container, Xvfb | Default software output passed landscape/portrait/HDR inputs, failed six rotation checks. VLC captures were black; playback progress alone did not pass the suite. No hardware GPU/Wayland claim. |
| macOS native window | Blocked by macOS screen capture permission. No displayed-frame pass claimed. The independent iOS Metal positive and original-defect negative GPU tests passed on this Mac. |
| iPhone physical device | Not verified in this round; test app's local-network permission was still pending. |
| Apple TV 4K physical device | Build attempted, blocked by missing tvOS development provisioning profile / configured Xcode account. |
| Windows | No runtime host available; user requested cases plus an explicit untested status. |

The software-renderer rotation failures are separate from the fixed iOS Metal
vertical flip. They reproduce with real display matrices and remain failing
regressions. The bundled libmpv software renderer's scaling path does not apply
rotation while the controller reports rotated dimensions. The tests added here
do not silently redefine those images as correct. VLC black/gray captures also
remain failures requiring investigation; they are not evidence of correct
orientation. No additional production rendering changes were made based only
on a missing or blocked capture.
