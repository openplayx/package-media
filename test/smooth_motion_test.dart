import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/smooth_motion.dart';
import 'package:openplayx_playback/playback.dart';

void main() {
  test('paths keep any character, counted in bytes', () {
    expect(
      SmoothMotion.filter('/a:b/lib.so', '/模型,1.bin'),
      '@openplayx-smooth:interpolate=lib=%11%/a:b/lib.so:weights=%13%/模型,1.bin',
    );
  });

  test('every state of the filter has a meaning', () {
    PlayerSmoothMotion? of(String state) =>
        SmoothMotion.status('{"state":"$state"}');
    expect(of('waiting'), PlayerSmoothMotion.starting);
    expect(of('loading'), PlayerSmoothMotion.starting);
    expect(of('active'), PlayerSmoothMotion.active);
    expect(of('not-needed'), PlayerSmoothMotion.notNeeded);
    expect(of('disabled'), PlayerSmoothMotion.paused);
    expect(of('unsupported'), PlayerSmoothMotion.unsupported);
    expect(of('too-large'), PlayerSmoothMotion.unsupported);
    expect(of('too-slow'), PlayerSmoothMotion.tooSlow);
    expect(of('failed'), PlayerSmoothMotion.failed);
    expect(SmoothMotion.status(''), isNull);
    expect(SmoothMotion.status('{}'), isNull);
  });
}
