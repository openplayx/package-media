// Test-only native host, also used on tvOS where integration_test is absent.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:openplayx_media/openplayx_media.dart';

void emitOrientation(String marker, Map<String, dynamic> data) {
  // Short base64 records survive flutter-tvos's quoted native log forwarding.
  // ignore: avoid_print
  print('$marker ${base64Encode(utf8.encode(jsonEncode(data)))}');
}

Future<void> runOrientationProbe(
  ValueNotifier<PlayerBackend?> host,
  Future<void> Function() settle,
) async {
  const encoded = String.fromEnvironment('OPX_ORIENTATION_CASES_B64');
  const engines = String.fromEnvironment(
    'OPX_ORIENTATION_ENGINES',
    defaultValue: 'auto,vlc',
  );
  const only = String.fromEnvironment('OPX_ORIENTATION_ONLY');
  const hold = int.fromEnvironment(
    'OPX_ORIENTATION_HOLD_MS',
    defaultValue: 4000,
  );
  final cases = (jsonDecode(utf8.decode(base64Decode(encoded))) as List)
      .cast<Map<String, dynamic>>();
  var failures = 0;
  for (final engine in engines.split(',')) {
    for (final sample in cases.where(
      (s) => only.isEmpty || only.split(',').contains(s['id']),
    )) {
      final backend = switch (engine) {
        'auto' => RoutedPlayerBackend(),
        'mpv-texture' => MpvBackend(mpvOptions: {'ao': 'null'}),
        'vlc' => LibVlcBackend(),
        _ => throw ArgumentError('Unknown orientation engine $engine'),
      };
      final record = <String, dynamic>{...sample}..remove('bytes');
      record.addAll({
        'engine': engine,
        'pid': pid,
        'platform': Platform.operatingSystem,
      });
      try {
        final media = File(
          '${Directory.systemTemp.path}/orientation-${sample['file']}',
        );
        media.writeAsBytesSync(base64Decode(sample['bytes'] as String));
        host.value = backend;
        await settle();
        await backend.open(media.uri);
        final watch = Stopwatch()..start();
        while (backend.value.position.inMilliseconds < 1500 &&
            watch.elapsed.inSeconds < 20) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await settle();
          if (backend.value.status == PlaybackStatus.error) break;
        }
        if (backend.value.position.inMilliseconds < 1500) {
          throw StateError('Playback did not advance: ${backend.value.status}');
        }
        await backend.pause();
        for (final phase in ['paused', 'after-seek']) {
          if (phase == 'after-seek') {
            await backend.seek(const Duration(milliseconds: 1200));
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
          await settle();
          final size = backend.value.videoSize;
          if (size == null) {
            throw StateError('Missing decoded video dimensions');
          }
          emitOrientation('ORIENTATION_CAPTURE_READY', {
            ...record,
            'phase': phase,
            'usedEngine': backend is RoutedPlayerBackend
                ? backend.engine?.name
                : engine,
            'renderer': backend.value.videoOutput.renderer,
            'source': backend.value.videoOutput.source,
            'videoSize': [size.width, size.height],
            'positionMs': backend.value.position.inMilliseconds,
          });
          await Future<void>.delayed(const Duration(milliseconds: hold));
        }
      } catch (error) {
        failures++;
        emitOrientation('ORIENTATION_CASE_ERROR', {
          ...record,
          'error': '$error',
        });
      } finally {
        host.value = null;
        await settle();
        await backend.close();
        backend.dispose();
      }
    }
  }
  emitOrientation('ORIENTATION_DONE', {'failures': failures});
  if (failures != 0) {
    throw StateError('$failures orientation playback cases failed');
  }
}

Widget orientationHost(ValueNotifier<PlayerBackend?> host) => Directionality(
  textDirection: TextDirection.ltr,
  child: ColoredBox(
    color: const Color(0xFF000000),
    child: ValueListenableBuilder<PlayerBackend?>(
      valueListenable: host,
      builder: (_, backend, _) => backend == null
          ? const SizedBox.expand()
          : SizedBox.expand(child: PlayerVideoView(backend: backend)),
    ),
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final host = ValueNotifier<PlayerBackend?>(null);
  runApp(orientationHost(host));
  try {
    await runOrientationProbe(host, () => WidgetsBinding.instance.endOfFrame);
    exit(0);
  } catch (_) {
    exit(1);
  }
}
