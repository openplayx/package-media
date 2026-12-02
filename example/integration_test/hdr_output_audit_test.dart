import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Runtime observations, not a certification of HDR light output.
/// OPX_HDR_SAMPLES is a JSON list containing id/path; OPX_HDR_REPORT is the
/// output directory. Missing mpv properties are recorded as unavailable.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const samplesPath = String.fromEnvironment('OPX_HDR_SAMPLES');
  const reportPath = String.fromEnvironment('OPX_HDR_REPORT');
  if (samplesPath.isEmpty || reportPath.isEmpty) {
    test(
      'HDR audit requires explicit sample and report paths',
      () {},
      skip: true,
    );
    return;
  }
  final samples = (jsonDecode(File(samplesPath).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final report = Directory(reportPath)..createSync(recursive: true);
  for (final sample in samples) {
    testWidgets('HDR pipeline observation: ${sample['id']}', (tester) async {
      final backend = RoutedPlayerBackend(
        createMpv: () => MpvBackend(
          mpvOptions: {
            'mute': 'yes',
            'log-file': '${report.path}/${sample['id']}-mpv.log',
            'msg-level': 'all=warn,vo=debug',
          },
        ),
      );
      final observation = <String, dynamic>{
        'id': sample['id'],
        'path': sample['path'],
        'scope': 'playback and mpv properties; physical HDR output unmeasured',
      };
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: PlayerVideoView(backend: backend),
          ),
        );
        await tester.runAsync(
          () => backend.open(Uri.file(sample['path'] as String)),
        );
        final watch = Stopwatch()..start();
        while (backend.value.position < const Duration(milliseconds: 500) &&
            watch.elapsed < const Duration(seconds: 20)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
        observation['engine'] = backend.engine?.name;
        observation['fellBack'] = backend.fellBack;
        observation['position_ms'] = backend.value.position.inMilliseconds;
        observation['playback_advanced'] =
            backend.value.position >= const Duration(milliseconds: 500);
        final engine = backend.inner;
        final properties = <String, dynamic>{};
        observation['properties'] = properties;
        if (engine is MpvBackend) {
          for (final name in [
            'mpv-version',
            'current-vo',
            'hwdec-current',
            'video-params',
            'video-out-params',
            'video-target-params',
            'target-colorspace-hint',
            'target-prim',
            'target-trc',
            'target-peak',
            'tone-mapping',
            'hdr-compute-peak',
            'vo-passes',
          ]) {
            try {
              final value = await engine.getProperty(name);
              try {
                properties[name] = jsonDecode(value);
              } catch (_) {
                properties[name] = value;
              }
            } catch (error) {
              properties[name] = {'unavailable': error.toString()};
            }
          }
        }
        expect(
          observation['playback_advanced'],
          isTrue,
          reason: 'This assertion checks playback, not HDR output.',
        );
      } finally {
        File('${report.path}/${sample['id']}-runtime.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(observation),
        );
        debugPrint('HDR_AUDIT ${jsonEncode(observation)}');
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        backend.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}
