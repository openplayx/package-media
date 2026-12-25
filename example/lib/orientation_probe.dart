// Test-only native host, also used on tvOS where integration_test is absent.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:openplayx_media/openplayx_media.dart';

final orientationBoundary = GlobalKey();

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
  const captureMode = String.fromEnvironment(
    'OPX_ORIENTATION_CAPTURE',
    defaultValue: 'layer',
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
        // A libmpv without Wayland and Vulkan cannot open this output.
        'no-output' => RoutedPlayerBackend(
          createMpv: () => MpvBackend(nativeDesktopWindow: true),
        ),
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
        if (engine == 'no-output' &&
            !(backend as RoutedPlayerBackend).fellBack) {
          throw StateError('Kept an engine without a video output');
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
          final renderer = backend.value.videoOutput.renderer;
          final active = backend is RoutedPlayerBackend
              ? backend.inner
              : backend;
          final nativeSurface =
              (active is LibVlcBackend &&
                  !(Platform.isLinux || Platform.isWindows)) ||
              (active is MpvBackend && active.nativeDesktopWindow) ||
              [
                'Metal EDR',
                'AVFoundation',
                'Cocoa EDR',
                'SurfaceView',
              ].any(renderer.contains);
          String? layerPath;
          if (captureMode == 'layer' && !nativeSurface) {
            final boundary =
                orientationBoundary.currentContext?.findRenderObject()
                    as RenderRepaintBoundary?;
            if (boundary == null) throw StateError('Flutter layer unavailable');
            // RenderRepaintBoundary delegates to OffsetLayer.toImage without
            // capturing window chrome, system overlays or other apps.
            final image = await boundary.toImage();
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data == null) {
                throw StateError('Flutter layer capture failed');
              }
              layerPath =
                  '${Directory.systemTemp.path}/$engine-${sample['id']}-$phase.png';
              File(layerPath).writeAsBytesSync(data.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          }
          emitOrientation('ORIENTATION_CAPTURE_READY', {
            ...record,
            'phase': phase,
            'usedEngine': backend is RoutedPlayerBackend
                ? backend.engine?.name
                : engine,
            'renderer': backend.value.videoOutput.renderer,
            'source': backend.value.videoOutput.source,
            'captureMode': captureMode,
            'nativeSurface': nativeSurface,
            'layerPath': layerPath,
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
        try {
          await settle();
          await backend.close().timeout(const Duration(seconds: 20));
        } catch (error) {
          failures++;
          emitOrientation('ORIENTATION_CASE_ERROR', {
            ...record,
            'error': 'Player cleanup failed: $error',
          });
        } finally {
          backend.dispose();
        }
      }
    }
  }
  emitOrientation('ORIENTATION_DONE', {'failures': failures});
  if (failures != 0) {
    throw StateError('$failures orientation playback cases failed');
  }
}

Widget orientationHost(ValueNotifier<PlayerBackend?> host) => RepaintBoundary(
  key: orientationBoundary,
  child: Directionality(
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
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final host = ValueNotifier<PlayerBackend?>(null);
  runApp(orientationHost(host));
  try {
    await runOrientationProbe(host, () {
      final binding = WidgetsBinding.instance;
      binding.ensureVisualUpdate();
      return binding.endOfFrame.timeout(const Duration(seconds: 10));
    });
    exit(0);
  } catch (_) {
    exit(1);
  }
}
