import 'dart:math' as math;

import 'package:image/image.dart' as img;

/// Assert display geometry using chroma dominance, tolerant of HDR screen
/// capture gamut/tone mapping. A black/blank or mirrored frame must fail.
List<List<num>> orientationPixels(
  img.Image image,
  List<String> expected,
  double aspect,
) {
  final width = math.min(image.width.toDouble(), image.height * aspect);
  final height = width / aspect;
  final colors = <List<num>>[];
  for (final point in [(-1, -1), (1, -1), (-1, 1), (1, 1)]) {
    final x = (image.width / 2 + point.$1 * width / 4).round();
    final y = (image.height / 2 + point.$2 * height / 4).round();
    // Small interior patches tolerate chroma subsampling and capture noise.
    final rgb = [0.0, 0.0, 0.0];
    for (var dy = -2; dy <= 2; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final p = image.getPixel(x + dx, y + dy);
        rgb[0] += p.r / 25;
        rgb[1] += p.g / 25;
        rgb[2] += p.b / 25;
      }
    }
    colors.add(rgb);
  }
  for (var i = 0; i < expected.length; i++) {
    final [r, g, b] = colors[i];
    final margin = math.max(12, math.max(r, math.max(g, b)) * .1);
    final matches = switch (expected[i]) {
      'red' => r > g + margin && r > b + margin,
      'green' => g > r + margin && g > b + margin,
      'blue' => b > r + margin && b > g + margin,
      'yellow' => r > b + margin && g > b + margin && (r - g).abs() < margin,
      _ => throw ArgumentError('Unknown expected color ${expected[i]}'),
    };
    if (!matches) {
      throw StateError(
        'Quadrant $i expected ${expected[i]}, actual RGB=$colors',
      );
    }
  }
  return colors;
}
