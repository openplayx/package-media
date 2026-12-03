import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Component diagnostics on the system audio output. This does not certify
/// receiver recognition, audible speaker signals or the installed product app.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const input = String.fromEnvironment('OPX_AUDIO_SAMPLES');
  const output = String.fromEnvironment('OPX_AUDIO_REPORT');
  testWidgets('explicit system audio component audit', (tester) async {
    expect(input, isNotEmpty, reason: 'Explicit fixture manifest required');
    expect(output, isNotEmpty, reason: 'Explicit report directory required');
    final samples = (jsonDecode(File(input).readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();
    expect(samples, isNotEmpty);
    final report = Directory(output)..createSync(recursive: true);
    await tester.pumpWidget(const SizedBox());
    final observations = <Map<String, dynamic>>[];
    for (final sample in samples) {
      final backend = MpvBackend();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PlayerVideoView(backend: backend),
        ),
      );
      final row = <String, dynamic>{
        'id': sample['id'],
        'scope':
            'MpvBackend component host; default system audio; '
            'not product router or receiver certification',
        'os': Platform.operatingSystemVersion,
        'properties': <String, dynamic>{},
        'expected_error': sample['expected_error'] == true,
      };
      try {
        await _withFrames(tester, () async {
          debugPrint('AUDIO_STAGE ${sample['id']} configuring');
          // Short FATE packets need repetition for output parameter inspection.
          await backend.setProperty('loop-file', 'inf');
          debugPrint('AUDIO_STAGE ${sample['id']} opening');
          await backend.open(Uri.file(sample['path'] as String));
          await Future<void>.delayed(const Duration(seconds: 3));
          row['position_ms'] = backend.value.position.inMilliseconds;
          row['status'] = backend.value.status.name;
          for (final name in [
            'mpv-version',
            'ffmpeg-version',
            'audio-codec-name',
            'audio-params',
            'audio-out-params',
            'current-ao',
            'audio-device',
            'audio-device-list',
            'audio-spdif',
            'audio-channels',
            'audio-delay',
            'avsync',
            'time-pos',
            'audio-pts',
            'duration',
            'track-list',
          ]) {
            try {
              final value = await backend.getProperty(name);
              dynamic decoded;
              try {
                decoded = jsonDecode(value);
              } catch (_) {
                decoded = value;
              }
              (row['properties'] as Map<String, dynamic>)[name] = decoded;
            } catch (error) {
              (row['properties'] as Map<String, dynamic>)[name] = {
                'unavailable': error.toString(),
              };
            }
          }
          final tracks = await backend.getAudioTracks();
          row['audio_track_count'] = tracks.length;
          if (tracks.length > 1) {
            await backend.setAudioTrack(tracks[1].id);
            await Future<void>.delayed(const Duration(milliseconds: 400));
            row['selected_second_track'] = await backend.getProperty('aid');
            await backend.setAudioTrack(tracks[0].id);
            await Future<void>.delayed(const Duration(milliseconds: 400));
            row['restored_first_track'] = await backend.getProperty('aid');
          } else {
            row['track_switch'] = 'not_run: single audio track';
          }
        });
      } catch (error) {
        row['error'] = error.toString();
      } finally {
        await tester.pumpWidget(const SizedBox());
        try {
          await tester.runAsync(backend.close).timeout(const Duration(seconds: 5));
        } catch (error) {
          row['close_error'] = error.toString();
        }
        backend.dispose();
        observations.add(row);
        File('${report.path}/runtime.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(observations),
        );
        debugPrint('AUDIO_AUDIT ${jsonEncode(row)}');
      }
    }
    expect(observations.length, samples.length);
    for (final row in observations) {
      if (row['expected_error'] == true) {
        expect(row['status'] == 'error' || row.containsKey('error'), isTrue);
        expect(row['position_ms'] ?? 0, 0);
      } else {
        expect(row.containsKey('error'), isFalse, reason: row.toString());
        // The audit checks PCM negotiation for raw looping vectors. Some
        // report zero playback time; retain it as an unresolved observation.
        // Only the timestamped Matroska control asserts clock progression.
        final properties = row['properties'] as Map<String, dynamic>;
        expect(properties['audio-codec-name'], isNotEmpty);
        expect(properties['audio-params'], isA<Map>());
        expect(properties['audio-out-params'], isA<Map>());
        if (row['id'] == 'channel-control') {
          expect(row['position_ms'], greaterThan(0), reason: row.toString());
          expect(row['audio_track_count'], 2);
          expect(row['selected_second_track'], '2');
          expect(row['restored_first_track'], '1');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<void> _withFrames(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  var done = false;
  Object? failure;
  action().then((_) => done = true, onError: (Object error) {
    failure = error;
    done = true;
  });
  final watch = Stopwatch()..start();
  while (!done && watch.elapsed < const Duration(seconds: 30)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (!done) throw StateError('Audio operation timed out');
  if (failure != null) throw failure!;
}
