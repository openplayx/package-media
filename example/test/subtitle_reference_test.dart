import 'package:flutter_test/flutter_test.dart';

import '../integration_test/subtitle_reference.dart';

void main() {
  final reference = [
    for (var i = 0; i < 144; i++) ...[
      (i % 16) * 16,
      (i ~/ 16) * 28,
      (i * 37) % 256,
    ],
  ];
  test('HDR gain and lift preserve the spatial reference', () {
    final measured = [for (final v in reference) v * .65 + 25];
    expect(hdrReferenceError(measured, reference), closeTo(0, .00001));
  });
  test('wide gamut channel mixing preserves the spatial reference', () {
    final measured = <double>[];
    for (var i = 0; i < reference.length; i += 3) {
      measured.addAll([
        reference[i] * .7 + reference[i + 1] * .1 + 10,
        reference[i + 1] * .8 + reference[i + 2] * .1 + 12,
        reference[i + 2] * .65 + reference[i] * .1 + 15,
      ]);
    }
    expect(hdrReferenceError(measured, reference), closeTo(0, .00001));
  });
  test('blank and inverted frames cannot be calibrated into a pass', () {
    expect(
      hdrReferenceError(List.filled(reference.length, 0), reference),
      isNull,
    );
    expect(
      hdrReferenceError([for (final v in reference) 255.0 - v], reference),
      isNull,
    );
  });
  test('displaced blocks remain a spatial error after color calibration', () {
    final shifted = [
      for (var i = 0; i < reference.length; i++)
        reference[(i + 111) % reference.length].toDouble(),
    ];
    final error = hdrReferenceError(shifted, reference);
    expect(error == null || error > 35, isTrue);
  });
}
