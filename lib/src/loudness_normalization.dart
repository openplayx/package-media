import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:media_kit/media_kit.dart';

typedef LoudnessTrack = ({Uri uri, int id, String layout});

class LoudnessMeasurement {
  const LoudnessMeasurement(this.integrated, this.truePeak);

  final double integrated;
  final double truePeak;

  static LoudnessMeasurement? fromAnalysisJson(String source) {
    try {
      final stats = jsonDecode(source);
      if (stats is! Map) return null;
      final loudness = double.tryParse('${stats['input_i']}');
      final peak = double.tryParse('${stats['input_tp']}');
      if (loudness == null ||
          peak == null ||
          !loudness.isFinite ||
          !peak.isFinite ||
          loudness <= -70) {
        return null;
      }
      return LoudnessMeasurement(loudness, peak);
    } on FormatException {
      return null;
    }
  }

  /// A fixed gain preserves scene dynamics. Leave headroom at the loudest peak.
  double get gain => math.min(12, math.min(-23 - integrated, -1.5 - truePeak));
}

abstract interface class LoudnessScan {
  Future<LoudnessMeasurement?> get result;
  Future<void> cancel();
}

/// A second, audio-only libmpv core decodes to a silent output at file speed.
class MpvLoudnessScan implements LoudnessScan {
  MpvLoudnessScan(LoudnessTrack track) {
    _timer = Timer(const Duration(minutes: 15), () => unawaited(cancel()));
    _starting = _start(track);
  }

  late final Future<void> _starting;
  late final Timer _timer;
  final _done = Completer<LoudnessMeasurement?>();
  Directory? _directory;
  Player? _player;
  StreamSubscription<PlayerLog>? _logs;
  Future<void>? _closing;

  @override
  Future<LoudnessMeasurement?> get result => _done.future;

  Future<void> _start(LoudnessTrack track) async {
    try {
      final directory = _directory = await Directory.systemTemp.createTemp(
        'opx-loudness-',
      );
      if (_done.isCompleted) return;
      final stats = File.fromUri(directory.uri.resolve('stats.json'));
      final graph =
          'aformat=channel_layouts=${track.layout},'
          'loudnorm=print_format=json:stats_file=${_escapeFilterPath(stats.path)}';
      final player = _player = Player(
        configuration: PlayerConfiguration(
          logLevel: MPVLogLevel.v,
          vo: 'null',
          nativeInitializationOptions: {
            'vid': 'no',
            'sid': 'no',
            'aid': '${track.id}',
            'ao-null-untimed': 'yes',
            'audio-display': 'no',
            'audio-channels': track.layout,
            'audio-spdif': '',
            'af': 'lavfi=graph=%${utf8.encode(graph).length}%$graph',
          },
        ),
      );
      _logs = player.stream.log.listen((message) {
        if (message.prefix == 'cplayer' &&
            message.text.startsWith('finished playback,')) {
          unawaited(
            _finish(
              message.text == 'finished playback, success (reason 0)'
                  ? stats
                  : null,
            ),
          );
        }
      });
      final native = player.platform as NativePlayer;
      // Override media_kit's post-initialization playback defaults.
      await native.setProperty('ao', 'null');
      await native.setProperty('keep-open', 'no');
      await native.setProperty('cache-on-disk', 'no');
      if (!_done.isCompleted) await player.open(Media(track.uri.toString()));
    } catch (_) {
      if (!_done.isCompleted) _done.complete(null);
    }
  }

  static String _escapeFilterPath(String path) {
    // FFmpeg unescapes the filter graph, then the filter argument.
    final argument = path.replaceAllMapped(
      RegExp(r"[:'\\]"),
      (m) => '\\${m[0]}',
    );
    return argument.replaceAllMapped(
      RegExp(r"['\[\];,\\]"),
      (m) => '\\${m[0]}',
    );
  }

  Future<void> _finish(File? stats) async {
    if (_done.isCompleted) return;
    LoudnessMeasurement? measurement;
    if (stats != null) {
      try {
        measurement = LoudnessMeasurement.fromAnalysisJson(
          await stats.readAsString(),
        );
      } on FileSystemException {
        // Filter unavailable, audio unavailable, or file could not be read.
      }
    }
    if (!_done.isCompleted) _done.complete(measurement);
  }

  @override
  Future<void> cancel() {
    _timer.cancel();
    if (!_done.isCompleted) _done.complete(null);
    return _closing ??= () async {
      await _starting;
      try {
        await _logs?.cancel();
        await _player?.dispose();
      } finally {
        final directory = _directory;
        if (directory != null) {
          try {
            await directory.delete(recursive: true);
          } on FileSystemException {
            // Temporary directory can be removed by the OS.
          }
        }
      }
    }().catchError((Object _) {});
  }
}

/// Owns gain and analysis for the currently selected playback track.
class LoudnessNormalization {
  LoudnessNormalization({
    required this._read,
    required this._apply,
    this._scan = MpvLoudnessScan.new,
  });

