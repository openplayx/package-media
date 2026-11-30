import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// mpv reports the stream read speed (cache-speed) while playing.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('mpv reports read speed while playing', (tester) async {
    final path = Platform.environment['OPX_READ_SPEED_MEDIA'] ??
        const String.fromEnvironment('OPX_READ_SPEED_MEDIA');
    if (path.isEmpty) return;
    final backend = MpvBackend(mpvOptions: {'ao': 'null'});
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerVideoView(backend: backend),
      ),
    );
    try {
      await tester.runAsync(() => backend.open(Uri.file(path)));
      final watch = Stopwatch()..start();
      while (backend.value.readSpeedMBps == null &&
          watch.elapsed < const Duration(seconds: 15)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
      }
      debugPrint('read speed: ${backend.value.readSpeedMBps} MB/s');
      expect(backend.value.readSpeedMBps, isNotNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      backend.dispose();
    }
  });
}
