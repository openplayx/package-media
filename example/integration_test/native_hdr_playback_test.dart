import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const url = String.fromEnvironment('OPX_HDR_URL');
  const expectHdr = bool.fromEnvironment('OPX_EXPECT_HDR');
  const controls = bool.fromEnvironment('OPX_HDR_CONTROLS');
  const captureSeconds = int.fromEnvironment(
    'OPX_HDR_CAPTURE_SECONDS',
    defaultValue: 12,
  );
  for (final sample in [
    (file: 'hlg.mkv', source: 'HLG'),
    if (controls) (file: 'hdr10.mkv', source: 'HDR10'),
    if (controls) (file: 'sdr.mkv', source: 'SDR'),
  ]) {
    testWidgets('Native ${sample.source} output, pause, seek and teardown', (
      tester,
    ) async {
      final uri = url.isEmpty
          ? Uri.file(
              '${Directory.systemTemp.parent.path}/Documents/${sample.file}',
            )
          : Uri.parse(url).resolve(sample.file);
      final backend = createMpvBackend();
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox.expand(child: PlayerVideoView(backend: backend)),
          ),
        );
        await tester.runAsync(() => backend.open(uri));
        final watch = Stopwatch()..start();
        while (watch.elapsed.inSeconds < 20 &&
            (backend.value.position.inSeconds < 3 ||
                backend.value.videoOutput.source == 'unknown')) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)),
          );
          await tester.pump();
        }
        debugPrint('HDR_CAPTURE ready');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: captureSeconds)),
        );
        await tester.pump();
        final output = backend.value.videoOutput;
        final report = <String, dynamic>{
          'source': output.source,
          'hdr': output.hdr,
          'headroom': output.headroom,
          'renderer': output.renderer,
          'fallbackReason': output.fallbackReason,
        };
        if (backend is MpvBackend) {
          final handle = await backend.pictureInPictureHandle();
          final native =
              await const MethodChannel('com.alexmercerind/media_kit_video')
                  .invokeMapMethod<String, dynamic>('VideoOutput.HdrStatus', {
                    'handle': '$handle',
                  });
          report['native'] = native;
          if (Platform.isIOS && native?['nativeSurface'] == true) {
            expect(
              native?['framesPresented'],
              greaterThan(0),
              reason:
                  'A native surface must present video while playback advances',
            );
          }
          for (final name in [
            'video-params',
            'video-target-params',
            'frame-drop-count',
            'decoder-frame-drop-count',
            'hwdec-current',
          ]) {
            try {
              report[name] = await backend.getProperty(name);
            } catch (_) {}
          }
        }
        debugPrint('NATIVE_HDR_REPORT ${jsonEncode(report)}');
        expect(backend.value.position.inSeconds, greaterThanOrEqualTo(3));
        expect(output.source, sample.source);
        if (sample.source == 'SDR') {
          expect(output.hdr, isFalse);
        } else if (expectHdr) {
          expect(output.hdr, isTrue, reason: jsonEncode(report));
        }
        await tester.runAsync(backend.pause);
        await tester.runAsync(() => backend.seek(const Duration(seconds: 10)));
        await tester.runAsync(backend.play);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 2)),
        );
        await tester.pump();
        expect(backend.value.position.inSeconds, greaterThanOrEqualTo(10));
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await tester.runAsync(backend.close);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