  /// Maximum remote (`http`/`https`) file size eligible for a background
  /// full-file loudness scan, to avoid double-downloading large streams over
  /// metered Relay or rate-limited cloud sources.
  static const maxRemoteScanBytes = 64 * 1024 * 1024;

  final Future<String> Function(String) _read;
  final Future<void> Function(double) _apply;
  final LoudnessScan Function(LoudnessTrack) _scan;
  static final _localCache =
      <(LoudnessTrack, int, DateTime), LoudnessMeasurement>{};
  final _mediaCache = <LoudnessTrack, LoudnessMeasurement>{};

  Uri? _uri;
  LoudnessTrack? _track;
  bool _enabled = false;
  bool _suspended = false;
  bool _disposed = false;
  double _gain = 0;
  int _revision = 0;
  LoudnessScan? _pending;
  Future<void> _operations = Future.value();

  bool get _active => _enabled && !_suspended;

  Future<void> _enqueue(Future<void> Function() op) {
    return _operations = _operations
        .then((_) => op())
        .catchError((Object _) {});
  }

  Future<void> setEnabled(bool enabled) {
    if (_enabled == enabled || _disposed) return Future.value();
    _enabled = enabled;
    return _active ? refresh() : _reset();
  }

  /// Temporarily suspends static gain and scanning (e.g. while real-time
  /// dynamic volume leveling is active on the track, to avoid double-gain
  /// clipping and redundant background decoding).
  Future<void> setSuspended(bool suspended) {
    if (_suspended == suspended || _disposed) return Future.value();
    _suspended = suspended;
    return _active ? refresh() : _reset();
  }

  Future<void> setMedia(Uri? uri) {
    _uri = uri;
    _mediaCache.clear();
    return _reset();
  }

  Future<void> _setGain(double gain) async {
    if (_gain == gain) return;
    await _apply(gain);
    _gain = gain;
  }

  Future<void> invalidateTrack() => _reset();

  Future<void> _reset() {
    _revision++;
    return _enqueue(_clearTrack);
  }

  Future<void> _clearTrack() async {
    final pending = _pending;
    _pending = null;
    _track = null;
    if (pending != null) unawaited(pending.cancel());
    await _setGain(0);
  }

  Future<void> refresh() {
    if (!_active || _disposed || _uri == null) return Future.value();
    final revision = _revision;
    return _enqueue(() async {
      final uri = _uri;
      if (revision != _revision || uri == null) return;
      final id = int.tryParse((await _read('aid')).trim());
      final layout = (await _read('audio-out-params/channels')).trim();
      final format = (await _read('audio-out-params/format')).trim();
      final duration = double.tryParse((await _read('duration')).trim());
      final seekable = (await _read('seekable')).trim() == 'yes';
      final fileSize = uri.scheme == 'file'
          ? null
          : int.tryParse((await _read('file-size')).trim());
      if (revision != _revision) return;
      final remoteAllowed =
          uri.scheme == 'file' ||
          (fileSize != null && fileSize > 0 && fileSize <= maxRemoteScanBytes);
      final eligible =
          id != null &&
          id > 0 &&
          duration != null &&
          duration.isFinite &&
          duration > 0 &&
          seekable &&
          remoteAllowed &&
          (layout == 'mono' || layout == 'stereo') &&
          format.isNotEmpty &&
          !format.startsWith('spdif');
      final track = eligible ? (uri: uri, id: id, layout: layout) : null;
      if (track == _track) return;
      await _clearTrack();
      if (track == null || revision != _revision) return;
      _track = track;

      (LoudnessTrack, int, DateTime)? cacheKey;
      if (uri.scheme == 'file') {
        final stat = await File.fromUri(uri).stat();
        if (stat.type != FileSystemEntityType.file) return;
        cacheKey = (track, stat.size, stat.modified);
      }
      if (revision != _revision) return;
      final cached =
          _mediaCache[track] ??
          (cacheKey == null ? null : _localCache[cacheKey]);
      if (cached != null) {
        await _setGain(cached.gain);
        return;
      }
      final pending = _pending = _scan(track);
      unawaited(_finishScan(pending, track, cacheKey, revision));
    });
  }

  Future<void> _finishScan(
    LoudnessScan pending,
    LoudnessTrack track,
    (LoudnessTrack, int, DateTime)? cacheKey,
    int revision,
  ) async {
    LoudnessMeasurement? measured;
    try {
      measured = await pending.result;
    } catch (_) {
      measured = null;
    } finally {
      unawaited(pending.cancel());
    }
    await _enqueue(() async {
      if (!identical(pending, _pending) || revision != _revision) return;
      _pending = null;
      if (measured == null) return;
      _mediaCache[track] = measured;
      if (cacheKey != null) {
        _localCache[cacheKey] = measured;
        if (_localCache.length > 64) _localCache.remove(_localCache.keys.first);
      }
      await _setGain(measured.gain);
    });
  }

  Future<void> dispose() {
    _disposed = true;
    _uri = null;
    _revision++;
    return _enqueue(() async {
      final pending = _pending;
      _pending = null;
      await pending?.cancel();
    });
  }
}
