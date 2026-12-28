import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/subtitle_overlay.dart';

void main() {
  const hd = Size(1920, 1080);
  group('SubtitleLayout', () {
    test('follows the size of the view', () {
      final desktop = SubtitleLayout.of(view: hd, picture: hd);
      expect(desktop.fontSize, closeTo(48.6, .01));
      expect(desktop.bottom, closeTo(54, .01));
      expect(desktop.maxWidth, closeTo(1632, .01));
      const phone = Size(390, 219);
      expect(SubtitleLayout.of(view: phone, picture: phone).fontSize, 16);
      expect(
        SubtitleLayout.of(view: phone, picture: phone, scale: 1.5).fontSize,
        24,
      );
    });

    test('sits in the picture of a wide film, as large as usual', () {
      final film = SubtitleLayout.of(view: hd, picture: const Size(1920, 800));
      expect(film.fontSize, closeTo(48.6, .01));
      expect(film.bottom, closeTo(140 + 54, .01));
    });

    test('stays in view when the picture is cropped', () {
      final crop = SubtitleLayout.of(view: hd, picture: const Size(2592, 1458));
      expect(crop.bottom, closeTo(54, .01));
      expect(crop.maxWidth, closeTo(1632, .01));
    });

    test('rises above controls only when they reach it', () {
      double bottom(double clearance, [Size picture = hd]) => SubtitleLayout.of(
        view: hd,
        picture: picture,
        clearance: clearance,
      ).bottom;
      expect(bottom(40), closeTo(54, .01));
      expect(bottom(150), 150);
      expect(bottom(150, const Size(1920, 800)), closeTo(194, .01));
      expect(bottom(5000), 540);
    });
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = hd;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: child),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('draws the text in the picture, above controls', (tester) async {
    Widget stage(double clearance) => SubtitleStage(
      view: hd,
      clearance: clearance,
      child: const SubtitleOverlay(
        text: ' one \n\ntwo',
        videoSize: Size(1920, 800),
      ),
    );
    await pump(tester, stage(0));
    expect(find.text('one\ntwo'), findsNWidgets(2)); // Outline and fill.
    final text = find.byType(SubtitleText);
    expect(tester.getRect(text).bottom, closeTo(1080 - 194, .5));
    expect(tester.getRect(text).center.dx, closeTo(960, .5));
    await pump(tester, stage(300));
    expect(tester.getRect(text).bottom, closeTo(780, .5));
  });

  testWidgets('undoes the stretch of the picture', (tester) async {
    // A 4:3 video shown as 16:9.
    await pump(
      tester,
      Center(
        child: Transform.scale(
          scaleX: 4 / 3,
          child: const SizedBox(
            width: 1440,
            height: 1080,
            child: SubtitleStage(
              view: hd,
              stretch: 4 / 3,
              child: SubtitleOverlay(text: 'x', videoSize: Size(640, 480)),
            ),
          ),
        ),
      ),
    );
    final text = find.byType(SubtitleText);
    expect(
      tester.getRect(text).width,
      closeTo(tester.getSize(text).width, .01),
    );
    expect(tester.getRect(text).bottom, closeTo(1026, .5));
  });

  testWidgets('shows nothing without text', (tester) async {
    await pump(
      tester,
      const SubtitleOverlay(text: '\n', videoSize: hd, scale: 2),
    );
    expect(find.byType(Text), findsNothing);
  });
}
