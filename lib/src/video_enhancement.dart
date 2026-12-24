import 'dart:io';

import 'package:flutter/services.dart';
import 'package:openplayx_playback/playback.dart';

/// mpv options of [mode] on top of its defaults. Every mode that is on sets
/// the same ones.
Map<String, String> enhancementOptions(PlayerEnhancement mode) =>
    mode == PlayerEnhancement.off
    ? const {}
    : const {
        'scale': 'ewa_lanczossharp',
        'deband': 'yes',
        'deband-iterations': '1',
        // mpv's default adds grain that shows on a clean picture.
        'deband-grain': '16',
      };

List<String> enhancementShaderNames(PlayerEnhancement mode) => switch (mode) {
  PlayerEnhancement.off => const [],
  PlayerEnhancement.standard => const ['Sharpen.glsl'],
  PlayerEnhancement.movie => const ['FSR.glsl'],
  PlayerEnhancement.anime => const [
    'Anime4K_Restore_CNN_S.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
  ],
};

Future<Directory>? _directory;

/// The shader files of [mode]: mpv reads them from disk, not from the assets.
Future<List<String>> enhancementShaders(PlayerEnhancement mode) async {
  final names = enhancementShaderNames(mode);
  if (names.isEmpty) return const [];
  // One directory per run, so no version ever reads another one's files.
  final directory = await (_directory ??= Directory.systemTemp.createTemp(
    'openplayx-shaders-',
  ));
  return [
    for (final name in names) await _shader(File('${directory.path}/$name')),
  ];
}

Future<String> _shader(File file) async {
  if (!await file.exists()) {
    final name = file.uri.pathSegments.last;
    final text = await rootBundle.loadString(
      'packages/openplayx_media/assets/shaders/$name',
      cache: false,
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(text, flush: true);
  }
  return file.path;
}

/// Whether the device keeps up with an enhancement. After [_seconds] seconds
/// in a row that each dropped pictures, the next lighter mode has to do.
class EnhancementLoad {
  static const _seconds = 5, _drops = 3;

  PlayerEnhancement? _limit;
  PlayerEnhancement? _mode;
  int _last = 0, _bad = 0;

  void reset() {
    _limit = null;
    _mode = null;
    _bad = 0;
  }

  /// Once a second: mpv's count of dropped pictures while [mode] is on.
  void sample(PlayerEnhancement mode, int dropped, {required bool steady}) {
    final comparable = mode == _mode && dropped >= _last;
    final drops = dropped - _last;
    _mode = mode;
    _last = dropped;
    if (!comparable || !steady || drops < _drops) {
      _bad = 0;
      return;
    }
    if (++_bad < _seconds) return;
    _bad = 0;
    _limit = mode == PlayerEnhancement.standard
        ? PlayerEnhancement.off
        : PlayerEnhancement.standard;
  }

  PlayerEnhancement limit(PlayerEnhancement mode) => switch (_limit) {
    null => mode,
    PlayerEnhancement.off => PlayerEnhancement.off,
    final limit => mode == PlayerEnhancement.off ? mode : limit,
  };
}
