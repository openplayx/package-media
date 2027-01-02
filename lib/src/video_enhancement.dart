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

/// [paths] as mpv's `glsl-shaders`: Windows paths contain a colon themselves.
String shaderList(List<String> paths, {bool? windows}) =>
    paths.join(windows ?? Platform.isWindows ? ';' : ':');

/// The way of decoding next to shaders, from mpv's [hwdec] without them, on
/// [operatingSystem]. Shaders cannot read the textures of zero-copy decoding:
/// rectangles on macOS, and RGB on Android, where mpv leaves them out without
/// a word.
String enhancementHwdec(String hwdec, String operatingSystem) {
  if (hwdec == 'no') return hwdec;
  if (operatingSystem == 'macos') return 'videotoolbox-copy';
  if (operatingSystem != 'android') return hwdec;
  final copies = hwdec.split(',').where((name) => name != 'mediacodec');
  return copies.isEmpty ? 'mediacodec-copy' : copies.join(',');
}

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

/// The resolution class of a video, by its shorter side: `1080p`, or `1080p60`
/// for one with about twice the pictures of a film. Videos of one class take
/// about the same work.
String? enhancementResolution(int? width, int? height, [double? fps]) {
  if (width == null || height == null || width <= 0 || height <= 0) return null;
  // Films are often cut at the top and bottom, so 1920x800 is 1080p as well.
  final long = width > height ? width : height;
  final short = width > height ? height : width;
  final lines = long * 9 / 16 > short ? long * 9 / 16 : short.toDouble();
  final rate = (fps ?? 0) > 32 ? 'p60' : 'p';
  for (final step in const [480, 720, 1080, 1440, 2160]) {
    if (lines <= step * 1.07) return '$step$rate';
  }
  return '4320$rate';
}

/// Whether the device keeps up with an enhancement. After [_seconds] seconds
/// in a row that each dropped pictures, the next lighter mode has to do, for
/// all videos of that resolution.
class EnhancementLoad {
  static const _seconds = 5, _drops = 3;

  /// Never changed in place: the engines share and compare it.
  Map<String, PlayerEnhancement> limits = const {};

  PlayerEnhancement? _mode;
  String? _resolution;
  int _last = 0, _bad = 0;

  /// For the next video; what was learned stays.
  void reset() {
    _mode = null;
    _bad = 0;
  }

  /// Another try for videos of [resolution].
  void forget(String? resolution) {
    reset();
    if (!limits.containsKey(resolution)) return;
    limits = Map.unmodifiable({...limits}..remove(resolution));
  }

  /// Once a second: mpv's count of dropped pictures while [mode] is on.
  void sample(
    PlayerEnhancement mode,
    String? resolution,
    int dropped, {
    required bool steady,
  }) {
    final comparable =
        mode == _mode && resolution == _resolution && dropped >= _last;
    final drops = dropped - _last;
    _mode = mode;
    _resolution = resolution;
    _last = dropped;
    if (resolution == null || !comparable || !steady || drops < _drops) {
      _bad = 0;
      return;
    }
    if (++_bad < _seconds) return;
    _bad = 0;
    limits = Map.unmodifiable({
      ...limits,
      resolution: mode == PlayerEnhancement.standard
          ? PlayerEnhancement.off
          : PlayerEnhancement.standard,
    });
  }

  PlayerEnhancement limit(PlayerEnhancement mode, String? resolution) =>
      switch (limits[resolution]) {
        null => mode,
        PlayerEnhancement.off => PlayerEnhancement.off,
        final limit => mode == PlayerEnhancement.off ? mode : limit,
      };
}
