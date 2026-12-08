# Native HDR output — 2026-12-08

This change connects native HDR display paths rather than only decoding HDR
files into Flutter's SDR external textures. The implementation and platform
requirements are described in [HDR_PLAYBACK.md](HDR_PLAYBACK.md). This record is
not a certification of every device, format or display mode.

## User sample and privacy

The SMB file matching YouTube ID `UYmvFzDuO5k` contains AV1 10-bit, 1280×720,
60 fps, BT.2020 and HLG (`arib-std-b67`). Its filename says 4K; the downloaded
stream is 720p. Only the first 32 MiB were read for probing, and a 30-second
stream-copy excerpt was used for device testing. The original SMB file was not
modified. No full-file hash was collected or inferred from the excerpt.

Samples were transferred directly to each test app's private container. No SMB
credentials or source video are committed. Temporary local evidence is under
`build/hdr-native-20261208/`, including runtime JSON, build logs, compositor
capture, native-library/APK hashes and repository revisions with dirty state.

## Observed results

| Platform | Evidence | Result / remaining work |
|---|---|---|
| iPhone 14, iOS 27.2.1 (24B156) | User HLG excerpt, native Metal RGBA16Float / linear BT.2020; IOSurface zero-copy; screen EDR headroom 8; frames presented | HLG playback, pause, seek and teardown passed; physical highlight luminance and visual reference comparison were not measured |
| Pixel 9, Android 17 | User HLG excerpt; real SurfaceView, RGBA_1010102; SurfaceFlinger/HWC layer BT2020 / ST2084 / Full; HDR-layer event present | Native HDR activation and playback/pause/seek/teardown passed; installed APK hash matched build; optical accuracy and long-run performance remain unverified |
| Main OpenPlayX iOS app | `flutter build ios --debug --no-codesign` | Build/link passed; this unsigned build was not installed over the user's main app |
| Apple TV | Native P010 PQ sample-buffer path and match-content criteria; `flutter-tvos build tvos --profile --no-codesign` | Build/link passed. Signed device test blocked by missing tvOS development provisioning profile / Xcode account; actual HDMI HDR transition not verified |
| macOS | Existing native Cocoa EDR implementation retained | No new HDR-panel brightness certification; previous SDR-monitor limitations still apply |
| Windows | Native gpu-next / D3D11 window and build dependencies connected | No Windows build/device verification in this run; requires rebuilt native SDK and OS HDR |
| Linux | Native gpu-next / Wayland Vulkan window and build dependencies connected | No Linux build/HDR compositor verification in this run. X11 keeps explicit SDR fallback |

Android can report UNKNOWN from the native-window default-dataspace getter even
when queued buffers are PQ. The runtime therefore also validates the patched
EGL contract against the live `gpu` output target (BT.2020/PQ). The contract is
opt-in only with the matching native helper version and a successfully created
10-bit PQ surface. The independent SurfaceFlinger capture confirms PQ buffers
and a hardware HDR layer; this is not inferred from the input filename or codec.

The Android signal MaxCLL hint is a post-mapping ceiling, not a claimed source
mastering-display measurement. Unsupported EGL metadata hints do not certify
accurate brightness. The observed compositor HDR/SDR ratio and device headroom
are not optical measurements of physical panel nits.

The iPhone frame counters include startup and debug/test-harness work. They do
not establish sustained 4K60 performance. The new IOSurface path avoids the
original float readback/upload on the tested iPhone; unsupported sharing retains
a bounded float fallback and needs separate performance acceptance.

HLG, HDR10/PQ and SDR control cases also passed on both iPhone 14 and Pixel 9,
including repeated native-output creation and teardown. HDR10 used VideoToolbox
copy-back on iPhone and MediaCodec on Pixel; the user AV1/HLG file decoded in
software on these test paths. SDR was reported as SDR even while transported
through the native wide-range surface. This checks metadata/reporting and
playback behaviour; it does not certify SDR appearance on a non-HDR display.

## Reproduction

The host `example/integration_test/native_hdr_playback_test.dart` opens an
explicit private file, checks decoded source and actual native-output reporting,
then tests pause, seek and teardown. Default file on iOS:
`<app-container>/Documents/hlg.mkv`. Android may use an explicit private URI.
`OPX_HDR_CONTROLS=true` additionally reads `hdr10.mkv` and `sdr.mkv` from the same
folder and verifies HDR10/PQ plus SDR handling. Control clips must exceed 15 s
and be seekable. The fixture HDR10 control was extended by stream copy; the SDR
control is an explicitly BT.709-tagged H.264 test pattern.

```sh
cd example
flutter test integration_test/native_hdr_playback_test.dart -d <android-device> \
  --no-uninstall --dart-define=OPX_EXPECT_HDR=true \
  --dart-define=OPX_HDR_CONTROLS=true \
  --dart-define=OPX_HDR_URL=file:///data/user/0/<test-package>/files/hlg.mkv
```

For a wirelessly connected iPhone this Flutter version's `test` command rejects
port publication. Use `flutter run --debug --no-hot --publish-port` with the same
test entry/defines and confirm the test-completion log. For Apple TV the
standalone `example/lib/native_hdr_smoke.dart` host checks native P010 delivery;
a signed device build and the private `Documents/hlg.mkv` sample are required.

`OPX_NATIVE_SDK_ONLY=1` was used only after staging the required native libraries;
it must not be used to avoid rebuilding an older Android SDK for release.

## Scope of remaining acceptance

Complete HDR10+/Dolby Vision dynamic-metadata reproduction, HDR PiP, rotation and
fullscreen visual comparison, display transitions, unsupported-display fallback
appearance, long playback, high-resolution performance and release-package
binding remain separate checks. The new iOS foreground path restores HDR after
the existing SDR/CPU PiP fallback; PiP lifecycle has not been newly certified here.

The fixed format/device matrix in [HDR_ACCEPTANCE.md](HDR_ACCEPTANCE.md) remains
partially complete. A successful compile or source-metadata probe must not be
promoted to physical HDR display acceptance.

## API references

- [Apple: displaying HDR in a Metal layer](https://developer.apple.com/documentation/metal/displaying-hdr-content-in-a-metal-layer)
- [Apple: HDR video metadata](https://developer.apple.com/documentation/technotes/tn3145-hdr-video-metadata)
- [Khronos: EGL surface CTA-861.3 metadata](https://registry.khronos.org/EGL/extensions/EXT/EGL_EXT_surface_CTA861_3_metadata.txt)
