import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:openplayx_playback/playback.dart';

import 'data_disc.dart';
import 'dvd_tracks.dart';
import 'mpv_backend.dart';
import 'macos_mpv_backend.dart';

/// A playback engine behind [PlayerBackend].
enum MediaEngine { mpv, vlc }

/// Picks the engine for a media URI.
///
/// libmpv (package-media's build on package-ffmpeg's FFmpeg 9.1) is the
/// default: in the format tests it plays everything libVLC plays, plus
/// TrueHD, AST, FLAC in Ogg, playlists and raw MPEG-2 video, and with
/// package-ffmpeg's libopenmpt and libgme also tracker modules (more formats
/// than VLCKit's libmodplug) and game console music. Desktop disc navigation
/// also uses libmpv. libVLC takes [byExtension] overrides, every platform without a libmpv
/// build, and media libmpv fails to open ([fallbackFor]).
@immutable
class EngineRouter {
  const EngineRouter({
    this.defaultEngine = MediaEngine.mpv,
    this.byExtension = vlcExtensions,
    this.available,
  });

  /// Extensions routed to libVLC. Musepack SV7 (`.mpc`/`.mpp`/`.mp+`)
  /// overshoots to EOF on seek in FFmpeg's mpc demuxer, while libVLC seeks
  /// cleanly (ALL-267/268/269).
  static const vlcExtensions = <String, MediaEngine>{
    'mpc': MediaEngine.vlc,
    'mpp': MediaEngine.vlc,
    'mp+': MediaEngine.vlc,
    'cda': MediaEngine.vlc,
    // SID uses VLC's sidplay2/reSID module, absent from FFmpeg's demuxers.
    'sid': MediaEngine.vlc,
  };

  final MediaEngine defaultEngine;

  /// Lower-case extension (without the dot) to engine.
  final Map<String, MediaEngine> byExtension;

  /// Engines usable on this platform; defaults to libVLC everywhere and
  /// libmpv where package-media builds it ([MpvBackend.isSupported]).
  final Set<MediaEngine>? available;

  Set<MediaEngine> get engines =>
      available ??
      {MediaEngine.vlc, if (MpvBackend.isSupported) MediaEngine.mpv};

  /// The extension of the URI's last path segment, lower case, or ''.
  static String extensionOf(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty);
    if (segments.isEmpty) return '';
    final name = segments.last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  MediaEngine engineFor(Uri uri) {
    final usable = engines;
    final wanted = byExtension[extensionOf(uri)] ?? defaultEngine;
    if (usable.contains(wanted)) return wanted;
    return usable.contains(MediaEngine.vlc) ? MediaEngine.vlc : usable.first;
  }

  /// The engine to try when [engine] cannot open a media, if any.
  MediaEngine? fallbackFor(MediaEngine engine) {
    final other = engine == MediaEngine.mpv ? MediaEngine.vlc : MediaEngine.mpv;
    return engines.contains(other) ? other : null;
  }
}

/// [PlayerBackend] that routes each media to an engine ([EngineRouter]) and
/// forwards everything to that engine's backend. When the chosen engine
/// fails before playback starts, the media is opened once with the other
/// engine.
class RoutedPlayerBackend extends PlayerBackend {
  RoutedPlayerBackend({
    this.router = const EngineRouter(),
    PlayerBackend Function()? createMpv,
    PlayerBackend Function()? createVlc,
    this.fallback = true,
  }) : _createMpv = createMpv ?? createMpvBackend,
       _createVlc = createVlc ?? LibVlcBackend.new;

  final EngineRouter router;
  final bool fallback;
  final PlayerBackend Function() _createMpv;
  final PlayerBackend Function() _createVlc;

  PlayerBackend? _inner;
  MediaEngine? _engine;
  Uri? _uri;
  bool _started = false;
  bool _fellBack = false;
  bool _fallbackOpened = false;

