import 'dart:convert';

import 'package:openplayx_playback/playback.dart' show PlayerVolumeLeveling;

/// Real-time dynamic volume leveling for video tracks via FFmpeg's `dynaudnorm`.
///
/// Raises quiet dialogue and tames sudden loud effects while staying out of the
/// way of music (audio-only files or audio with embedded cover art) and audio
/// passthrough (`spdif-*`).
class VolumeLeveling {
  VolumeLeveling({
    required this._read,
    required this._command,
    this._onActiveChanged,
  });

  static const label = 'openplayx-leveling';

  /// Filter specs for each active preset.
  ///
  /// - `n=1` locks channel coupling so stereo/5.1/7.1 spatial imaging stays
  ///   stable.
  /// - `b=1` mirrors boundary frames to prevent startup/post-seek gain dips.
  /// - `t=0.005` (~-46 dBFS) avoids boosting silent room-tone hiss during pauses
  ///   while still lifting quiet whispers.
  /// - `p=0.9` (~-0.9 dBFS) leaves safe peak headroom.
  static String? filterFor(PlayerVolumeLeveling mode) => switch (mode) {
    PlayerVolumeLeveling.off => null,
    PlayerVolumeLeveling.standard =>
      '@$label:lavfi=[dynaudnorm=f=250:g=11:p=0.9:m=6:r=0.2:n=1:b=1:t=0.005]',
    PlayerVolumeLeveling.strong =>
      '@$label:lavfi=[dynaudnorm=f=200:g=9:p=0.9:m=12:r=0.15:n=1:b=1:t=0.005]',
  };

  /// Returns true only when mpv's `track-list` contains a real video stream,
  /// excluding embedded cover art / static album images on music files.
  static bool hasVideoTrack(String trackListJson) {
    if (trackListJson.isEmpty) return false;
    try {
      final list = jsonDecode(trackListJson);
      if (list is! List) return false;
      for (final entry in list) {
        if (entry is Map &&
            entry['type'] == 'video' &&
            entry['albumart'] != true &&
            entry['image'] != true) {
          return true;
        }
      }
      return false;
    } on FormatException {
      return false;
    }
  }

  final Future<String> Function(String property) _read;
  final Future<void> Function(List<String> args) _command;
  final void Function(bool active)? _onActiveChanged;

  PlayerVolumeLeveling _mode = PlayerVolumeLeveling.off;
  PlayerVolumeLeveling? _applied;
  bool _opened = false;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _operations = Future.value();

  PlayerVolumeLeveling get mode => _mode;

  /// Whether the `dynaudnorm` filter is currently active on the playing track.
  bool get isActive => _applied != null;

  Future<void> _enqueue(Future<void> Function() op) {
    return _operations = _operations
        .then((_) => op())
        .catchError((Object _) {});
  }

  Future<void> setMode(PlayerVolumeLeveling mode) {
    if (_mode == mode || _disposed) return Future.value();
    _mode = mode;
    if (mode == PlayerVolumeLeveling.off) {
      _revision++;
      return _enqueue(_removeFilter);
    }
    return refresh();
  }

  Future<void> setOpened(bool opened) {
    if (_disposed) return Future.value();
    _opened = opened;
    if (!opened) {
      _revision++;
      return _enqueue(_removeFilter);
    }
    return _mode == PlayerVolumeLeveling.off ? Future.value() : refresh();
  }

  /// Removes the filter before switching audio tracks so a new track can
  /// negotiate passthrough (`spdif-*`) without a stale PCM filter in `af`.
  Future<void> invalidateTrack() {
    _revision++;
    return _enqueue(_removeFilter);
  }

  Future<void> _removeFilter() async {
    if (_applied == null) return;
    _applied = null;
    try {
      await _command(['af', 'remove', '@$label']);
    } catch (_) {
      // Filter may already have been cleared by mpv on stop/reinit.
    } finally {
      _onActiveChanged?.call(false);
    }
  }

  Future<void> refresh() {
    if (_disposed || !_opened || _mode == PlayerVolumeLeveling.off) {
      return Future.value();
    }
    final revision = _revision;
    final mode = _mode;
    return _enqueue(() async {
      if (_disposed || !_opened || revision != _revision || _mode != mode) {
        return;
      }
      final id = int.tryParse((await _read('aid')).trim());
      final format = (await _read('audio-out-params/format')).trim();
      final tracks = await _read('track-list');
      if (_disposed || !_opened || revision != _revision || _mode != mode) {
        return;
      }
      final eligible =
          id != null &&
          id > 0 &&
          format.isNotEmpty &&
          !format.startsWith('spdif') &&
          hasVideoTrack(tracks);
      if (!eligible) {
        await _removeFilter();
        return;
      }
      if (_applied == mode) return;
      final filter = filterFor(mode);
      if (filter == null) {
        await _removeFilter();
        return;
      }
      final wasActive = _applied != null;
      if (wasActive) {
        try {
          await _command(['af', 'remove', '@$label']);
        } catch (_) {}
      }
      try {
        await _command(['af', 'add', filter]);
        _applied = mode;
        if (!wasActive) _onActiveChanged?.call(true);
      } catch (_) {
        _applied = null;
        if (wasActive) _onActiveChanged?.call(false);
      }
    });
  }

  Future<void> dispose() {
    _disposed = true;
    _opened = false;
    _revision++;
    return _enqueue(_removeFilter);
  }
}
