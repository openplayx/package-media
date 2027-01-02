import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:openplayx_playback/playback.dart';

import 'experimental/macos_hdr_surface.dart';
import 'hdr_policy.dart';
import 'mpv_backend.dart';

/// Select native HDR-capable output where the platform provides it. iOS/tvOS
/// use their GLES/IOSurface bridge. Windows and Linux (X11 and Wayland) render
/// through the Flutter texture to keep video with its controls; the separate
/// window of [MpvBackend.nativeDesktopWindow] is opt-in, as it needs a libmpv
/// with Vulkan and Wayland, which the shipped one does not have.
PlayerBackend createMpvBackend() =>
    Platform.isMacOS ? MacOSMpvBackend() : MpvBackend();

/// A single native Cocoa callback context is supported by the bundled mpv.
/// The engine router sends simultaneous players to VLC to avoid sharing
/// AppHub's global Cocoa lifecycle between multiple mpv cores.
class MacOSMpvBackend extends PlayerBackend {
  static bool _nativeLeased = false;
  MpvBackend? _inner;
  MacOSHdrSurface? _surface;
  final _current = ValueNotifier<PlayerBackend?>(null);
  Timer? _timer;
  Future<void>? _closing;
  Future<void> _operations = Future.value();
  bool _disposed = false, _busy = false, _ownsLease = false, _useEdr = false;
  int _generation = 0;
  int? _targetPeak;
  bool _normalizeLoudness = false;

  Future<void> setLoudnessNormalization(bool enabled) async {
    _normalizeLoudness = enabled;
    await _inner?.setLoudnessNormalization(enabled);
  }

  PlayerVideoOutput _output = const PlayerVideoOutput();
  String? _fallbackReason;
  MpvBackend get _active => _inner ?? (throw StateError('No media opened'));

