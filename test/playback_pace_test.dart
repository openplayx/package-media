import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:media_kit_video/src/utils/playback_pace.dart';

void main() {
  /// Plays 24 fps video for 20 seconds; the seconds until it is too slow.
  int? play({double speed = 1, double drops = 0, double rate = 1, int? seek}) {
    final pace = PlaybackPace();
    for (var second = 0; second <= 20; second += 2) {
      if (pace.isTooSlow(
        time: Duration(seconds: second),
        position: second * speed + (seek != null && second >= seek ? 60 : 0),
        dropped: second * rate * 24 * drops,
        rate: rate,
        fps: 24,
      )) {
        return second;
      }
    }
    return null;
  }

  test('a device that keeps up is never too slow', () {
    expect(play(), isNull);
    expect(play(drops: 0.05), isNull);
    expect(play(seek: 6), isNull);
    expect(play(speed: 2, rate: 2), isNull);
  });

  test('playing slowly or dropping frames twice in a row is too slow', () {
    expect(play(speed: 0.6), 4);
    expect(play(drops: 0.4), 4);
    expect(play(speed: 1, rate: 2), 4);
    // A seek starts over.
    expect(play(speed: 0.6, seek: 4), 8);
  });

  test(
    'one slow moment, a pause and a new renderer are not held against it',
    () {
      final pace = PlaybackPace();
      bool at(int second, double position, [double dropped = 0]) =>
          pace.isTooSlow(
            time: Duration(seconds: second),
            position: position,
            dropped: dropped,
            rate: 1,
            fps: 24,
          );
      expect(at(0, 0), isFalse);
      expect(at(2, 1), isFalse);
      expect(at(4, 3), isFalse);
      expect(at(6, 4), isFalse);
      pace.reset();
      expect(at(60, 4, 50), isFalse);
      expect(at(62, 5, 50), isFalse);
      expect(at(64, 7, 2), isFalse);
    },
  );
}
