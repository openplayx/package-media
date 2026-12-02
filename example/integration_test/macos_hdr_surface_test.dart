import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Native Cocoa output proof of concept; not an optical HDR certification.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const reportPath = String.fromEnvironment('OPX_HDR_REPORT');
  const samplesPath = String.fromEnvironment('OPX_HDR_SAMPLES');
  if (!Platform.isMacOS || reportPath.isEmpty || samplesPath.isEmpty) {
    test(
      'Native HDR prototype requires macOS and explicit paths',
      () {},
      skip: true,
    );
    return;
  }
  final report = Directory(reportPath)..createSync(recursive: true);
  final samples = (jsonDecode(File(samplesPath).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  for (final sample in samples) {
    testWidgets('Native Cocoa HDR surface: ${sample['id']}', (tester) async {
      final surface = await tester.runAsync(ExperimentalMacOSHdrSurface.create);
      final initial = await surface!.status();
      final headroom = (initial['headroom'] as num).toDouble();
      final backend = MpvBackend(
        experimentalMacOSSurface: surface,
        experimentalMacOSRenderer: 'gpu-next',
        mpvOptions: {
          'mute': 'yes',
          'cocoa-cb-output-csp': 'bt.2100-pq',
          'target-prim': 'bt.2020',
          'target-trc': 'pq',
          // Adapt to current screen capability; do not pretend this SDR
          // test display can physically output a fixed 1000-nit peak.
          'target-peak': '${(203 * headroom).round()}',
          'tone-mapping': 'st2094-40',
          'hdr-compute-peak': 'no',
          'log-file': '${report.path}/${sample['id']}-native-mpv.log',
          'msg-level': 'all=v',
        },
      );
      final result = <String, dynamic>{
        'id': sample['id'],
        'physical_luminance': 'unmeasured',
        'initial_screen': initial,
      };
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: PlayerVideoView(backend: backend),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => backend.open(Uri.file(sample['path'] as String)),
        );
        final watch = Stopwatch()..start();
        while (backend.value.position.inMilliseconds < 500 &&
            watch.elapsed.inSeconds < 20) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await tester.pump();
        }
        expect(
          backend.value.position.inMilliseconds,
          greaterThanOrEqualTo(500),
        );
        final status = await surface.status();
        result['surface'] = status;
        result['position_ms'] = backend.value.position.inMilliseconds;
        final properties = <String, dynamic>{};
        for (final name in [
          'current-vo',
          'hwdec-current',
          'video-params',
          'cocoa-cb-renderer',
          'cocoa-cb-10bit-context',
          'cocoa-cb-output-csp',
          'target-prim',
          'target-trc',
          'target-peak',
          'tone-mapping',
        ]) {
          final value = await backend.getProperty(name);
          try {
            properties[name] = jsonDecode(value);
          } catch (_) {
            properties[name] = value;
          }
        }
        result['properties'] = properties;
        final layers = (status['layers'] as List).cast<Map>();
        expect(status['attachedToWindow'], isTrue);
        expect(status['nativeSubviews'] as int, greaterThan(0));
        expect(
          layers.any((l) => l['halfFloat'] == true),
          isTrue,
          reason: 'Native display layer must preserve half-float precision',
        );
        expect(
          layers.any((l) => l['wantsEDR'] == true),
          isTrue,
          reason: 'Native display layer must request EDR',
        );
        expect(properties['current-vo'], 'libmpv');
        expect(properties['cocoa-cb-renderer'], 'gpu-next');
        expect(properties['target-peak'], (203 * headroom).round());
        result['surface_checks_passed'] = true;
      } finally {
        File(
          '${report.path}/${sample['id']}-native.json',
        ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        backend.dispose();
        // Let mpv release its NSView reference before the next host is made.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}
