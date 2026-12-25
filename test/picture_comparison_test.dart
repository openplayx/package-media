import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/picture_comparison.dart';

void main() {
  const before = Color(0xFFFF0000), after = Color(0xFF0000FF);
  final screen = GlobalKey();

  Widget app(PictureComparison comparison, Color video, {bool still = false}) =>
      MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: screen,
            child: PictureComparisonView(
              comparison: comparison,
              child: ColoredBox(color: video, child: const SizedBox.expand()),
            ),
          ),
        ),
      );

  Future<bool> hold(WidgetTester tester, PictureComparison comparison) async {
    bool? held;
    unawaited(comparison.hold().then((value) => held = value));
    // The copy is made outside the test's clock, then shown in a frame.
    for (var i = 0; i < 50 && held == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    return held!;
  }

  Future<Color> pixel(WidgetTester tester, Offset at) async =>
      (await tester.runAsync(() async {
        final image =
            await (screen.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final i = (at.dy.toInt() * image.width + at.dx.toInt()) * 4;
        return Color.fromARGB(
          255,
          bytes.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }))!;

  testWidgets('wipes from the picture before to the one after', (tester) async {
    final comparison = PictureComparison();
    await tester.pumpWidget(app(comparison, before));
    expect(await hold(tester, comparison), isTrue);
    await tester.pumpWidget(app(comparison, after));
    expect(await pixel(tester, const Offset(100, 300)), before);

    var done = false;
    unawaited(comparison.reveal().then((_) => done = true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    // 800 x 600: the line leans to the right at the top.
    expect(await pixel(tester, const Offset(300, 300)), after);
    expect(await pixel(tester, const Offset(500, 300)), before);
    expect(await pixel(tester, const Offset(450, 10)), after);
    expect(await pixel(tester, const Offset(350, 590)), before);
    expect(done, isFalse);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(done, isTrue);
    expect(await pixel(tester, const Offset(700, 300)), after);
  });

  testWidgets('release ends the wipe at once', (tester) async {
    final comparison = PictureComparison();
    await tester.pumpWidget(app(comparison, before));
    expect(await hold(tester, comparison), isTrue);
    await tester.pumpWidget(app(comparison, after));
    var done = false;
    unawaited(comparison.reveal().then((_) => done = true));
    await tester.pump(const Duration(milliseconds: 100));
    comparison.release();
    await tester.pump();
    expect(done, isTrue);
    expect(await pixel(tester, const Offset(700, 300)), after);
  });

  testWidgets('nothing moves with reduced motion or without a view', (
    tester,
  ) async {
    final comparison = PictureComparison();
    expect(await comparison.hold(), isFalse);
    await comparison.reveal();
    await tester.pumpWidget(app(comparison, before, still: true));
    expect(await hold(tester, comparison), isFalse);
  });

  testWidgets('leaving the player ends the wipe', (tester) async {
    final comparison = PictureComparison();
    await tester.pumpWidget(app(comparison, before));
    expect(await hold(tester, comparison), isTrue);
    var done = false;
    unawaited(comparison.reveal().then((_) => done = true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
    expect(done, isTrue);
  });
}
