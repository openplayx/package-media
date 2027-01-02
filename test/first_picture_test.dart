import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/src/utils/first_picture.dart';

void main() {
  late FirstPicture picture;
  final wait = FirstPicture.settle + const Duration(milliseconds: 1);

  setUp(() => picture = FirstPicture());

  void check(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        picture.dispose();
      });

  /// Opens a video and shows its first picture.
  Future<void> open(WidgetTester tester) async {
    picture.onWidth(null);
    picture.onSeeking(true);
    picture.onWidth(640);
    picture.onSeeking(false);
    await tester.pump(wait);
    expect(picture.shown.value, isTrue);
  }

  check('is not covered without any report, as on the web', (tester) async {
    expect(picture.shown.value, isTrue);
  });

  check('the next video is covered until its first picture', (tester) async {
    await open(tester);
    picture.onWidth(null);
    expect(picture.shown.value, isFalse);
    picture.onSeeking(true);
    picture.onWidth(1920);
    await tester.pump(wait);
    expect(picture.shown.value, isFalse, reason: 'Only its size is known');
    picture.onSeeking(false);
    expect(picture.shown.value, isFalse, reason: 'Not on the screen yet');
    await tester.pump(wait);
    expect(picture.shown.value, isTrue);
  });

  check('the end of a jump in the last video does not count', (tester) async {
    await open(tester);
    picture.onWidth(null);
    picture.onSeeking(false);
    picture.onSeeking(true);
    picture.onWidth(640);
    await tester.pump(wait);
    expect(picture.shown.value, isFalse);
    picture.onSeeking(false);
    await tester.pump(wait);
    expect(picture.shown.value, isTrue);
  });

  check('the size may come last', (tester) async {
    picture.onWidth(null);
    picture.onSeeking(true);
    picture.onSeeking(false);
    await tester.pump(wait);
    expect(picture.shown.value, isFalse);
    picture.onWidth(640);
    await tester.pump(wait);
    expect(picture.shown.value, isTrue);
  });

  check('jumps and other sizes in one video never cover it', (tester) async {
    await open(tester);
    var covered = false;
    picture.shown.addListener(() => covered = true);
    for (final width in [640, 1280, 320]) {
      picture.onSeeking(true);
      picture.onWidth(width);
      await tester.pump(const Duration(seconds: 3));
      picture.onSeeking(false);
      await tester.pump(wait);
    }
    expect(covered, isFalse);
  });

  check('appears without a report in the end', (tester) async {
    picture.onWidth(null);
    picture.onWidth(640);
    await tester.pump(FirstPicture.limit * 0.9);
    expect(picture.shown.value, isFalse);
    await tester.pump(FirstPicture.limit);
    expect(picture.shown.value, isTrue);
  });
}
