import 'dart:async';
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

  /// How much louder the centre channel gets before a 5.1/7.1 track is mixed
  /// down to stereo ([PlayerVolumeLeveling.strong] only).
  static const centreGain = 1.4;

  /// Channels of the mpv layouts (`audio-params/channels`) whose centre is
  /// known to carry the dialogue.
  static const _surroundLayouts = {
    '5.1': ['FL', 'FR', 'FC', 'LFE', 'BL', 'BR'],
    '5.1(side)': ['FL', 'FR', 'FC', 'LFE', 'SL', 'SR'],
    '7.1': ['FL', 'FR', 'FC', 'LFE', 'BL', 'BR', 'SL', 'SR'],
  };

  /// The filters that raise the centre of [source], or '' when it is not a
  /// known surround layout or [output] is not stereo.
  ///
  /// The layout is kept, so mpv still does the downmix and a multichannel
  /// device connected later gets all channels. Float samples leave room for
  /// the raised centre; `dynaudnorm` then limits the peak.
  static String _centreBoost(String source, String output) {
    final channels = _surroundLayouts[source];
    if (channels == null || output != 'stereo') return '';
    final gains = [
      for (final c in channels) '$c=${c == 'FC' ? '$centreGain*' : ''}$c',
    ].join('|');
    return 'aformat=sample_fmts=fltp,pan=$source|$gains,';
  }

  /// Filter specs for each active preset.
  ///
  /// - `n=1` locks channel coupling so stereo/5.1/7.1 spatial imaging stays
  ///   stable.
  /// - `b=1` mirrors boundary frames to prevent startup/post-seek gain dips.
  /// - `t=0.005` (~-46 dBFS) avoids boosting silent room-tone hiss during pauses
  ///   while still lifting quiet whispers.
  /// - `p=0.9` (~-0.9 dBFS) leaves safe peak headroom.
  ///
  /// [source] and [output] are mpv's channel layouts of the track and the
  /// audio device.
  static String? filterFor(
    PlayerVolumeLeveling mode, {
    String source = '',
    String output = '',
  }) => switch (mode) {
    PlayerVolumeLeveling.off => null,
    PlayerVolumeLeveling.standard =>
      '@$label:lavfi=[dynaudnorm=f=250:g=11:p=0.9:m=6:r=0.2:n=1:b=1:t=0.005]',
    PlayerVolumeLeveling.strong =>
      '@$label:lavfi=[${_centreBoost(source, output)}'
          'dynaudnorm=f=200:g=9:p=0.9:m=12:r=0.15:n=1:b=1:t=0.005]',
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

  /// The filter mpv has now. The same mode has a different one when the track
  /// or the output device has other channels.
  String? _applied;

  /// Looks again while a track starts. mpv reports only the last value of a
  /// property, so a format that is gone for a moment and comes back the same
  /// is no change, and nothing would call [refresh].
  Timer? _retry;
  int _retries = 0;
  static const _retryInterval = Duration(milliseconds: 200);
  static const _maxRetries = 25;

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
    _retries = 0;
    if (mode == PlayerVolumeLeveling.off) {
      _revision++;
      return _enqueue(_removeFilter);
    }
    return refresh();
  }

  Future<void> setOpened(bool opened) {
    if (_disposed) return Future.value();
    _opened = opened;
    _retries = 0;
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
    _retries = 0;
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
      // Empty until the decoder of a new track starts, while the output still
      // has the format of the previous track. Wait for it, rather than add a
      // filter that is replaced at once.
      final source = (await _read('audio-params/channels')).trim();
      final output = (await _read('audio-out-params/channels')).trim();
      final tracks = await _read('track-list');
      if (_disposed || !_opened || revision != _revision || _mode != mode) {
        return;
      }
      final starting =
          id != null && id > 0 && (format.isEmpty || source.isEmpty);
      if (!starting) {
        _retries = 0;
      } else if (_retries < _maxRetries && !(_retry?.isActive ?? false)) {
        _retries++;
        _retry = Timer(_retryInterval, () => unawaited(refresh()));
      }
      final eligible =
          id != null &&
          id > 0 &&
          format.isNotEmpty &&
          !format.startsWith('spdif') &&
          source.isNotEmpty &&
          hasVideoTrack(tracks);
      if (!eligible) {
        await _removeFilter();
        return;
      }
      final filter = filterFor(mode, source: source, output: output);
      if (_applied == filter) return;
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
        _applied = filter;
        if (!wasActive) _onActiveChanged?.call(true);
      } catch (_) {
        _applied = null;
        if (wasActive) _onActiveChanged?.call(false);
      }
    });
  }

  Future<void> dispose() {
    _disposed = true;
    _retry?.cancel();
    _opened = false;
    _revision++;
    return _enqueue(_removeFilter);
  }
}
