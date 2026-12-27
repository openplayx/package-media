import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  const sampleDirectory = String.fromEnvironment('OPX_ANDROID_DOVI_SAMPLES');
  testWidgets(
    'Android plays 4K60 Dolby Vision profile 5 with MediaCodec and RPU mapping',
    (tester) async {
      final scratch = await Directory.systemTemp.createTemp('dovi-profile5-');
      final mpvLog = File('${scratch.path}/mpv.log');
      final backend = MpvBackend(
        mpvOptions: {'mute': 'yes', 'log-file': mpvLog.path},
      );

      Future<void> waitFor(
        Future<bool> Function() predicate,
        String reason,
      ) async {
        final watch = Stopwatch()..start();
        while (watch.elapsed < const Duration(seconds: 15)) {
          if (await predicate()) return;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail(reason);
      }

      Future<void> open(String name) async {
        final source = Uri.parse('$sampleDirectory/$name');
        if (!source.hasScheme) {
          await backend.open(Uri.file(source.path));
          return;
        }

        // Play a local file even when samples are staged through adb reverse.
        final client = HttpClient();
        final file = File('${scratch.path}/$name');
        try {
          final response = await (await client.getUrl(source)).close();
          expect(response.statusCode, HttpStatus.ok);
          await response.pipe(file.openWrite());
        } finally {
          client.close();
        }
        await backend.open(file.uri);
      }

      Future<void> checkProfile5() async {
        expect(await backend.getProperty('current-vo'), 'gpu-next');
        expect(await backend.getProperty('hwdec-current'), 'mediacodec');
        final params = jsonDecode(
          await backend.getProperty('video-params'),
        ) as Map<String, dynamic>;
        expect(params['colormatrix'], 'dolbyvision');
        expect(params['w'], 3840);
        expect(params['h'], 2160);
      }

      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: PlayerVideoView(backend: backend),
          ),
        );
        await tester.runAsync(() async {
          await open('Test_Jellyfin_4K_DV_P5.mp4');
          await waitFor(
            () async => backend.value.position.inSeconds >= 2,
            'Profile 5 did not start playing',
          );
          await checkProfile5();
          final initial = (await backend.getStats())!.lostPictures;
          await waitFor(
            () async => backend.value.position.inSeconds >= 10,
            'Profile 5 did not reach ten seconds',
          );
          final dropped = (await backend.getStats())!.lostPictures - initial;
          // Allow an occasional scheduling miss over about 480 frames.
          expect(dropped, lessThanOrEqualTo(6));
          print('Profile 5 drops over 8 seconds: $dropped');

          await backend.pause();
          await backend.seek(const Duration(seconds: 17));
          await waitFor(
            () async =>
                (backend.value.position.inMilliseconds - 17000).abs() <= 50 &&
                await backend.getProperty('seeking') == 'no',
            'Profile 5 did not complete a paused seek',
          );
          await checkProfile5();
          await backend.setSpeed(1.25);
          await backend.play();
          await waitFor(
            () async => backend.value.position.inSeconds >= 19,
            'Profile 5 did not resume after a seek and speed change',
          );
          await checkProfile5();
          await backend.setSpeed(1);

          for (final file in [
            'Test_Jellyfin_4K_DV_P8.1.mp4',
            'Test_Jellyfin_4K_DV_P8.4.mp4',
            'Test_Jellyfin_4K_HEVC_HDR10_40M.mp4',
            'sdr.mp4',
          ]) {
            await open(file);
            await waitFor(
              () async =>
                  backend.value.position >= const Duration(milliseconds: 500),
              '$file did not start playing',
            );
            expect(
              await backend.getProperty('current-vo'),
              'gpu',
              reason: file,
            );
            expect(
              await backend.getProperty('hwdec-current'),
              'mediacodec',
              reason: file,
            );
          }
          final log = await mpvLog.readAsString();
          expect(
            log,
            isNot(contains('Mapping hardware decoded surface failed')),
          );
          expect(
            log,
            isNot(contains('No Dolby Vision metadata for MediaCodec')),
          );
        });
      } catch (_) {
        if (await mpvLog.exists()) {
          final lines = await mpvLog.readAsLines();
          print(
            lines.skip(lines.length > 100 ? lines.length - 100 : 0).join('\n'),
          );
        }
        rethrow;
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        backend.dispose();
      }
    },
    skip: !Platform.isAndroid || sampleDirectory.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
