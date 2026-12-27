import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:openplayx_playback/playback.dart' show PlayerSmoothMotion;

/// mpv's `interpolate` filter (native/interpolation).
abstract final class SmoothMotion {
  static const label = 'openplayx-smooth';
  static Future<String?>? _library;

  /// The engine next to the app, if it is there and this GPU can run it.
  static Future<String?> library() => _library ??= _find();

  static Future<String?> _find() async {
    if (Abi.current() != Abi.linuxX64) return null;
    final app = File(Platform.resolvedExecutable).parent.path;
    // Flutter's bundle, and the AppImage's usr/bin and usr/lib.
    for (final folder in ['$app/lib', '$app/../lib']) {
      final path = '$folder/libopx_interp.so';
      if (!File(path).existsSync()) continue;
      try {
        return await Isolate.run(() => _available(path)) ? path : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static bool _available(String path) =>
      DynamicLibrary.open(path)
          .lookupFunction<Int32 Function(), int Function()>(
            'opx_interp_available',
          )() ==
      1;

  static String filter(String library, String model) =>
      '@$label:interpolate=lib=${_quote(library)}:weights=${_quote(model)}';

  /// mpv's `%length%text`, with the length in bytes.
  static String _quote(String text) => '%${utf8.encode(text).length}%$text';

  /// From the filter's metadata, or null while there is none.
  static PlayerSmoothMotion? status(String metadata) {
    final Object? data;
    try {
      data = jsonDecode(metadata);
    } on FormatException {
      return null;
    }
    return switch (data) {
      {'state': 'waiting' || 'loading'} => PlayerSmoothMotion.starting,
      {'state': 'active'} => PlayerSmoothMotion.active,
      {'state': 'not-needed'} => PlayerSmoothMotion.notNeeded,
      {'state': 'disabled'} => PlayerSmoothMotion.paused,
      {'state': 'unsupported' || 'too-large'} => PlayerSmoothMotion.unsupported,
      {'state': 'too-slow'} => PlayerSmoothMotion.tooSlow,
      {'state': 'failed'} => PlayerSmoothMotion.failed,
      _ => null,
    };
  }
}
