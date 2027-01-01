import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

// Run with LIBMPV_LIBRARY_PATH pointing to the bundled or installed libmpv.
void main() {
  test(
    'observed properties never make the App wait for a busy mpv',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['LIBMPV_LIBRARY_PATH'],
      );
      NativePlayer.test = true;
      addTearDown(() => NativePlayer.test = false);
      final player = Player();
      addTearDown(player.dispose);
      final native = player.platform as NativePlayer;
      await native.setProperty('vo', 'null');
      await native.setProperty('ao', 'null');
      // Filters run on mpv's core thread, so each picture keeps it busy, like
      // a video output that is starting. A synchronous read would wait for it.
      await native.setProperty(
        'vf',
        'lavfi=[scale=1280:720,nlmeans=s=3:p=7:r=15]',
      );

      var events = 0;
      await native.observeProperty('time-pos', (_) async => events++);

      final clock = Stopwatch()..start();
      var last = 0, worst = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = clock.elapsedMilliseconds;
        worst = max(worst, now - last);
        last = now;
      });
      addTearDown(timer.cancel);
      final video = File('example/assets/enhancement/sdr-360p.mp4').absolute;
      await player.open(Media(video.path));
      await Future<void>.delayed(const Duration(seconds: 3));
      timer.cancel();

      expect(events, greaterThan(0));
      expect(worst, lessThan(1000), reason: 'longest stall in milliseconds');
    },
    skip: Platform.environment['LIBMPV_LIBRARY_PATH'] == null,
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'reading and changing properties never makes the App wait for a busy mpv',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['LIBMPV_LIBRARY_PATH'],
      );
      NativePlayer.test = true;
      addTearDown(() => NativePlayer.test = false);
      final player = Player();
      addTearDown(player.dispose);
      final native = player.platform as NativePlayer;
      await native.setProperty('vo', 'null');
      await native.setProperty('ao', 'null');
      // Keeps mpv's core thread asleep for two seconds at each picture.
      await native.setProperty(
        'vf',
        'lavfi=[fps=25,realtime=speed=0.02:limit=10]',
      );
      final video = File('example/assets/enhancement/sdr-360p.mp4').absolute;
      await player.open(Media(video.path));
      await Future<void>.delayed(const Duration(seconds: 1));

      final clock = Stopwatch()..start();
      var last = 0, worst = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = clock.elapsedMilliseconds;
        worst = max(worst, now - last);
        last = now;
      });
      addTearDown(timer.cancel);
      for (var i = 1; i <= 3; i++) {
        await native.setProperty('sub-delay', '$i', nonBlocking: true);
        final delay = await native.getProperty('sub-delay', nonBlocking: true);
        expect(double.parse(delay), i);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      timer.cancel();

      // mpv was really busy, and the App kept running meanwhile.
      expect(clock.elapsedMilliseconds, greaterThan(1500));
      expect(worst, lessThan(1000), reason: 'longest stall in milliseconds');
    },
    skip: Platform.environment['LIBMPV_LIBRARY_PATH'] == null,
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
