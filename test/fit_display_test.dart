import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:media_kit_video/src/utils/fit_display.dart';

void main() {
  test('a video is never drawn with more pixels than the display has', () {
    const tv = Size(1920, 1080);
    expect(fitDisplay(const Size(3840, 2160), tv), tv);
    expect(fitDisplay(const Size(3840, 1600), tv), const Size(1920, 800));
    expect(fitDisplay(const Size(1280, 720), tv), const Size(1280, 720));
    // A phone held upright can turn to show the video larger.
    const phone = Size(1080, 2424);
    expect(fitDisplay(const Size(3840, 2160), phone), tv);
    expect(fitDisplay(const Size(2160, 3840), phone), const Size(1080, 1920));
    expect(
      fitDisplay(const Size(3840, 2160), Size.zero),
      const Size(3840, 2160),
    );
  });
}
