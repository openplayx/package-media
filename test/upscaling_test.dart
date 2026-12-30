import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/src/video_controller/native_video_controller/real.dart';

void main() {
  test('the Apple HDR surface only exposes picture controls on iOS', () {
    const surface = 'com.openplayx/hdr-apple';
    expect(
      NativeVideoController.supportsPictureControls('tvos', surface),
      false,
    );
    expect(NativeVideoController.supportsPictureControls('ios', surface), true);
    expect(NativeVideoController.supportsPictureControls('ios', null), false);
  });

  Size size(Size video, Size? display) =>
      NativeVideoController.outputSize(video, display);

  test('draws small videos at their size on screen', () {
    expect(
      size(const Size(1280, 720), const Size(2560, 1600)),
      const Size(2560, 1440),
    );
    expect(
      size(const Size(720, 1280), const Size(2560, 1440)),
      const Size(810, 1440),
    );
  });

  test('never draws below the size of the video', () {
    expect(
      size(const Size(3840, 2160), const Size(1280, 720)),
      const Size(3840, 2160),
    );
    expect(size(const Size(1280, 720), null), const Size(1280, 720));
    expect(size(const Size(1280, 720), Size.zero), const Size(1280, 720));
    expect(size(Size.zero, const Size(1280, 720)), Size.zero);
  });

  test('stops at 4K', () {
    expect(
      size(const Size(1920, 1080), const Size(6016, 3384)),
      const Size(3840, 2160),
    );
  });
}
