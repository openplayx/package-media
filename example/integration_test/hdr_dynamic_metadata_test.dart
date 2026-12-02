import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Compare rendered frames with HDR10+ metadata retained or removed by mpv's
/// format filter. This measures software output, not physical display light.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const samplesPath = String.fromEnvironment('OPX_HDR_SAMPLES');
  const reportPath = String.fromEnvironment('OPX_HDR_REPORT');
  if (samplesPath.isEmpty || reportPath.isEmpty) {
    test('HDR comparison requires explicit paths', () {}, skip: true);
    return;
  }
  final samples = (jsonDecode(File(samplesPath).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final report = Directory(reportPath)..createSync(recursive: true);
  for (final sample in samples) {
    testWidgets('Rendered HDR comparison: ${sample['id']}', (tester) async {
      final drop = sample['drop_dynamic'] == true;
      final backend = RoutedPlayerBackend(
        createMpv: () => MpvBackend(
          experimentalMacOSRenderer: sample['renderer'] as String?,
          mpvOptions: {
            if (sample['tone_mapping'] != null)
              'tone-mapping': sample['tone_mapping'] as String,
            if (sample['renderer'] == 'gpu-next') 'hdr-compute-peak': 'no',
            'mute': 'yes',
            // Read from the file for deterministic seeks; the cached WebM
            // range can omit the first VP9 reference frame on this host.
            'demuxer-seekable-cache': 'no',
            'hr-seek-demuxer-offset': '10',
            'vf':
                '${sample['frame_checksums'] == true ? 'lavfi=[showinfo],' : ''}'
                'format=hdr10plus=${drop ? 'no' : 'yes'}',
            'log-file': '${report.path}/${sample['id']}-mpv.log',
            'msg-level': sample['frame_checksums'] == true
                ? 'all=v'
                : 'all=warn,vo=debug',
          },
        ),
      );
      final key = GlobalKey();
      final captures = <Map<String, dynamic>>[];
      final result = <String, dynamic>{
        'id': sample['id'],
        'captures': captures,
      };
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
      }

      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 320,
                  height: 180,
                  child: PlayerVideoView(backend: backend),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => backend.open(Uri.file(sample['path'] as String)),
        );
        final watch = Stopwatch()..start();
        while (backend.value.position.inMilliseconds < 300 &&
            watch.elapsed.inSeconds < 20) {
          await settle();
        }
        expect(
          backend.value.position.inMilliseconds,
          greaterThanOrEqualTo(300),
        );
        expect(backend.inner, isA<MpvBackend>());
        final engine = backend.inner as MpvBackend;
        if (sample['hwdec'] != null) {
          await engine.setProperty('hwdec', sample['hwdec'] as String);
          await settle();
        }
        if (sample['software_decode'] == true) {
          // Isolate rendering from VP9 decode/seek failures observed on this
          // host. Keep the same renderer in both comparison arms.
          await engine.setProperty('hwdec', 'no');
          await settle();
        }
        await tester.runAsync(backend.pause);
        result['filter'] = await engine.getProperty('vf');
        result['engine'] = backend.engine?.name;
        result['software_decode_requested'] = sample['software_decode'] == true;
        // Let the native render thread consume a frame after each seek.
        // At 0.01x, this settling period is shorter than one source frame.
        await backend.setSpeed(0.01);
        for (final time in sample['times_ms'] as List) {
          final ms = time as int;
          await tester.runAsync(backend.play);
          await tester.runAsync(() => backend.seek(Duration(milliseconds: ms)));
          await settle();
          final readyWatch = Stopwatch()..start();
          while (await engine.getProperty('seeking') == 'yes' &&
              readyWatch.elapsed.inSeconds < 15) {
            await settle();
          }
          expect(await engine.getProperty('seeking'), 'no');
          await settle();
          await tester.runAsync(backend.pause);
          await settle();
          var pts = double.tryParse(await engine.getProperty('time-pos'));
          final seekWatch = Stopwatch()..start();
          while ((pts == null || (pts * 1000 - ms).abs() > 60) &&
              seekWatch.elapsed.inSeconds < 10) {
            await settle();
            pts = double.tryParse(await engine.getProperty('time-pos'));
          }
          expect(pts, isNotNull);
          expect((pts! * 1000 - ms).abs(), lessThanOrEqualTo(60));
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          // External textures can advance independently of this display list.
          // Repaint before taking the offscreen Flutter layer snapshot.
          boundary.markNeedsPaint();
          await tester.pump();
          // This is a renderer snapshot, not necessarily raw pixels: gpu-next
          // can tone-map even screenshot-raw/video. For source identity use
          // showinfo frame checksums logged BEFORE stripping HDR metadata.
          final source = await tester.runAsync(() => backend.takeSnapshot());
          File('${report.path}/${sample['id']}-$ms-source.png')
              .writeAsBytesSync(source!);
          final png = (await tester.runAsync(() async {
            final frame = await boundary.toImage(pixelRatio: 1);
            try {
              final bytes = (await frame.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              return bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              );
            } finally {
              frame.dispose();
            }
          }))!;
          final name = '${sample['id']}-$ms.png';
          File('${report.path}/$name').writeAsBytesSync(png);
          final decoded = img.decodePng(png)!;
          var min = 0x7fffffff, max = 0;
          for (final pixel in decoded) {
            final value = pixel.r.toInt();
            if (value < min) min = value;
            if (value > max) max = value;
          }
          if (sample['allow_uniform'] != true) {
            expect(
              max - min,
              greaterThan(10),
              reason: 'Reject empty texture captures',
            );
          }
          captures.add({
            'requested_ms': ms,
            'time_pos': pts,
            'png': name,
            'red_min': min,
            'red_max': max,
            'hwdec_current': await engine.getProperty('hwdec-current'),
            'video_params': jsonDecode(
              await engine.getProperty('video-params'),
            ),
            'video_out_params': jsonDecode(
              await engine.getProperty('video-out-params'),
            ),
          });
        }
        result['capture_checks_passed'] = true;
      } finally {
        File(
          '${report.path}/${sample['id']}-runtime.json',
        ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        backend.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
