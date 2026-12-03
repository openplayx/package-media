# macOS HDR playback

The default `RoutedPlayerBackend` creates `MacOSMpvBackend` on macOS through
`createMpvBackend()`. Direct `MpvBackend()` construction remains the low-level
texture API. Other platforms keep their previous output paths.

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