  /// The engine being replaced. What it still reports is not about the media
  /// any more, and would pass for a failure of the other engine.
  PlayerBackend? _givenUp;
  bool _failed = false;
  bool _disposed = false;
  final _current = ValueNotifier<PlayerBackend?>(null);
  Future<void> _operations = Future.value();
  Future<void>? _closing;
  int _generation = 0;

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _operations.then((_) => action());
    _operations = next.catchError((Object _) {});
    return next;
  }

  /// The engine playing the current media (null before [open]).
  MediaEngine? get engine => _engine;

  bool _normalizeLoudness = false;

  Future<void> setLoudnessNormalization(bool enabled) async {
    _normalizeLoudness = enabled;
    await _applyLoudnessPreference();
  }

  Future<void> _applyLoudnessPreference() => switch (_inner) {
    final MpvBackend backend => backend.setLoudnessNormalization(
      _normalizeLoudness,
    ),
    final MacOSMpvBackend backend => backend.setLoudnessNormalization(
      _normalizeLoudness,
    ),
    _ => Future.value(),
  };

  /// Whether the current media is played by the fallback engine.
  bool get fellBack => _fellBack;

  /// The engine backend playing the current media.
  PlayerBackend? get inner => _inner;

  /// Calls [listener] whenever the engine backend changes.
  ValueListenable<PlayerBackend?> get currentBackend => _current;

  Future<void> _switchTo(MediaEngine engine) async {
    if (_engine == engine && _inner != null) return;
    final old = _inner;
    _enhancementLimits = enhancementLimits;
    old?.removeListener(_forward);
    _inner = null;
    _engine = null;
    _current.value = null;
    await old?.close();
    if (_disposed) return;
    _inner = engine == MediaEngine.mpv ? _createMpv() : _createVlc();
    _engine = engine;
    _inner!.addListener(_forward);
    if (_normalizeLoudness) await _applyLoudnessPreference();
    if (_subtitleScale != 1 && _inner!.supportsSubtitleScale) {
      unawaited(
        _inner!.setSubtitleScale(_subtitleScale).catchError((Object _) {}),
      );
    }
    if (_deinterlace case final mode?) {
      unawaited(_inner!.setDeinterlace(mode).catchError((Object _) {}));
    }
    _inner!.restoreEnhancementLimits(_enhancementLimits);
    if (_enhancement != PlayerEnhancement.off) {
      unawaited(_inner!.setEnhancement(_enhancement).catchError((Object _) {}));
    }
    if (_highlights) {
      unawaited(_inner!.setHighlights(true).catchError((Object _) {}));
    }
    if (_smoothMotionModel case final model?) {
      unawaited(_inner!.setSmoothMotion(model).catchError((Object _) {}));
    }
    // Without asking whether it is supported: the macOS engine only knows once
    // it has opened media, and keeps the mode until then.
    if (_volumeLeveling != PlayerVolumeLeveling.off) {
      unawaited(
        _inner!.setVolumeLeveling(_volumeLeveling).catchError((Object _) {}),
      );
    }
    _current.value = _inner;
  }

  void _forward() {
    final inner = _inner;
    if (_disposed || inner == null || identical(inner, _givenUp)) return;
    var snapshot = inner.value;
    // Started once the position moves: libVLC reports a corrupt file as
    // playing at 0 before it ends.
    if (snapshot.status == PlaybackStatus.playing &&
        snapshot.position > Duration.zero) {
      _started = true;
      // It plays after all, so what looked like giving up was not.
      _failed = false;
    }
    // A media that ends before it ever played failed to open (mpv reports a
    // corrupt file as ended before its load error): treat it as an error.
    final failedToStart =
        !_started &&
        (snapshot.status == PlaybackStatus.error ||
            (snapshot.status == PlaybackStatus.ended && !_fellBack));
    if (failedToStart && fallback && !_fellBack) {
      final other = router.fallbackFor(_engine!);
      final uri = _uri;
      // VLCKit on iOS intermittently hangs when probing raw optical disc
      // images (.iso/.img/.nrg/.bin); fail fast instead of stalling.
      final skipVlcDiscFallback =
          other == MediaEngine.vlc &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.iOS &&
          uri != null &&
          MpvBackend.discImageExtensions.contains(
            EngineRouter.extensionOf(uri),
          );
      if (other != null && uri != null && !skipVlcDiscFallback) {
        _fellBack = true;
        _givenUp = inner;
        // Not while the failed engine is notifying: switching disposes it.
        final generation = _generation;
        scheduleMicrotask(() {
          unawaited(
            _enqueue(() async {
              if (_disposed || generation != _generation) return;
              await _switchTo(other);
              if (_disposed || generation != _generation) return;
              await _inner!.open(uri);
            }).catchError((Object _) {
              if (!_disposed && generation == _generation) {
                _failed = true;
                value = _asError(value);
              }
            }),
          );
        });
        return; // keep reporting "opening" while the other engine starts
      }
    }
    if (_fellBack && !_started) {
      // The first engine reported an error. A fallback engine that gives up
      // without playing (libVLC reports a corrupt file as ended, an HTTP
      // error as idle again) failed too: the media is an error.
      if (snapshot.status != PlaybackStatus.idle) _fallbackOpened = true;
      if (snapshot.status == PlaybackStatus.ended ||
          (snapshot.status == PlaybackStatus.idle && _fallbackOpened)) {
        _failed = true;
      }
    }
    if (_failed) snapshot = _asError(snapshot);
    value = snapshot;
  }

  static PlayerSnapshot _asError(PlayerSnapshot s) => PlayerSnapshot(
    status: PlaybackStatus.error,
    position: s.position,
    duration: s.duration,
    canSeek: s.canSeek,
    videoSize: s.videoSize,
    isBuffering: false,
    speed: s.speed,
    volume: s.volume,
    readSpeedMBps: s.readSpeedMBps,
    videoOutput: s.videoOutput,
  );

  PlayerBackend get _active {
    final inner = _inner;
    if (inner == null) throw StateError('no media opened');
    return inner;
  }

  @override
  bool get supportsPictureInPictureOutput =>
      _inner?.supportsPictureInPictureOutput ?? false;
  @override
  Future<int?> pictureInPictureHandle() async =>
      _inner?.pictureInPictureHandle();

  @override
  Future<void> open(Uri uri) {
    final generation = ++_generation;
    return _enqueue(() async {
      if (_disposed || generation != _generation) return;
      _uri = uri;
      _started = false;
      _fellBack = false;
      _fallbackOpened = false;
      _givenUp = null;
      _failed = false;
      // Both engines would search an installer or backup disc for media for
      // a long time, only to give up.
      if (!kIsWeb &&
          MpvBackend.discImageExtensions.contains(
            EngineRouter.extensionOf(uri),
          )) {
        final data = await isDataDisc(uri);
        if (_disposed || generation != _generation) return;
        if (data) {
          await _inner?.stop();
          throw const MediaInputUnsupported(MediaInputProblem.dataDisc);
        }
      }
      await _switchTo(router.engineFor(uri));
      if (_disposed || generation != _generation) return;
      await _inner!.open(uri);
    });
  }

  @override
  Future<void> play() => _active.play();
  @override
  Future<void> pause() => _active.pause();
  @override
  Future<void> stop() => _inner?.stop() ?? Future.value();
  @override
  Future<void> seek(Duration position) => _active.seek(position);
  @override
  Future<void> setSpeed(double speed) => _active.setSpeed(speed);
  @override
  Future<void> setVolume(int volume) => _active.setVolume(volume);
  @override
  Future<List<PlayerAudioTrack>> getAudioTracks() async {
    final tracks = await _active.getAudioTracks();
    final dvd = await _vlcDvdStreams();
    if (dvd == null) return tracks;
    return [
      for (final t in tracks)
        PlayerAudioTrack(
          id: t.id,
          name: t.name,
          language: dvd[t.id & 0xff]?.language ?? t.language,
          format: dvd[t.id & 0xff]?.format,
        ),
    ];
  }

  /// What a DVD played by libVLC says about the streams of the current title.
  /// libVLC lists the tracks of the menu and of every title set it has played
  /// in its media information, so its languages cannot be matched to tracks.
  /// Its track ids end in the stream's number: 0xbd80 is AC-3 stream 0x80.
  Future<Map<int, DvdStream>?> _vlcDvdStreams() async {
    final uri = _uri;
    if (kIsWeb || uri == null || _engine != MediaEngine.vlc) return null;
    final path = MpvBackend.dvdPath(uri);
    if (path == null) return null;
    final title = (await _active.getDiscState())?.current;
    return title == null ? null : readDvdStreams(path, title);
  }

  @override
  Future<void> setAudioTrack(int id) => _active.setAudioTrack(id);
  @override
  Future<List<PlayerSubtitleTrack>> getSubtitleTracks() async {
    final tracks = await _active.getSubtitleTracks();
    final dvd = await _vlcDvdStreams();
    if (dvd == null) return tracks;
    return [
      for (final t in tracks)
        PlayerSubtitleTrack(
          id: t.id,
          name: t.name,
          language: dvd[t.id & 0xff]?.language ?? t.language,
          isDefault: t.isDefault,
          isForced: t.isForced,
          isSelected: t.isSelected,
        ),
    ];
  }

  @override
  Future<void> setSubtitleTrack(int id) => _active.setSubtitleTrack(id);
  @override
  Future<void> disableSubtitle() => _active.disableSubtitle();
  @override
  bool get supportsExternalSubtitles =>
      _inner?.supportsExternalSubtitles ?? false;
  @override
  Future<void> addExternalSubtitle(Uri file) =>
      _active.addExternalSubtitle(file);
  @override
  bool get supportsDelays => _inner?.supportsDelays ?? false;
  @override
  bool get supportsSnapshot => _inner?.supportsSnapshot ?? false;
  @override
  bool get supportsMediaInfo => _inner?.supportsMediaInfo ?? false;
  @override
  Future<void> setAudioDelay(Duration delay) => _active.setAudioDelay(delay);
  @override
  Future<void> setSubtitleDelay(Duration delay) =>
      _active.setSubtitleDelay(delay);

  /// Kept here as well, so an engine created for later media gets it.
  double _subtitleScale = 1;
  @override
  bool get supportsSubtitleScale => _inner?.supportsSubtitleScale ?? false;
  @override
  Future<void> setSubtitleScale(double scale) async {
    _subtitleScale = scale;
    await _inner?.setSubtitleScale(scale);
  }

  @override
  Future<List<PlayerChapter>> getChapters() =>
      _inner?.getChapters() ?? Future.value(const []);
  @override
  Future<PlayerDiscState?> getDiscState() =>
      _inner?.getDiscState() ?? Future<PlayerDiscState?>.value();
  @override
  Future<void> setDiscTitle(int id) => _active.setDiscTitle(id);
  @override
  Future<void> sendDiscAction(PlayerDiscAction action) =>
      _active.sendDiscAction(action);
  @override
  bool get supportsDiscPointer => _inner?.supportsDiscPointer ?? false;
  @override
  Future<void> sendDiscPointer(Offset position, {bool click = false}) =>
      _active.sendDiscPointer(position, click: click);

  /// Kept here as well, so an engine created for later media gets it.
  PlayerDeinterlace? _deinterlace;
  @override
  bool get supportsDeinterlace => _inner?.supportsDeinterlace ?? false;
  @override
  Future<void> setDeinterlace(PlayerDeinterlace mode) async {
    _deinterlace = mode;
    await _inner?.setDeinterlace(mode);
  }

  /// Kept here as well, so an engine created for later media gets it.
  PlayerEnhancement _enhancement = PlayerEnhancement.off;
  @override
  bool get supportsEnhancement =>
      (_inner?.supportsEnhancement ?? false) ||
      router.engines.contains(MediaEngine.mpv) && MpvBackend.enhancementTested;
  @override
  bool get enhancementAvailable =>
      _inner?.enhancementAvailable ?? supportsEnhancement;
  @override
  PlayerEnhancement get activeEnhancement =>
      _inner?.activeEnhancement ?? PlayerEnhancement.off;
  @override
  PlayerEnhancementLimit? get enhancementLimit => _inner?.enhancementLimit;
  @override
  Future<void> setEnhancement(PlayerEnhancement mode) async {
    _enhancement = mode;
    await _inner?.setEnhancement(mode);
  }

  Map<String, PlayerEnhancement> _enhancementLimits = const {};
  @override
  Map<String, PlayerEnhancement> get enhancementLimits =>
      _inner != null && enhancementAvailable
      ? _inner!.enhancementLimits
      : _enhancementLimits;
  @override
  void restoreEnhancementLimits(Map<String, PlayerEnhancement> limits) {
    _enhancementLimits = Map.unmodifiable(limits);
    _inner?.restoreEnhancementLimits(limits);
  }

  @override
  Future<void> retryEnhancement() async => _inner?.retryEnhancement();

  bool _highlights = false;
  @override
  bool get supportsHighlights => _inner?.supportsHighlights ?? false;
  @override
  bool get activeHighlights => _inner?.activeHighlights ?? false;
  @override
  Future<void> setHighlights(bool enabled) async {
    _highlights = enabled;
    await _inner?.setHighlights(enabled);
  }

  String? _smoothMotionModel;
  @override
  bool get supportsSmoothMotion => _inner?.supportsSmoothMotion ?? false;
  @override
  PlayerSmoothMotion get smoothMotion =>
      _inner?.smoothMotion ?? PlayerSmoothMotion.off;
  @override
  Future<void> setSmoothMotion(String? model) async {
    _smoothMotionModel = model;
    await _inner?.setSmoothMotion(model);
  }

  PlayerVolumeLeveling _volumeLeveling = PlayerVolumeLeveling.off;
  @override
  bool get supportsVolumeLeveling => _inner?.supportsVolumeLeveling ?? false;
  @override
  bool get activeVolumeLeveling => _inner?.activeVolumeLeveling ?? false;
  @override
  Future<void> setVolumeLeveling(PlayerVolumeLeveling mode) async {
    _volumeLeveling = mode;
    await _inner?.setVolumeLeveling(mode);
  }

  @override
  Future<Uint8List> takeSnapshot() => _active.takeSnapshot();
  @override
  Future<PlayerMediaInfo> getMediaInfo() => _active.getMediaInfo();
  @override
  Future<PlayerStats?> getStats() =>
      _inner?.getStats() ?? Future<PlayerStats?>.value();

  @override
  Widget buildVideo() => ValueListenableBuilder<PlayerBackend?>(
    valueListenable: _current,
    builder: (context, inner, _) => inner == null
        ? const SizedBox.shrink()
        // A new key per engine backend: its video widget state is its own.
        : KeyedSubtree(key: ObjectKey(inner), child: inner.buildVideo()),
  );

  @override
  Future<void> close() {
    dispose();
    return _closing!;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _inner?.removeListener(_forward);
    ++_generation;
    _closing = () async {
      await _operations;
      await _inner?.close();
    }();
    unawaited(
      _closing!.catchError((Object error) {
        debugPrint("Could not close routed player: $error");
      }),
    );
    _current.dispose();
    super.dispose();
  }
}