  @override
  Future<void> open(Uri uri) {
    final generation = ++_generation;
    final next = _operations.then((_) async {
      if (_disposed || generation != _generation) return;
      if (_inner == null) {
        if (!_nativeLeased) {
          _nativeLeased = true;
          _ownsLease = true;
          try {
            _surface = await MacOSHdrSurface.create();
          } catch (error) {
            _nativeLeased = false;
            _ownsLease = false;
            _fallbackReason = 'Native HDR output unavailable: $error';
            if (error is PlatformException &&
                error.code == 'native_output_in_use') {
              _nativeUnavailable();
              return;
            }
          }
        } else {
          _fallbackReason = 'Native output is in use by another player';
          _nativeUnavailable();
          return;
        }
        if (_disposed) {
          await _surface?.dispose();
          if (_ownsLease) {
            _nativeLeased = false;
            _ownsLease = false;
          }
          return;
        }
        Map<String, dynamic>? initialStatus;
        if (_surface != null) {
          try {
            initialStatus = await _surface!.status();
          } catch (_) {
            initialStatus = null;
          }
        }
        _useEdr = _surface != null && shouldUseEdr(initialStatus);
        if (!_useEdr && _surface != null) {
          // On SDR displays (potentialHeadroom <= 1), embedding mpv's
          // CAOpenGLLayer via AppKitView inside Flutter's Metal window causes
          // compositor flicker with zero HDR benefit. Use Flutter's
          // triple-buffered CVPixelBuffer texture (TextureHW) instead.
          await _surface!.dispose();
          _surface = null;
          if (_ownsLease) {
            _nativeLeased = false;
            _ownsLease = false;
          }
        }
        if (_disposed) return;
        _inner = MpvBackend(
          experimentalMacOSRenderer: 'gpu-next',
          experimentalMacOSSurface: _surface,
          experimentalMacOSEdr: _useEdr,
          mpvOptions: {
            // VideoToolbox zero-copy on macOS uses GL_TEXTURE_RECTANGLE
            // (sampler2DRect); libplacebo's default chroma scaler emits
            // textureSize(sampler2DRect, 0) which fails GLSL 410 compilation.
            'cscale': 'bilinear',
            if (_useEdr) ...{
              'cocoa-cb-output-csp': 'bt.2100-pq',
              'target-prim': 'bt.2020',
              'target-trc': 'pq',
              'target-peak': '203',
            },
            'tone-mapping': 'st2094-40',
            'hdr-compute-peak': 'no',
          },
        );
        _inner!.addListener(_forward);
        if (_normalizeLoudness) {
          await _inner!.setLoudnessNormalization(true);
        }
        if (_deinterlace case final mode?) {
          unawaited(_inner!.setDeinterlace(mode).catchError((Object _) {}));
        }
        _inner!.restoreEnhancementLimits(_enhancementLimits);
        if (_enhancement != PlayerEnhancement.off) {
          unawaited(
            _inner!.setEnhancement(_enhancement).catchError((Object _) {}),
          );
        }
        if (_highlights) {
          unawaited(_inner!.setHighlights(true).catchError((Object _) {}));
        }
        if (_volumeLeveling != PlayerVolumeLeveling.off) {
          unawaited(
            _inner!
                .setVolumeLeveling(_volumeLeveling)
                .catchError((Object _) {}),
          );
        }
        _current.value = _inner;
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          unawaited(_sample());
        });
      }
      _targetPeak = null;
      _output = const PlayerVideoOutput();
      await _inner!.open(uri);
    });
    _operations = next.catchError((Object _) {});
    return next;
  }

  void _nativeUnavailable() {
    if (_disposed) return;
    value = PlayerSnapshot(
      status: PlaybackStatus.error,
      videoOutput: PlayerVideoOutput(
        renderer: 'unavailable',
        fallbackReason: _fallbackReason,
      ),
    );
  }

  void _forward() {
    if (_disposed || _inner == null) return;
    final s = _inner!.value;
    value = PlayerSnapshot(
      status: s.status,
      position: s.position,
      duration: s.duration,
      canSeek: s.canSeek,
      videoSize: s.videoSize,
      isBuffering: s.isBuffering,
      speed: s.speed,
      volume: s.volume,
      readSpeedMBps: s.readSpeedMBps,
      videoOutput: _output,
    );
  }

  /// Decode metadata, never infer HDR from a filename or a codec profile.
  @visibleForTesting
  static String sourceFormat(Map<String, dynamic> params) =>
      HdrPolicy.sourceFormat(params);

  /// Only enable macOS PQ/EDR floating-point output when the display actually
  /// reports EDR headroom capability; forcing a BT.2100 PQ EDR layer on an SDR
  /// display causes WindowServer compositor brightness/color flicker.
  @visibleForTesting
  static bool shouldUseEdr(Map<String, dynamic>? status) {
    final potential = (status?['potentialHeadroom'] as num?)?.toDouble() ?? 1;
    final current = (status?['headroom'] as num?)?.toDouble() ?? 1;
    return (potential.isFinite && potential > 1) ||
        (current.isFinite && current > 1);
  }

  Future<void> _sample() async {
    if (_disposed || _busy || _inner == null) return;
    final generation = _generation;
    final inner = _inner!;
    _busy = true;
    try {
      final params = jsonDecode(await inner.getProperty('video-params'));
      if (params is! Map<String, dynamic>) return;
      final source = sourceFormat(params);
      final native = await _surface?.status();
      if (_disposed || generation != _generation) return;
      final headroom = (native?['headroom'] as num?)?.toDouble() ?? 1;
      final layers = native?['layers'] as List? ?? const [];
      final edr =
          native?['attachedToWindow'] == true &&
          layers.any(
            (layer) => layer['halfFloat'] == true && layer['wantsEDR'] == true,
          );
      if (_useEdr) {
        // mpv accepts an integer peak. The 203-nit reference is a rendering
        // policy; screen headroom does not measure physical panel luminance.
        final peak = (203 * headroom).round().clamp(203, 10000);
        if (_targetPeak != peak) {
          await inner.setProperty('target-peak', '$peak');
          _targetPeak = peak;
        }
      }
      if (_disposed || generation != _generation) return;
      _output = PlayerVideoOutput(
        source: source,
        edrReady: edr,
        hdr: edr && headroom > 1 && source != 'SDR' && source != 'unknown',
        renderer: _surface == null
            ? 'gpu-next / SDR texture'
            : edr
            ? 'gpu-next / Cocoa EDR'
            : 'gpu-next / Cocoa SDR',
        headroom: headroom,
        dynamicMetadata: source == 'HDR10+',
        fallbackReason: _fallbackReason,
      );
      _forward();
    } catch (_) {
      // Audio-only media and older plugins may not expose video metadata.
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> play() => _active.play();
  @override
  Future<void> pause() => _active.pause();
  @override
  Future<void> stop() {
    ++_generation;
    _output = const PlayerVideoOutput();
    final next = _operations.then((_) async {
      if (!_disposed) await _inner?.stop();
    });
    _operations = next.catchError((Object _) {});
    return next;
  }

  @override
  Future<void> seek(Duration position) => _active.seek(position);
  @override
  Future<void> setSpeed(double speed) => _active.setSpeed(speed);
  @override
  Future<void> setVolume(int volume) => _active.setVolume(volume);
  @override
  Future<List<PlayerAudioTrack>> getAudioTracks() => _active.getAudioTracks();
  @override
  Future<void> setAudioTrack(int id) => _active.setAudioTrack(id);
  @override
  Future<List<PlayerSubtitleTrack>> getSubtitleTracks() =>
      _active.getSubtitleTracks();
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
      _inner?.supportsEnhancement ?? MpvBackend.enhancementTested;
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
      _inner?.enhancementLimits ?? _enhancementLimits;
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

  /// mpv property access for diagnostics and tests.
  Future<String> getProperty(String name) => _active.getProperty(name);

  bool get colorsInverted => _inner?.colorsInverted ?? false;

  Future<void> setColorsInverted(bool inverted) =>
      _active.setColorsInverted(inverted);

  @override
  Widget buildVideo() => ValueListenableBuilder<PlayerBackend?>(
    valueListenable: _current,
    builder: (context, inner, _) => inner == null
        ? const SizedBox.shrink()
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
    ++_generation;
    _timer?.cancel();
    _inner?.removeListener(_forward);
    _closing = () async {
      await _operations;
      await _inner?.close();
      if (_ownsLease) {
        _nativeLeased = false;
        _ownsLease = false;
      }
    }();
    unawaited(
      _closing!.catchError((Object error) {
        debugPrint('Could not close macOS video output: $error');
      }),
    );
    _current.dispose();
    super.dispose();
  }
}
