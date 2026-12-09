import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const fixtures = String.fromEnvironment('OPX_HDR_FIXTURES');
  testWidgets(
    'Shipping HDR backend: repeated teardown and subtitles',
    (tester) async {
      const hdr10plus = String.fromEnvironment('OPX_HDR10PLUS_SAMPLE');
      for (final sample in [
        'sdr-720p60',
        'hdr10',
        'hlg',
        if (hdr10plus != '') 'hdr10plus',
        'hdr10',
      ]) {
        final backend = createMpvBackend();
        try {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: 640,
                height: 360,
                child: PlayerVideoView(backend: backend),
              ),
            ),
          );
          await tester.runAsync(
            () => backend.open(
              Uri.file(
                sample == 'hdr10plus' ? hdr10plus : '$fixtures/$sample.mp4',
              ),
            ),
          );
          final watch = Stopwatch()..start();
          debugPrint('Verifying $sample');
          while ((backend.value.position.inMilliseconds < 500 ||
                  backend.value.videoOutput.source == 'unknown') &&
              watch.elapsed.inSeconds < 20) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 250)),
            );
            await tester.pump();
          }
          expect(
            backend.value.position.inMilliseconds,
            greaterThanOrEqualTo(500),
          );
          expect(
            backend.value.videoOutput.source,
            sample == 'sdr-720p60'
                ? 'SDR'
                : sample == 'hlg'
                ? 'HLG'
                : sample == 'hdr10plus'
                ? 'HDR10+'
                : 'HDR10',
          );
          if (sample == 'sdr-720p60') {
            expect(backend.value.videoSize, const Size(1280, 720));
            expect(backend.value.videoOutput.hdr, isFalse);
          }
          if (backend.value.videoOutput.edrReady) {
            expect(backend.value.videoOutput.renderer, 'gpu-next / Cocoa EDR');
            expect(find.byType(AppKitView), findsOneWidget);
          } else {
            expect(backend.value.videoOutput.renderer, 'gpu-next / SDR texture');
            // On SDR displays, stay on Flutter's CVPixelBuffer texture path
            // rather than embedding CAOpenGLLayer via AppKitView (which caused
            // brightness/color flicker on 720p60 SDR playback).
            expect(find.byType(AppKitView), findsNothing);
          }
          expect(
            backend.value.videoOutput.dynamicMetadata,
            sample == 'hdr10plus',
          );
          if (backend.value.videoOutput.headroom <= 1) {
            expect(backend.value.videoOutput.hdr, isFalse);
          }
          if (sample == 'hdr10' && backend.value.videoOutput.edrReady) {
            final other = RoutedPlayerBackend();
            try {
              bool opened = false;
              Object? openError;
              await tester.runAsync(() async {
                other
                    .open(Uri.file('$fixtures/hdr10.mp4'))
                    .then(
                      (_) {
                        opened = true;
                      },
                      onError: (Object error) {
                        openError = error;
                        opened = true;
                      },
                    );
              });
              await tester.pumpWidget(
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Stack(
                    children: [
                      SizedBox(
                        width: 640,
                        height: 360,
                        child: backend.buildVideo(),
                      ),
                      SizedBox(
                        width: 160,
                        height: 90,
                        child: other.buildVideo(),
                      ),
                    ],
                  ),
                ),
              );
              final openingWatch = Stopwatch()..start();
              while (!opened && openingWatch.elapsed.inSeconds < 15) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 100)),
                );
                await tester.pump();
              }
              debugPrint(
                'Concurrent player opened: ${other.engine}, ${other.value.status}',
              );
              expect(openError, isNull);
              expect(opened, isTrue);
              final wait = Stopwatch()..start();
              while (other.value.position.inMilliseconds < 500 &&
                  wait.elapsed.inSeconds < 15) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 250)),
                );
                await tester.pump();
              }
              expect(
                other.value.position.inMilliseconds,
                greaterThanOrEqualTo(500),
              );
              expect(other.engine, MediaEngine.vlc);
              expect(other.value.videoOutput.hdr, isFalse);
              expect(other.fellBack, isTrue);
            } finally {
              await tester.runAsync(other.close);
              debugPrint('Concurrent player closed');
            }
          }
          debugPrint('Pause/seek/subtitles: $sample');
          await tester.runAsync(backend.pause);
          await tester.runAsync(() => backend.seek(const Duration(seconds: 1)));
          final sub = File(
            '${Directory.systemTemp.path}/opx-production-hdr.srt',
          );
          await sub.writeAsString(
            '1\n00:00:00,000 --> 00:00:04,000\nHDR subtitle test\n',
          );
          await tester.runAsync(() => backend.addExternalSubtitle(sub.uri));
          if (backend.value.videoOutput.edrReady) {
            expect(await tester.runAsync(backend.getSubtitleTracks), isNotEmpty);
          }
          await tester.runAsync(backend.play);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(backend.close);
          debugPrint('Native player closed: $sample');
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: !Platform.isMacOS || fixtures.isEmpty,
  );
}
