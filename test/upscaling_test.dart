import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/src/utils/fit_display.dart';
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

  Size size(Size video, Size? display) => enlargeToDisplay(video, display);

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

  test('asks only the outputs that cannot know their size on screen', () {
    expect(
      [
        'macos',
        'windows',
        'ios',
        'tvos',
        'linux',
        'android',
      ].where(NativeVideoController.upscalesInDart),
      ['macos', 'windows'],
    );
  });

  test('keeps the size on Windows while a panel covers a part', () {
    const window = Size(2880, 1620), besidePanel = Size(2160, 1620);
    expect(NativeVideoController.larger(besidePanel, window), window);
    expect(NativeVideoController.larger(window, besidePanel), window);
  });

  test('stops at 4K', () {
    expect(
      size(const Size(1920, 1080), const Size(6016, 3384)),
      const Size(3840, 2160),
    );
  });

  test('fills an Android screen whichever way it is held', () {
    Size android(Size video, Size display, {bool texture = true}) =>
        androidOutputSize(video, display, texture: texture, enlarge: true);
    const phone = Size(1080, 2424), turned = Size(2424, 1080);
    for (final display in [phone, turned]) {
      expect(android(const Size(1280, 720), display), const Size(1920, 1080));
      expect(android(const Size(720, 1280), display), const Size(1080, 1920));
      // Flutter draws no more pixels than the screen has.
      expect(android(const Size(3840, 2160), display), const Size(1920, 1080));
      expect(
        androidOutputSize(
          const Size(1280, 720),
          display,
          texture: true,
          enlarge: false,
        ),
        const Size(1280, 720),
      );
    }
    // A native surface keeps all pixels of the video.
    expect(
      android(const Size(3840, 2160), const Size(1920, 1080), texture: false),
      const Size(3840, 2160),
    );
  });
}
