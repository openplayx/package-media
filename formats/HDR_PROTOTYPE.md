# macOS HDR prototype

This records the original prototype experiments. The macOS default playback
path now uses the implementation described in [HDR_PLAYBACK.md](HDR_PLAYBACK.md). iOS, tvOS, Android, Windows and Linux are not switched to
the experimental renderer or native surface.

## What was verified

The reference is FF Pictures' public one-minute HDR10+ system test:
<https://ff.de/hdr10plus-metadata-test/>. The original file is
`hdr10+test_lake_2021_02_01.mp4`, 522,323,676 bytes, 3840×2160 HEVC Main10,
BT.2020/PQ, about 60 seconds. Keep this third-party binary outside Git.

On macOS, the same input at 15, 25 and 35 seconds was rendered with four
configurations: classic `gpu` and `gpu-next`, each retaining or removing
HDR10+ metadata. The dynamic renderer explicitly uses `tone-mapping=st2094-40`.

| Source time | Classic gpu mean RGB difference | gpu-next mean RGB difference |
|---|---:|---:|
| 15 s | 0 | 5310.01 / 65535 |
| 25 s | 0 | 1426.34 / 65535 |
| 35 s | 0 | 14558.89 / 65535 |

`showinfo` is placed **before** the metadata-only filter to record decoded
source-plane checksums. They match between all four arms. This check uses
VideoToolbox-copy to make the planes accessible to the checksum filter.
A separate first run with default zero-copy VideoToolbox also showed the
same rendering differences. Each checksum arm runs in a separate process
because FFmpeg logging can stop being routed to the second player's log in
a shared process.

Important: mpv's `screenshot-raw/video` is not always raw input pixels.
`gpu-next` can tone-map that screenshot as well. Do not use its PNG hash to
assert decoded-source identity. The gate instead uses pre-filter checksums.

Native output was separately verified with HDR10 and HLG fixtures:

- mpv owns a subview attached to the Flutter AppKitView host.
- VideoToolbox hardware decoding and `gpu-next` are active.
- The actual mpv video layer reports `CALayerContentsFormat.RGBA16Float`
  (whose raw system name is **`RGBAh`**, not `RGBA16Float`).
- The layer reports `wantsExtendedDynamicRangeContent = true`.
- Output is tagged BT.2100 PQ with matching BT.2020/PQ renderer targets.
- Target peak uses a provisional 203-nit reference multiplied by the screen's
  current headroom at creation time. It was configured as 203 on this display;
  this is an application mapping policy, not a measured panel peak.

The test display (`LU28R55`) reports current and potential EDR headroom of 1.
**Physical HDR highlight luminance is unmeasured.** These results prove
metadata-driven mapping and a configured high-precision EDR surface, not
optical HDR certification or original HDR10+ HDMI metadata passthrough.

## Interactive example

From `package-media/example`, use the current local native SDK artifacts
(or run the normal SDK build command in an SDK build environment first):

```sh
flutter run -d macos -t lib/hdr_prototype.dart \
  --dart-define=OPX_HDR_MEDIA=/absolute/path/hdr10plus-test.mp4
```

The host lets you switch between the existing texture output, HDR10+
dynamic mapping, and native EDR output; toggle dynamic metadata; and seek
or pause. Native layer diagnostics are shown below the video.

The native prototype samples display headroom **when the surface is created**.
It does not yet implement live adaptation to brightness changes or moving
the window between displays. Recreate the output after such a change.

## Reproduce the experiment

From `package-media`, with the original reference MP4 available locally:

```sh
python3 tool/test_hdr_prototype.py \
  --media /absolute/path/hdr10plus-test.mp4 \
  --report build/hdr-prototype-new-run \
  --native
```

Use a new or empty report directory. All required cases must complete;
missing source checksums, differing source planes, or no significant
metadata effect fail the gate. `--native` also checks the original file
through the Cocoa/EDR surface. The script does not download or alter media.

To recheck already collected four-arm captures:

```sh
python3 tool/verify_hdr_prototype.py build/hdr-prototype-new-run
```

Reports include player logs, runtime parameters, rendered PNGs,
`metadata-effect.json`, and (with `--native`) native layer diagnostics.
Pause/seek collection waits for native `seeking=no` before capture, briefly
running at 0.01x so the native renderer consumes the target frame.

## Implementation and remaining work

- `MpvBackend.experimentalMacOSRenderer` selects the libmpv render API
  backend; `vo` remains `libmpv`. Null retains the existing native default.
- `ExperimentalMacOSHdrSurface.create()` creates the NSView before player
  initialization. Its same-process pointer is passed as `wid` through
  `PlayerConfiguration.nativeInitializationOptions` before `mpv_initialize`.
- The Cocoa embedding backport is the upstream commit
  `d862eb885f4c83ebe9f1ae41d6b4b91b155786b4`, stored as
  `tool/patches/mpv-macos-embedded-view.patch`.
- `mpv-macos-main-thread-embedding.patch` makes that code safe when Flutter
  initializes mpv on the platform/main thread and keeps the host's menu.
- Public synchronous property queries/updates and delayed destruction use
  a background isolate only in embedded-macOS mode. This avoids a deadlock
  between a main-thread property query and mpv dispatching AppKit work to
  that same thread. Default texture playback keeps its existing behavior.
- Both arm64 and x86_64 native slices build with the normal SDK build scripts.

Before production integration: validate display/headroom changes, native
view composition and Flutter overlays, reference-white calibration,
full-screen/window lifecycle, subtitle
formats and timing, multiple players, performance, and HDR-capable hardware.
The iOS GLES gpu-next PGS/VobSub crash remains outside this macOS prototype.
Native prototype picture-in-picture is explicitly unavailable; it does not
reuse the existing 8-bit BGRA PiP path as if that were HDR.

To use the native host directly:

```dart
final surface = await ExperimentalMacOSHdrSurface.create();
final backend = MpvBackend(
  experimentalMacOSSurface: surface,
  experimentalMacOSRenderer: 'gpu-next',
  mpvOptions: {
    'cocoa-cb-output-csp': 'bt.2100-pq',
    'target-prim': 'bt.2020',
    'target-trc': 'pq',
    'tone-mapping': 'st2094-40',
    // Set target-peak to the integer nits value derived for this display.
  },
);
```

The backend owns the supplied surface and releases it after disposing the
player. Use its `buildVideo()`/`PlayerVideoView` for the native host.
