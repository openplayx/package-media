import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../tool/orientation_pixels.dart';

img.Image quadrants(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final colors = [
        [228, 62, 34],
        [127, 247, 73],
        [28, 34, 245],
        [254, 253, 81],
      ];
      final rgb = colors[(y < height ~/ 2 ? 0 : 2) + (x < width ~/ 2 ? 0 : 1)];
      image.setPixelRgb(x, y, rgb[0], rgb[1], rgb[2]);
    }
  }
  return image;
}

void main() {
  const expected = ['red', 'green', 'blue', 'yellow'];
  for (final size in [(160, 80), (80, 160)]) {
    test('accepts HDR capture chroma in ${size.$1}x${size.$2}', () {
      expect(
        () => orientationPixels(
          quadrants(size.$1, size.$2),
          expected,
          size.$1 / size.$2,
        ),
        returnsNormally,
      );
    });
  }
  for (final angle in [90, 180, 270]) {
    test('rejects unexpected $angle degree rotation', () {
      final image = img.copyRotate(quadrants(160, 80), angle: angle);
      expect(
        () => orientationPixels(image, expected, image.width / image.height),
        throwsStateError,
      );
    });
  }
  test('rejects vertical flip (original iOS defect)', () {
    expect(
      () =>
          orientationPixels(img.flipVertical(quadrants(160, 80)), expected, 2),
      throwsStateError,
    );
  });
  test('rejects horizontal mirror', () {
    expect(
      () => orientationPixels(
        img.flipHorizontal(quadrants(160, 80)),
        expected,
        2,
      ),
      throwsStateError,
    );
  });
  test('rejects blank video', () {
    expect(
      () => orientationPixels(img.Image(width: 160, height: 80), expected, 2),
      throwsStateError,
    );
  });
  for (final dimensions in [(320, 640, 320, 160), (640, 320, 160, 320)]) {
    test(
      'handles contain letterboxing in ${dimensions.$1}x${dimensions.$2}',
      () {
        final screenshot = img.Image(
          width: dimensions.$1,
          height: dimensions.$2,
        );
        img.compositeImage(
          screenshot,
          quadrants(dimensions.$3, dimensions.$4),
          dstX: (dimensions.$1 - dimensions.$3) ~/ 2,
          dstY: (dimensions.$2 - dimensions.$4) ~/ 2,
        );
        expect(
          () => orientationPixels(
            screenshot,
            expected,
            dimensions.$3 / dimensions.$4,
          ),
          returnsNormally,
        );
      },
    );
  }
  test('accepts dim HDR screenshot without confusing green and yellow', () {
    final image = quadrants(160, 80);
    final colors = [
      [102, 62, 40],
      [102, 126, 74],
      [45, 21, 111],
      [123, 127, 78],
    ];
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final rgb = colors[(y < 40 ? 0 : 2) + (x < 80 ? 0 : 1)];
        image.setPixelRgb(x, y, rgb[0], rgb[1], rgb[2]);
      }
    }
    expect(() => orientationPixels(image, expected, 2), returnsNormally);
    expect(
      () => orientationPixels(img.flipVertical(image), expected, 2),
      throwsStateError,
    );
  });
}
