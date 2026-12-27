import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Frame interpolation on the real renderer and GPU (x86_64 Linux).
/// OPX_SMOOTH_MODEL: rife-v4.6.bin; OPX_SMOOTH_MEDIA: a 24 fps film of at
/// least a minute, at most 1080p, for a GPU that is fast enough for it.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const model = String.fromEnvironment('OPX_SMOOTH_MODEL');
  const media = String.fromEnvironment('OPX_SMOOTH_MEDIA');

  testWidgets('smooth motion', (tester) async {
    expect(File(model).existsSync() && File(media).existsSync(), isTrue);
    Future<void> wait(int milliseconds) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
      );
      await tester.pump();
    }

    final backend = MpvBackend();
    Future<void> until(PlayerSmoothMotion status) async {
      for (var i = 0; i < 100 && backend.smoothMotion != status; i++) {
        await wait(100);
      }
      expect(backend.smoothMotion, status);
    }

    Future<double> number(String property) async =>
        double.parse(await backend.getProperty(property));

    try {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.expand(child: PlayerVideoView(backend: backend)),
        ),
      );
      expect(backend.supportsSmoothMotion, isFalse);
      for (var i = 0; i < 50 && !backend.supportsSmoothMotion; i++) {
        await wait(100);
      }
      expect(backend.supportsSmoothMotion, isTrue);

      await tester.runAsync(() => backend.setSmoothMotion(model));
      await tester.runAsync(() => backend.open(Uri.file(media)));
      await until(PlayerSmoothMotion.active);
      await wait(3000);
      final dropped = await number('frame-drop-count');
      await wait(10000);
      final fps = await number('estimated-vf-fps');
      final drops = await number('frame-drop-count') - dropped;
      debugPrint(
        'SMOOTH fps $fps drops $drops avsync ${await number('avsync')} '
        '${await backend.getProperty('vf-metadata/openplayx-smooth')}',
      );
      // Dropped frames are only printed: where Flutter gives no EGL context the
      // picture is drawn by the CPU, which also drops them at a native 60 fps.
      // 60, or 48 while something else uses the device.
      final goal = await number('vf-metadata/openplayx-smooth/fps');
      expect(goal, greaterThan(47));
      expect(fps, closeTo(goal, 1));
      expect((await number('avsync')).abs(), lessThan(0.05));

      await tester.runAsync(() => backend.setSpeed(2));
      await until(PlayerSmoothMotion.paused);
      await wait(2000);
      expect(await number('estimated-vf-fps'), closeTo(24, 2));
      await tester.runAsync(() => backend.setSpeed(1));
      await until(PlayerSmoothMotion.active);

      await tester.runAsync(
        () =>
            backend.seek(backend.value.position + const Duration(seconds: 20)),
      );
      await wait(2000);
      expect(backend.smoothMotion, PlayerSmoothMotion.active);

      // The choice stays for the next media.
      await tester.runAsync(() => backend.open(Uri.file(media)));
      await wait(1500);
      await until(PlayerSmoothMotion.active);

      await tester.runAsync(() => backend.setSmoothMotion(null));
      expect(backend.smoothMotion, PlayerSmoothMotion.off);
      await wait(2000);
      expect(await number('estimated-vf-fps'), closeTo(24, 1));
      expect(backend.value.status, PlaybackStatus.playing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(backend.close);
    }
  });
}
