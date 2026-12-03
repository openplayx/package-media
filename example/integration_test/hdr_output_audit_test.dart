import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Runtime observations, not a certification of HDR light output.
/// OPX_HDR_SAMPLES is a JSON list containing id/path; Android can pass the list
/// as OPX_HDR_SAMPLES_B64. OPX_HDR_REPORT is the device-local output directory.
/// Missing mpv properties are recorded as unavailable.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const samplesPath = String.fromEnvironment('OPX_HDR_SAMPLES');
  const samplesBase64 = String.fromEnvironment('OPX_HDR_SAMPLES_B64');
  const reportPath = String.fromEnvironment('OPX_HDR_REPORT');
  if ((samplesPath.isEmpty && samplesBase64.isEmpty) || reportPath.isEmpty) {
    test(
      'HDR audit requires explicit sample and report paths',
      () {},
      skip: true,
    );
    return;
  }
  final samples = (jsonDecode(
            samplesBase64.isEmpty
                ? File(samplesPath).readAsStringSync()
                : utf8.decode(base64Decode(samplesBase64)),
          ) as List)
      .cast<Map<String, dynamic>>();
  final report = Directory(reportPath)..createSync(recursive: true);
  for (final sample in samples) {
    testWidgets('HDR pipeline observation: ${sample['id']}', (tester) async {
      // Audit the shipping router, including macOS's native EDR backend.
      final backend = RoutedPlayerBackend();
      final observation = <String, dynamic>{
        'id': sample['id'],
        'path': sample['path'],
        'scope': 'default router observations; physical HDR output unmeasured',
        'os': Platform.operatingSystemVersion,
      };
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: PlayerVideoView(backend: backend),
          ),
        );
        await tester.runAsync(
          () {
            final path = sample['path'] as String;
            final uri = Uri.parse(path);
            return backend.open(uri.hasScheme ? uri : Uri.file(path));
          },
        );
        final watch = Stopwatch()..start();
        while ((backend.value.position < const Duration(milliseconds: 500) ||
                (Platform.isMacOS &&
                    backend.value.videoOutput.source == 'unknown')) &&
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
        final output = backend.value.videoOutput;
        observation['video_output'] = {
          'source': output.source,
          'hdr_reported': output.hdr,
          'renderer': output.renderer,
          'headroom': output.headroom,
          'edr_ready': output.edrReady,
          'dynamic_metadata': output.dynamicMetadata,
          'fallback_reason': output.fallbackReason,
        };
        final engine = backend.inner;
        debugPrint('HDR_CAPTURE ${sample['id']}');
        // Host-side adb captures SurfaceFlinger/display state while this exact
        // sample is visible. This does not change renderer or audio settings.
        final captureWatch = Stopwatch()..start();
        final captureSeconds = sample['capture_seconds'] as int? ?? 0;
        while (captureWatch.elapsed.inSeconds < captureSeconds) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
        observation['observation_ms'] = captureWatch.elapsedMilliseconds;
        observation['end_position_ms'] = backend.value.position.inMilliseconds;
        try {
          final bytes = await tester.runAsync(backend.takeSnapshot);
          if (bytes != null) {
            final name = '${sample['id']}-renderer.png';
            File('${report.path}/$name').writeAsBytesSync(bytes);
            observation['renderer_snapshot'] = name;
          }
        } catch (error) {
          observation['snapshot_error'] = error.toString();
        }
        final properties = <String, dynamic>{};
        observation['properties'] = properties;
        observation['property_scope'] = engine is MpvBackend
            ? 'low-level mpv properties'
            : 'unavailable through this backend; see video_output';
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
            'video-codec',
            'video-dec-params',
            'estimated-vf-fps',
            'frame-drop-count',
            'decoder-frame-drop-count',
            'display-fps',
            'avsync',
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
        await tester.runAsync(backend.close);
        backend.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}
