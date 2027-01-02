import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show
        ContentType,
        Directory,
        File,
        HttpHeaders,
        HttpServer,
        HttpStatus,
        InternetAddress,
        Platform;
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'enhancement_layer.dart';
import 'hdr_policy.dart';
import 'loudness_normalization.dart';
import 'volume_leveling.dart';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import 'software_decoding_reason.dart';
import 'subtitle_overlay.dart';
import 'tvos.dart';
import 'experimental/macos_hdr_surface.dart';
import 'pgs_mks.dart';
import 'ttml_subtitle.dart';
import 'gc_audio.dart';
import 'nmf_audio.dart';
import 'protected_audio.dart';
import 'dvd_menu.dart';
import 'dvd_scrambling.dart';
import 'dvd_tracks.dart';
import 'picture_comparison.dart';
import 'smooth_motion.dart';
import 'video_enhancement.dart';

import 'package:media_kit_video/media_kit_video.dart';
import 'package:openplayx_playback/playback.dart';

/// libmpv engine (through media_kit) behind the app's [PlayerBackend]
/// contract. libmpv is package-media's own build, linked to package-ffmpeg's
/// FFmpeg, so it plays what libVLC's bundled FFmpeg cannot (TrueHD, AST, ...).
class MpvBackend extends PlayerBackend {
  /// Default libmpv demuxer buffer size (`demuxer-max-bytes` /
  /// `demuxer-max-back-bytes`). Larger than media_kit's 32 MB default so
  /// high-bitrate streams (MPEG-2 / 4K) and index-less legacy containers (FLV)
  /// keep a wider seekable window in cache without re-fetching over LAN.
  static int get defaultBufferSize =>
      (Platform.isMacOS || Platform.isWindows || Platform.isLinux)
      ? 128 * 1024 * 1024
      : 64 * 1024 * 1024;

  /// [mpvOptions] are mpv properties applied before the first media, e.g.
  /// `{'ao': 'null'}` in tests.
  MpvBackend({
    Map<String, String> mpvOptions = const {},
    this.nativeDesktopWindow = false,
    String? experimentalMacOSRenderer,
    MacOSHdrSurface? experimentalMacOSSurface,
    bool experimentalMacOSEdr = true,
  }) {
    if (experimentalMacOSRenderer != null &&
        (!Platform.isMacOS ||
            !{'gpu', 'gpu-next'}.contains(experimentalMacOSRenderer))) {
      throw ArgumentError.value(
        experimentalMacOSRenderer,
        'experimentalMacOSRenderer',
        'Expected gpu or gpu-next on macOS',
      );
    }
    _hrSeekDemuxerOffset = mpvOptions['hr-seek-demuxer-offset'] ?? '0';
    _lavfProbeInfo = mpvOptions['demuxer-lavf-probe-info'];
    _seekableCacheOption = mpvOptions['demuxer-seekable-cache'] ?? 'auto';
    _mkvPrerollSeconds = mpvOptions['demuxer-mkv-subtitle-preroll-secs'] ?? '1';
    _ensureInitialized();
    _experimentalMacOSSurface = experimentalMacOSSurface;
    _player = Player(
      configuration: PlayerConfiguration(
        // Errors and progress come from the streams below.
        // Verbose, as only these messages tell why decoding is in software.
        logLevel: MPVLogLevel.v,
        bufferSize: defaultBufferSize,
        libass: experimentalMacOSSurface != null || nativeDesktopWindow,
        vo: nativeDesktopWindow
            ? 'gpu-next'
            : experimentalMacOSSurface == null
            ? 'null'
            : 'libmpv',
        nativeInitializationOptions: {
          if (nativeDesktopWindow) ...{
            'vid': 'auto',
            'hwdec': 'auto-safe',
            'input-default-bindings': 'yes',
            'input-vo-keyboard': 'yes',
            'input-cursor': 'yes',
            'force-window': 'no',
            'target-colorspace-hint': 'auto',
            if (Platform.isWindows) 'gpu-context': 'd3d11',
            if (Platform.isLinux) 'gpu-context': 'waylandvk',
          },
          if (experimentalMacOSSurface != null) ...{
            'wid': experimentalMacOSSurface.wid,
            'vid': 'auto',
            'hwdec': 'auto',
            'cocoa-cb-renderer': experimentalMacOSRenderer ?? 'gpu-next',
            'cocoa-cb-10bit-context': experimentalMacOSEdr ? 'yes' : 'no',
          },
        },
      ),
    );
    _video = experimentalMacOSSurface == null && !nativeDesktopWindow
        ? VideoController(
            _player,
            configuration: VideoControllerConfiguration(
              macOSRenderer: experimentalMacOSRenderer,
            ),
          )
        : null;
    _ready = () async {
      if (nativeDesktopWindow) {
        // Closing the native window stops this media, preserving the engine
        // for the next open. Application controls remain usable throughout.
        await _native.command([
          'define-section',
          'openplayx-window',
          'CLOSE_WIN stop\nq stop\nESC set fullscreen no',
          'force',
        ]);
        await _native.command(['enable-section', 'openplayx-window']);
      }
      for (final entry in mpvOptions.entries) {
        await setProperty(entry.key, entry.value);
      }
      await _native.observeProperty('disc-menu-active', (value) async {
        // media_kit's event loop waits for this listener, and the property
        // replies below need that loop.
        unawaited(_onDiscMenu(value == 'yes'));
      });
      for (final property in [
        'aid',
        'audio-out-params/channels',
        'audio-out-params/format',
        'duration',
        'seekable',
        'file-size',
      ]) {
        await _native.observeProperty(property, (_) async {
          unawaited(_loudness.refresh());
          if (property != 'duration' &&
              property != 'seekable' &&
              property != 'file-size') {
            unawaited(_volumeLeveling.refresh());
          }
        });
      }
      await _native.observeProperty('audio-params/channels', (_) async {
        unawaited(_volumeLeveling.refresh());
      });
      await _native.observeProperty('track-list', (_) async {
        unawaited(_volumeLeveling.refresh());
      });
      // A disc changes its subtitle by itself.
      await _native.observeProperty('sid', (_) async {
        if (_disc && _opened) unawaited(_updateNativeSubtitleVisibility());
      });
    }();
    _subscriptions.addAll([
      _player.stream.playing.listen(_onPlaying),
      _player.stream.completed.listen((done) {
        // media_kit reports this right after it forgot the previous media.
        if (!done) _replacing = false;
        if (_replacing) return;
        if (done && _disc) {
          unawaited(_onDiscCompleted());
        } else {
          if (done) _ended = true;
          _sync();
        }
      }),
      _player.stream.position.listen((_) => _sync()),
      _player.stream.duration.listen((_) => _sync()),
      _player.stream.width.listen((_) => _sync()),
      _player.stream.height.listen((_) => _sync()),
      _player.stream.buffering.listen((_) => _sync()),
      _player.stream.rate.listen((_) {
        _sync();
        unawaited(_sampleSmoothMotion());
      }),
      _player.stream.volume.listen((_) => _sync()),
      _player.stream.videoParams.listen((_) => unawaited(_sampleEnhancement())),
      _player.stream.tracks.listen((_) {
        unawaited(
          _updateNativeSubtitleVisibility().catchError((Object error) {
            if (!_disposed) {
              debugPrint('Could not update bitmap subtitle visibility: $error');
            }
          }),
        );
      }),
      _player.stream.log.listen((log) {
        _softwareReason.add(log.prefix, log.text);
        if (isVideoOutputFailure(log.prefix, log.level, log.text)) {
          _onVideoOutputFailure();
        }
      }),
      _player.stream.error.listen((message) {
        // Decoder log errors can recover (e.g. AC3 after a DVD cell seek).
        // Our media_kit fork reports fatal MPV_EVENT_END_FILE errors with
        // this prefix; only those make the playback session fail.
        if (!message.startsWith('end-file:') || _replacing) return;
        _error = true;
        _sync();
      }),
    ]);
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_sampleReadSpeed());
      unawaited(_sampleVideoOutput());
      unawaited(_sampleEnhancement());
      unawaited(_sampleSmoothMotion());
    });
  }

  final bool nativeDesktopWindow;

  /// Whether an mpv log line says that no video output could be opened. mpv
  /// then drops the video and goes on with the audio, without an error event.
  @visibleForTesting
  static bool isVideoOutputFailure(String prefix, String level, String text) =>
      prefix == 'cplayer' &&
      level == 'fatal' &&
      text.startsWith('Error opening/initializing the selected video_out');

  /// Fails a media that would play as sound with a black picture, so that the
  /// router tries the other engine. Only on the desktops that keep one output
  /// for the whole playback: mobile systems take it away in the background.
  void _onVideoOutputFailure() {
    if (_disposed || !_opened || _error) return;
    if (!Platform.isLinux && !Platform.isWindows) return;
    if (_player.state.position > Duration.zero) return;
    _error = true;
    _sync();
    unawaited(_player.stop().catchError((Object _) {}));
  }

  static const _videoChannel = MethodChannel(
    'com.alexmercerind/media_kit_video',
  );
  PlayerVideoOutput _videoOutput = const PlayerVideoOutput();
  bool _outputBusy = false;
  final _softwareReason = SoftwareDecodingReason();

  Future<void> _sampleVideoOutput() async {
    if (_disposed ||
        !_opened ||
        _outputBusy ||
        _experimentalMacOSSurface != null) {
      return;
    }
    _outputBusy = true;
    final session = _session;
    try {
      final raw = jsonDecode(await getProperty('video-params'));
      if (raw is! Map<String, dynamic>) return;
      final source = HdrPolicy.sourceFormat(raw);
      Map<String, dynamic>? status;
      if (Platform.isIOS || Platform.isAndroid || isTvOS) {
        status = await _videoChannel.invokeMapMethod<String, dynamic>(
          'VideoOutput.HdrStatus',
          {'handle': (await _player.handle).toString()},
        );
      }
      if (Platform.isAndroid &&
          status?['nativeSurface'] == true &&
          _player.state.position > Duration.zero) {
        final target = jsonDecode(await getProperty('video-target-params'));
        if (target is Map<String, dynamic>) {
          status = HdrPolicy.androidStatus(
            status!,
            target,
            await getProperty('current-vo'),
          );
        }
      }
      if (nativeDesktopWindow) {
        final target = jsonDecode(await getProperty('video-target-params'));
        if (target is Map<String, dynamic>) {
          final gamma = target['gamma'];
          final peak = (target['sig-peak'] as num?)?.toDouble() ?? 1;
          final hdr =
              gamma == 'pq' ||
              gamma == 'hlg' ||
              (gamma == 'linear' && peak > 1);
          status = {
            'nativeSurface': true,
            'attachedToWindow': true,
            'tenBit': hdr,
            'hdrSignalled': hdr,
            'headroom': hdr ? peak : 1,
            'renderer': Platform.isWindows
                ? 'gpu-next / D3D11 native window'
                : 'gpu-next / Wayland Vulkan native window',
          };
        }
      }
      if (_disposed || session != _session) return;
      _videoOutput = HdrPolicy.output(
        source,
        status,
        platform: Platform.operatingSystem,
      );
      _sync();
    } on MissingPluginException {
      if (!_disposed && session == _session) {
        _videoOutput = const PlayerVideoOutput(
          renderer: 'mpv / SDR texture',
          fallbackReason: 'Native HDR plugin unavailable',
        );
        _sync();
      }
    } catch (_) {
      // Audio-only media and a closing output need not expose video metadata.
    } finally {
      _outputBusy = false;
    }
  }

  late final Timer _statsTimer;
  bool _statsBusy = false;
  int _session = 0;
  double? _readSpeedMBps;

  /// mpv's `cache-speed`: bytes per second the demuxer read from the stream
  /// over the last second (it drops to 0 while the cache is full).
  Future<void> _sampleReadSpeed() async {
    if (_disposed || _statsBusy || !_opened || _ended || _error) return;
    final session = _session;
    _statsBusy = true;
    try {
      final raw = await getProperty('cache-speed');
      if (_disposed || session != _session) return;
      final bytesPerSecond = double.tryParse(raw);
      final next = bytesPerSecond == null || bytesPerSecond < 0
          ? null
          : bytesPerSecond / 1000000;
      if (next != _readSpeedMBps) {
        _readSpeedMBps = next;
        _sync();
      }
    } catch (_) {
      // Optional statistics must never interrupt playback.
    } finally {
      _statsBusy = false;
    }
  }

  /// Call right before this isolate shuts down: players that are not closed
  /// yet stop calling back into it. Synchronous, and never waits for libmpv.
  static void detachAll() => NativePlayer.detachAll();

  static bool _initialized = false;
  static void _ensureInitialized() {
    if (_initialized) return;
    // Each player window has its own engine.
    NativePlayer.referenceScope =
        '${PlatformDispatcher.instance.engineId ?? ''}';
    MediaKit.ensureInitialized();
    _initialized = true;
  }

  /// Platforms with a package-media libmpv build. On Windows, only when
  /// libmpv-2.dll was bundled: without a libmpv build the app gets
  /// media_kit_video's stub (libs/media_kit_libs_windows_video).
  static bool get isSupported =>
      !kIsWeb &&
      (isTvOS ||
          [
            TargetPlatform.macOS,
            TargetPlatform.iOS,
            TargetPlatform.android,
            TargetPlatform.linux,
          ].contains(defaultTargetPlatform) ||
          (defaultTargetPlatform == TargetPlatform.windows &&
              _windowsLibmpvBundled));

  static final bool _windowsLibmpvBundled = File(
    '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}libmpv-2.dll',
  ).existsSync();

  late final Player _player;
  late final VideoController? _video;
  MacOSHdrSurface? _experimentalMacOSSurface;
  late final Future<void> _ready;
  final _subscriptions = <StreamSubscription<Object?>>[];
  NativePlayer get _native => _player.platform as NativePlayer;

  late final _loudness = LoudnessNormalization(
    read: (property) async {
      try {
        return await getProperty(property);
      } catch (_) {
        return '';
      }
    },
    apply: (gain) => setProperty('volume-gain', gain.toStringAsFixed(2)),
  );

  late final _volumeLeveling = VolumeLeveling(
    read: (property) async {
      try {
        return await getProperty(property);
      } catch (_) {
        return '';
      }
    },
    command: (args) async {
      await _ready;
      if (!_disposed) await _native.command(args);
    },
    onActiveChanged: (active) {
      unawaited(_loudness.setSuspended(active));
      if (!_disposed) notifyListeners();
    },
  );

  Future<void> setLoudnessNormalization(bool enabled) =>
      _disposed ? Future.value() : _loudness.setEnabled(enabled);

  @override
  bool get supportsVolumeLeveling => true;

  @override
  bool get activeVolumeLeveling => _volumeLeveling.isActive;

  @override
  Future<void> setVolumeLeveling(PlayerVolumeLeveling mode) =>
      _disposed ? Future.value() : _volumeLeveling.setMode(mode);

  bool _opened = false;

  /// Until mpv lets go of the previous media, its state is not about the one
  /// being opened: its end would pass for a failure to open, its position for
  /// a start.
  bool _replacing = false;
  bool _seekFromStart = false;
  late final String _hrSeekDemuxerOffset;
  late final String? _lavfProbeInfo;
  late final String _seekableCacheOption;
  late final String _mkvPrerollSeconds;
  bool _embeddedBitmapSelected = false;
  bool _matroska = false;
  bool _ended = false;
  bool _error = false;
  bool _seekable = false;
  bool _disposed = false;
  _SplitVolumeServer? _splitServer;
  GcAudioFile? _gcAudio;
  NmfAudioFile? _nmfAudio;

  /// Whether mpv was last told to pause, and not by itself.
  bool _pauseAsked = false;
  bool _wasPlaying = false;

  /// Runs while mpv has paused by itself. It does so at the end of a file,
  /// right before it tells of the end: media that played to its end was never
  /// paused, and what follows the end depends on that.
  Timer? _ownPause;

  void _onPlaying(bool playing) {
    _ownPause?.cancel();
    _ownPause = null;
    if (_wasPlaying && !playing && !_pauseAsked && !_ended) {
      _ownPause = Timer(const Duration(milliseconds: 500), () {
        _ownPause = null;
        _sync();
      });
    }
    _wasPlaying = playing;
    _sync();
  }

  void _sync() {
    if (_disposed || _replacing && !_error) return;
    final s = _player.state;
    final status = _error
        ? PlaybackStatus.error
        : _ended
        ? PlaybackStatus.ended
        : !_opened
        ? PlaybackStatus.idle
        : s.playing || _comparing || _ownPause != null
        ? (s.duration == Duration.zero && s.position == Duration.zero
              ? PlaybackStatus.opening
              : PlaybackStatus.playing)
        : PlaybackStatus.paused;
    value = PlayerSnapshot(
      videoOutput: _videoOutput,
      status: status,
      position: s.position,
      duration: s.duration,
      canSeek: _seekable,
      videoSize: s.width != null && s.height != null && s.width! > 0
          ? Size(s.width!.toDouble(), s.height!.toDouble())
          : null,
      isBuffering: s.buffering,
      speed: s.rate,
      volume: s.volume.round(),
      readSpeedMBps:
          status == PlaybackStatus.opening ||
              status == PlaybackStatus.playing ||
              status == PlaybackStatus.paused
          ? _readSpeedMBps
          : null,
    );
    if (_opened && !_seekable) unawaited(_refreshSeekable());
  }

  Future<void> _refreshSeekable() async {
    try {
      final seekable = await getProperty('seekable') == 'yes';
      if (seekable != _seekable && !_disposed) {
        _seekable = seekable;
        _sync();
      }
    } catch (_) {}
  }

  /// Game console music played by FFmpeg's libgme demuxer (package-ffmpeg).
  /// Its probe scores files under 16 KB at 25, below mpv's minimum of 26
  /// (`demuxer-lavf-probescore`), and most such files are that small: the
  /// demuxer is named for these extensions instead. VGZ needs zlib, which
  /// package-ffmpeg's libgme is built without.
  static const gmeExtensions = {
    'nsf', 'nsfe', 'gym', 'spc', 'vgm', 'gbs', 'hes', 'kss', 'sap', 'ay', //
  };

  /// Formats whose FFmpeg probe score sits at or below mpv's minimum of 26
  /// (`demuxer-lavf-probescore`), requiring an explicit `demuxer-lavf-format`.
  static const lavfFormatByExtension = {
    'adp': 'adp',
    'dtk': 'adp',
    // Short elementary HD audio streams can score only 1 during probing.
    // They still decode correctly when the demuxer is selected explicitly.
    'thd': 'truehd',
    'truehd': 'truehd',
    'dts': 'dts',
    'dtshd': 'dts',
    'iamf': 'iamf',
  };

  /// Formats whose FFmpeg demuxer lacks a seek table and overshoots to EOF on
  /// fast/inaccurate seeks; exact (`hr-seek=yes`) seeking decodes to the target.
  static const hrSeekExtensions = {
    'mpc',
    'mpp',
    'mp+',
    'mac',
    'ape',
    'shn',
    'wv',
    'mmf',
    'aa',
  };

  /// Optical disc image extensions that may wrap a DVD-Video (`VIDEO_TS`) or
  /// Blu-ray (`BDMV`) filesystem and should be probed for `dvd://`/`bluray://`.
  static const discImageExtensions = {'iso', 'img', 'nrg', 'bin'};

  /// Resolves a `.strm` pointer file's first non-empty, non-comment line to a
  /// target URI (supports absolute URIs and paths relative to [strmFile]).
  static Uri? resolveStrmContent(String content, {Uri? strmFile}) {
    for (final raw in content.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parsed = Uri.tryParse(line);
      if (parsed != null && parsed.hasScheme && parsed.scheme.length > 1) {
        return parsed;
      }
      if (strmFile != null && strmFile.isScheme('file')) {
        return strmFile.resolveUri(Uri.file(line));
      }
      return Uri.file(line);
    }
    return null;
  }

  /// Resolves an `.asx` XML playlist's first `<ref href="..."/>` entry to a
  /// target URI (supports absolute URIs and paths relative to [asxFile]).
  static Uri? resolveAsxContent(String content, {Uri? asxFile}) {
    final match = RegExp(
      r'''<ref\b[^>]*\bhref\s*=\s*(?:"([^"]+)"|'([^']+)')''',
      caseSensitive: false,
    ).firstMatch(content);
    final href = (match?.group(1) ?? match?.group(2))?.trim();
    if (href == null || href.isEmpty) return null;
    final decoded = href
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
    final parsed = Uri.tryParse(decoded);
    if (parsed != null && parsed.hasScheme && parsed.scheme.length > 1) {
      return parsed;
    }
    if (asxFile != null && asxFile.isScheme('file')) {
      return asxFile.resolveUri(Uri.file(decoded));
    }
    return Uri.file(decoded);
  }

  /// Detects whether an `.iso` image header belongs to a Blu-ray (`bluray`) or
  /// DVD-Video (`dvd`) disc by scanning for BDMV / VIDEO_TS directory or header
  /// markers (ASCII and UTF-16LE/BE). Returns null for non-video data ISOs.
  static String? detectIsoScheme(List<int> header) {
    bool containsAscii(String needle) {
      final bytes = needle.codeUnits;
      if (bytes.isEmpty || header.length < bytes.length) return false;
      outer:
      for (var i = 0; i <= header.length - bytes.length; i++) {
        for (var j = 0; j < bytes.length; j++) {
          if (header[i + j] != bytes[j]) continue outer;
        }
        return true;
      }
      return false;
    }

    bool containsUtf16(String needle) {
      // Matches both UTF-16LE (X 0) and UTF-16BE (0 X) for ASCII characters.
      final units = needle.codeUnits;
      final span = units.length * 2;
      if (units.isEmpty || header.length < span) return false;
      for (final offset in [0, 1]) {
        outer:
        for (var i = 0; i <= header.length - span; i++) {
          for (var j = 0; j < units.length; j++) {
            if (header[i + j * 2 + offset] != units[j] ||
                header[i + j * 2 + (1 - offset)] != 0) {
              continue outer;
            }
          }
          return true;
        }
      }
      return false;
    }

    if (containsAscii('BDMV') ||
        containsUtf16('BDMV') ||
        containsAscii('INDX0200') ||
        containsAscii('INDX0100')) {
      return 'bluray';
    }
    if (containsAscii('VIDEO_TS') ||
        containsUtf16('VIDEO_TS') ||
        containsAscii('DVDVIDEO-VMG')) {
      return 'dvd';
    }
    return null;
  }

  static Future<String?> _detectLocalIsoScheme(Uri uri) async {
    try {
      final file = File.fromUri(uri);
      final raf = await file.open();
      try {
        final len = await raf.length();
        // UDF/ISO-9660 descriptors and root directory entries sit in the first
        // ~2 MB of a disc image.
        final bytes = await raf.read(
          len < 2 * 1024 * 1024 ? len : 2 * 1024 * 1024,
        );
        return detectIsoScheme(bytes);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Resolves a DVD-Video `.ifo` file path (e.g. `.../disc/VIDEO_TS/VIDEO_TS.IFO`)
  /// to the root directory expected by `libdvdread` (`.../disc`).
  static String resolveIfoDirectory(String ifoPath) {
    final parent = File(ifoPath).parent;
    final segments = parent.uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isNotEmpty && segments.last.toLowerCase() == 'video_ts') {
      return Directory(parent.parent.path).path;
    }
    return parent.path;
  }

  /// Parses an unencrypted Harmonix `.mogg` header (version `0x0A` followed by
  /// the little-endian byte offset of the embedded `OggS` stream). Returns null
  /// for encrypted or non-MOGG headers.
  static int? parseMoggOffset(List<int> header) {
    if (header.length < 12) return null;
    int u32(int i) =>
        header[i] |
        (header[i + 1] << 8) |
        (header[i + 2] << 16) |
        (header[i + 3] << 24);
    final version = u32(0);
    final offset = u32(4);
    if (version != 0x0A || offset < 8) return null;
    if (header.length >= offset + 4) {
      if (header[offset] != 0x4F ||
          header[offset + 1] != 0x67 ||
          header[offset + 2] != 0x67 ||
          header[offset + 3] != 0x53) {
        return null;
      }
    }
    return offset;
  }

  /// Builds a 44-byte RIFF/WAVE header wrapping headerless Dialogic OKI ADPCM
  /// (`.vox`) audio (format tag `0x0017`, default 8 kHz mono 4-bit) so FFmpeg's
  /// `adpcm_ima_oki` decoder can open and seek it cleanly.
  static Uint8List buildVoxWavHeader(
    int rawBytes, {
    int sampleRate = 8000,
    int channels = 1,
  }) {
    final data = ByteData(44);
    void writeAscii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    final byteRate = (sampleRate * channels) ~/ 2;
    writeAscii(0, 'RIFF');
    data.setUint32(4, 36 + rawBytes, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 0x0017, Endian.little); // Dialogic OKI ADPCM
    data.setUint16(22, channels, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, byteRate, Endian.little);
    data.setUint16(32, 1, Endian.little);
    data.setUint16(34, 4, Endian.little);
    writeAscii(36, 'data');
    data.setUint32(40, rawBytes, Endian.little);
    return data.buffer.asUint8List();
  }

  static Future<int?> _detectLocalMoggOffset(Uri uri) async {
    try {
      final raf = await File.fromUri(uri).open();
      try {
        final len = await raf.length();
        final bytes = await raf.read(len < 4096 ? len : 4096);
        final offset = parseMoggOffset(bytes);
        if (offset == null || offset >= len) return null;
        if (bytes.length < offset + 4) {
          await raf.setPosition(offset);
          final magic = await raf.read(4);
          if (magic.length < 4 ||
              magic[0] != 0x4F ||
              magic[1] != 0x67 ||
              magic[2] != 0x67 ||
              magic[3] != 0x53) {
            return null;
          }
        }
        return offset;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Discovers consecutive split volume parts (`.001`, `.002`, ...) alongside
  /// [firstPartPath]. Returns an empty list if fewer than 2 parts exist.
  static List<String> discoverSplitParts(
    String firstPartPath, {
    bool Function(String path)? exists,
  }) {
    if (!firstPartPath.toLowerCase().endsWith('.001')) return const [];
    final check = exists ?? (p) => File(p).existsSync();
    if (!check(firstPartPath)) return const [];
    final prefix = firstPartPath.substring(0, firstPartPath.length - 4);
    final parts = <String>[firstPartPath];
    for (var i = 2; i <= 999; i++) {
      final next = '$prefix.${i.toString().padLeft(3, '0')}';
      if (!check(next)) break;
      parts.add(next);
    }
    return parts.length >= 2 ? parts : const [];
  }

  /// Seconds without any data before libmpv gives a connection up. Behind a
  /// server on this device is a slow or distant source, which that server
  /// watches and retries itself; five seconds would cut in on its first try.
  @visibleForTesting
  static int networkTimeoutFor(Uri uri) =>
      const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host) ? 30 : 5;

  @override
  Future<void> open(Uri uri) async {
    _replacing = true;
    _pauseAsked = false;
    _ownPause?.cancel();
    _ownPause = null;
    _ended = false;
    _error = false;
    if (!_disposed) {
      // As media_kit reports it once it forgot the previous media.
      value = PlayerSnapshot(
        status: PlaybackStatus.paused,
        speed: value.speed,
        volume: value.volume,
      );
    }
    try {
      await _open(uri);
    } finally {
      _replacing = false;
      _sync();
    }
  }

  Future<void> _open(Uri uri) async {
    _endComparison();
    // The next video may be HDR.
    if (_activeHighlights) await _changeHighlights(false);
    _videoOutput = const PlayerVideoOutput();
    await _ready;
    _softwareReason.reset();
    final session = ++_session;
    await _loudness.setMedia(null);
    await _volumeLeveling.setOpened(false);
    if (_disposed || session != _session) return;
    _readSpeedMBps = null;
    _opened = true;
    _seekable = false;
    var target = uri;
    final rawName =
        uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    final rawDot = rawName.lastIndexOf('.');
    final rawExt = rawDot <= 0
        ? ''
        : rawName.substring(rawDot + 1).toLowerCase();
    if ((rawExt == 'aax' || rawExt == 'aaxc') &&
        uri.isScheme('file') &&
        await isProtectedAax(File.fromUri(uri))) {
      throw const MediaInputUnsupported(MediaInputProblem.protectedAudio);
    }
    if ((rawExt == 'strm' || rawExt == 'asx') && uri.isScheme('file')) {
      try {
        final content = await File.fromUri(uri).readAsString();
        final resolved = rawExt == 'strm'
            ? resolveStrmContent(content, strmFile: uri)
            : resolveAsxContent(content, asxFile: uri);
        if (resolved != null) target = resolved;
      } catch (_) {}
    }
    final name =
        target.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    final dot = name.lastIndexOf('.');
    final ext = dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
    _matroska = {'mkv', 'mk3d', 'webm'}.contains(ext);
    _embeddedBitmapSelected = false;
    await _splitServer?.close();
    _splitServer = null;
    final previousGcAudio = _gcAudio;
    _gcAudio = null;
    if (previousGcAudio != null) {
      await _player.stop();
      await previousGcAudio.close();
    }
    final previousNmfAudio = _nmfAudio;
    _nmfAudio = null;
    if (previousNmfAudio != null) {
      await _player.stop();
      await previousNmfAudio.close();
    }
    if ({'dsp', 'hps', 'ymf'}.contains(ext) && target.isScheme('file')) {
      final prepared = await GcAudioFile.prepare(File.fromUri(target), ext);
      if (_disposed || session != _session) {
        await prepared.close();
        return;
      }
      _gcAudio = prepared;
      target = _gcAudio!.file.uri;
    }
    if (ext == 'nmf' && target.isScheme('file')) {
      final prepared = await NmfAudioFile.prepare(File.fromUri(target));
      if (_disposed || session != _session) {
        await prepared.close();
        return;
      }
      _nmfAudio = prepared;
      target = prepared.file.uri;
    }
    final lavfFormat = gmeExtensions.contains(ext)
        ? 'libgme'
        : (lavfFormatByExtension[ext] ?? '');
    await setProperty('demuxer-lavf-format', lavfFormat);
    await setProperty('network-timeout', '${networkTimeoutFor(target)}');
    // mpv skips avformat_find_stream_info for MP4 by default. FFmpeg then
    // leaves AVFormatContext.start_time unset for leading empty edit lists:
    // time-pos starts at 5s but seeks below 5s use a zero origin. Probe the
    // streams so mpv rebases both playback and seeking to the same timeline.
    await setProperty(
      'demuxer-lavf-probe-info',
      _lavfProbeInfo ??
          ({'mp4', 'm4v', 'mov', 'qt', 'm4a', '3gp', '3g2'}.contains(ext)
              ? 'yes'
              : 'auto'),
    );
    await setProperty(
      'hr-seek',
      hrSeekExtensions.contains(ext) ? 'yes' : 'default',
    );
    _seekFromStart = ext == 'mmf';
    await setProperty('hr-seek-demuxer-offset', _hrSeekDemuxerOffset);
    if (ext == 'm3u' || ext == 'pls') {
      await setProperty('load-unsafe-playlists', 'yes');
    }
    // Disc stream readers expect a local device/image path, not URL-escaped text.
    String location;
    if ({'bluray', 'dvd'}.contains(target.scheme)) {
      location =
          '${target.scheme}://longest/${target.replace(scheme: 'file').toFilePath()}';
    } else if (ext == 'ifo' && target.isScheme('file')) {
      location = 'dvd://longest/${resolveIfoDirectory(target.toFilePath())}';
    } else if (discImageExtensions.contains(ext) && target.isScheme('file')) {
      final discScheme = await _detectLocalIsoScheme(target);
      location = discScheme != null
          ? '$discScheme://longest/${target.toFilePath()}'
          : target.toString();
    } else if (ext == '001' && target.isScheme('file')) {
      final parts = discoverSplitParts(target.toFilePath());
      if (parts.isNotEmpty) {
        _splitServer = await _SplitVolumeServer.start(parts);
        location = _splitServer!.url.toString();
      } else {
        location = target.toString();
      }
    } else if (ext == 'mogg' && target.isScheme('file')) {
      final offset = await _detectLocalMoggOffset(target);
      if (offset != null) {
        _splitServer = await _SplitVolumeServer.startSlice(
          target.toFilePath(),
          startOffset: offset,
          suffix: '.ogg',
        );
        location = _splitServer!.url.toString();
      } else {
        location = target.toString();
      }
    } else if (ext == 'vox' && target.isScheme('file')) {
      final file = File.fromUri(target);
      if (await file.exists()) {
        final len = await file.length();
        _splitServer = await _SplitVolumeServer.startPrefixed(
          file.path,
          prefix: buildVoxWavHeader(len),
          suffix: '.wav',
        );
        location = _splitServer!.url.toString();
      } else {
        location = target.toString();
      }
    } else {
      location = target.toString();
    }
    // libmpv has no CSS support and would play a scrambled DVD as garbage
    // instead of failing. Report the failure so the router tries libVLC.
    const dvdPrefix = 'dvd://longest/';
    if (Platform.isWindows &&
        location.startsWith(dvdPrefix) &&
        await isScrambledDvd(location.substring(dvdPrefix.length))) {
      if (_disposed || session != _session) return;
      await _player.stop();
      if (_disposed || session != _session) return;
      _error = true;
      _sync();
      return;
    }
    // A DVD starts like in any DVD player: with what the disc plays first,
    // which leads to its menu. One without a menu starts with its film.
    _dvdPath = null;
    if (location.startsWith(dvdPrefix)) {
      final disc = _dvdPath = location.substring(dvdPrefix.length);
      if (await hasDvdMenu(disc)) location = 'dvd://menu/$disc';
      if (_disposed || session != _session) return;
    }
    _enhancementLoad.reset();
    _enhancementResolution = null;
    _enhancementLimit = null;
    _disc = location.startsWith('dvd://') || location.startsWith('bluray://');
    _discMenu = false;
    // A title chosen on the previous disc would override the location.
    await setProperty('options/edition', 'auto');
    await _applyDeinterlace();
    if (_disposed || session != _session) return;
    await _player.open(Media(location));
    if (!_disposed && session == _session) {
      await _volumeLeveling.setOpened(true);
      unawaited(_volumeLeveling.refresh());
    }
    if (!_disposed &&
        session == _session &&
        !_disc &&
        location == target.toString() &&
        const {'file', 'http', 'https'}.contains(target.scheme)) {
      await _loudness.setMedia(target);
      unawaited(_loudness.refresh());
    }
    _sync();
  }

  @override
  Future<void> play() async {
    if (_comparing) return; // Goes on by itself.
    _pauseAsked = false;
    if (_ended) {
      _ended = false;
      await _player.seek(Duration.zero);
    }
    await _player.play();
  }

  @override
  Future<void> pause() {
    _endComparison();
    _pauseAsked = true;
    return _player.pause();
  }

  @override
  Future<void> stop() async {
    _endComparison();
    await _loudness.setMedia(null);
    await _volumeLeveling.setOpened(false);
    await _player.stop();
    _ownPause?.cancel();
    _ownPause = null;
    _opened = false;
    _ended = false;
    _session++;
    _readSpeedMBps = null;
    _videoOutput = const PlayerVideoOutput();
    value = const PlayerSnapshot();
  }

  @override
  Future<void> seek(Duration position) async {
    _ended = false;
    if (_seekFromStart) {
      // Yamaha ADPCM in MMF has no independent packet predictor state.
      // Decode from the beginning so seeking cannot change the waveform.
      await setProperty(
        'hr-seek-demuxer-offset',
        (position.inMicroseconds / Duration.microsecondsPerSecond + 1)
            .toString(),
      );
    } else if (_embeddedBitmapSelected) {
      // Matroska can preroll subtitle packets without decoding all preceding
      // video. TS/DVD need an earlier demux point to recover bitmap decoder
      // state when the target lies in the middle of a long display set.
      if (_matroska) {
        final preroll = double.tryParse(_mkvPrerollSeconds) ?? 1;
        await setProperty(
          'demuxer-mkv-subtitle-preroll-secs',
          (preroll > 15 ? preroll : 15).toString(),
        );
      }
      final configured = double.tryParse(_hrSeekDemuxerOffset) ?? 0;
      await setProperty(
        'hr-seek-demuxer-offset',
        (_matroska || configured > 15 ? configured : 15).toString(),
      );
    } else {
      await setProperty('hr-seek-demuxer-offset', _hrSeekDemuxerOffset);
    }
    await _player.seek(position);
  }

  @override
  Future<void> setSpeed(double speed) => _player.setRate(speed);
  @override
  Future<void> setVolume(int volume) =>
      _player.setVolume(volume.clamp(0, 100).toDouble());

  int? _id(String id) => int.tryParse(id);

  @override
  Future<List<PlayerAudioTrack>> getAudioTracks() async {
    final dvd = await _dvdStreams('audio');
    return [
      for (final t in _player.state.tracks.audio)
        if (_id(t.id) case final id?)
          PlayerAudioTrack(
            id: id,
            name: t.title ?? '',
            language: dvd[id]?.language ?? t.language,
            format: dvd[id]?.format,
          ),
    ];
  }

  @override
  Future<void> setAudioTrack(int id) async {
    final track = _player.state.tracks.audio.firstWhere((t) => t.id == '$id');
    await _loudness.invalidateTrack();
    await _volumeLeveling.invalidateTrack();
    try {
      await _player.setAudioTrack(track);
    } finally {
      unawaited(_loudness.refresh());
      unawaited(_volumeLeveling.refresh());
    }
  }

  @override
  Future<List<PlayerSubtitleTrack>> getSubtitleTracks() async {
    // media_kit's tracks lack the forced flag and the selection; mpv's own
    // track list has both.
    final flags = <int, Map<String, dynamic>>{};
    try {
      final list = jsonDecode(await getProperty('track-list'));
      if (list is List) {
        for (final track in list.whereType<Map<String, dynamic>>()) {
          if (track['type'] == 'sub' && track['id'] is int) {
            flags[track['id'] as int] = track;
          }
        }
      }
    } catch (_) {
      // Flags are a hint; tracks are still listed without them.
    }
    final dvd = await _dvdStreams('sub');
    return [
      for (final t in _player.state.tracks.subtitle)
        if (_id(t.id) case final id?)
          PlayerSubtitleTrack(
            id: id,
            name: t.title ?? '',
            language: dvd[id]?.language ?? t.language,
            isDefault: flags[id]?['default'] as bool? ?? t.isDefault,
            isForced: flags[id]?['forced'] as bool?,
            isSelected: flags[id]?['selected'] as bool?,
          ),
    ];
  }

  @override
  Future<void> setSubtitleTrack(int id) async {
    await _player.setSubtitleTrack(
      _player.state.tracks.subtitle.firstWhere((t) => t.id == '$id'),
    );
    await _updateNativeSubtitleVisibility();
  }

  @override
  Future<void> disableSubtitle() async {
    await _player.setSubtitleTrack(SubtitleTrack.no());
    await _updateNativeSubtitleVisibility();
  }

  @override
  bool get supportsExternalSubtitles => true;
  final List<File> _tempSubtitles = <File>[];

  @override
  Future<void> addExternalSubtitle(Uri file) async {
    final normalized = await _normalizeExternalSubtitle(file);
    await _player.setSubtitleTrack(SubtitleTrack.uri(normalized.toString()));
    await _updateNativeSubtitleVisibility();
  }

  bool _disc = false;

  /// Whether a disc menu is on screen.
  bool _discMenu = false;

  /// The still picture of a menu ends, the menu waits on. The end can be
  /// reported before the menu is, so mpv is asked.
  Future<void> _onDiscCompleted() async {
    final session = _session;
    var menu = _discMenu;
    try {
      menu = menu || await getProperty('disc-menu-active') == 'yes';
    } catch (_) {
      // Without an answer it is the end.
    }
    if (_disposed || session != _session) return;
    if (menu) {
      unawaited(_onDiscMenu(true));
    } else if (_player.state.completed) {
      _ended = true;
    }
    _sync();
  }

  /// Path of the DVD that is playing.
  String? _dvdPath;

  /// What the DVD says about the streams of the title that is playing, by
  /// mpv's track id. Empty for other media.
  Future<Map<int, DvdStream>> _dvdStreams(String type) async {
    final path = _dvdPath;
    if (path == null) return const {};
    try {
      final title = int.parse(await getProperty('current-edition')) + 1;
      final streams = await readDvdStreams(path, title);
      if (streams == null) return const {};
      final tracks = jsonDecode(await getProperty('track-list')) as List;
      return {
        for (final track in tracks.cast<Map<String, dynamic>>())
          if (track
              case {
                'type': final t,
                'id': final int id,
                'src-id': final int source,
              }
              when t == type)
            id: ?streams[source & 0xff],
      };
    } catch (_) {
      return const {};
    }
  }

  /// mpv draws the highlighted button of a menu as part of the selected
  /// subtitle, so the menu needs one that is visible. The menu also chooses
  /// the languages of the film, which mpv only follows while no track was
  /// set by hand; so what was set before the menu ends with it.
  Future<void> _onDiscMenu(bool active) async {
    if (_disposed || !_disc || active == _discMenu) return;
    _discMenu = active;
    _ended = false;
    _sync();
    try {
      if (active) {
        await setProperty('sid', 'auto');
        await setProperty('aid', 'auto');
      }
      await _updateNativeSubtitleVisibility();
    } catch (error) {
      if (!_disposed) debugPrint('Could not show the disc menu: $error');
    }
  }

  /// Local path of the disc folder or image that [uri] may play as a DVD.
  static String? dvdPath(Uri uri) {
    if (uri.isScheme('dvd')) return uri.replace(scheme: 'file').toFilePath();
    if (!uri.isScheme('file')) return null;
    final path = uri.toFilePath();
    final name = path.toLowerCase();
    if (name.endsWith('.ifo')) return resolveIfoDirectory(path);
    return discImageExtensions.contains(name.split('.').last) ? path : null;
  }

  /// Titles from mpv's `edition-list` of a disc. mpv numbers them from 0,
  /// writes the length into the name, and adds the menu at the end.
  @visibleForTesting
  static List<PlayerDiscTitle> discTitles(Object? editions) => [
    if (editions is List)
      for (final edition in editions)
        if (edition case {'id': final int id})
          _discTitle(id, edition['title'] as String? ?? ''),
  ];

  static final _discTitleLength = RegExp(
    r'\((\d+):(\d{2}):(\d{2})(?:\.(\d{3}))?\)\s*$',
  );

  static PlayerDiscTitle _discTitle(int id, String title) {
    if (title == 'Disc Menu') return PlayerDiscTitle(id: id, isMenu: true);
    final length = _discTitleLength.firstMatch(title);
    final name = length == null
        ? title.trim()
        : title.substring(0, length.start).trim();
    return PlayerDiscTitle(
      id: id,
      // "title: 1" only repeats the number.
      name: name.isEmpty || RegExp(r'^title:? *\d+$').hasMatch(name)
          ? null
          : name,
      duration: length == null
          ? Duration.zero
          : Duration(
              hours: int.parse(length[1]!),
              minutes: int.parse(length[2]!),
              seconds: int.parse(length[3]!),
              milliseconds: int.parse(length[4] ?? '0'),
            ),
    );
  }

  @override
  Future<PlayerDiscState?> getDiscState() async {
    if (_disposed || !_opened || !_disc) return null;
    final titles = discTitles(jsonDecode(await getProperty('edition-list')));
    if (titles.isEmpty) return null;
    final menuActive = await getProperty('disc-menu-active') == 'yes';
    // Two discs in a row that start in their menus can look like no change.
    unawaited(_onDiscMenu(menuActive));
    return PlayerDiscState(
      titles: titles,
      // `edition` is the requested title; the disc itself can move on.
      current: int.tryParse(await getProperty('current-edition')),
      menuActive: menuActive,
    );
  }

  @override
  Future<void> setDiscTitle(int id) async {
    final state = await getDiscState();
    if (state == null) throw StateError('No disc is playing');
    _ended = false;
    if (!state.titles.any((title) => title.id == id && title.isMenu)) {
      return setProperty('edition', '$id');
    }
    // Discs can lack either menu, and mpv does not report that.
    for (final menu in ['title-menu', 'menu']) {
      await _native.command(['discnav', menu]);
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (_disposed || !_opened) return;
        if (await getProperty('disc-menu-active') == 'yes') return;
      }
    }
  }

  @override
  Future<void> sendDiscAction(PlayerDiscAction action) =>
      _native.command(['discnav', action.name]);

  @override
  bool get supportsDiscPointer => true;

  @override
  Future<void> sendDiscPointer(Offset position, {bool click = false}) =>
      _native.command([
        'discnav',
        click ? 'mouse-click' : 'mouse-move',
        '${position.dx.clamp(0.0, 1.0)}',
        '${position.dy.clamp(0.0, 1.0)}',
      ]);

  PlayerDeinterlace? _deinterlace;

  @override
  bool get supportsDeinterlace => true;

  @override
  Future<void> setDeinterlace(PlayerDeinterlace mode) async {
    _deinterlace = mode;
    await _ready;
    if (!_disposed) await _applyDeinterlace();
  }

  /// Files can be marked as interlaced by mistake, so without a choice only
  /// discs are deinterlaced.
  Future<void> _applyDeinterlace() =>
      setProperty('deinterlace', switch (_deinterlace) {
        PlayerDeinterlace.on => 'yes',
        PlayerDeinterlace.off => 'no',
        PlayerDeinterlace.auto => 'auto',
        null => _disc ? 'auto' : 'no',
      });

  /// Whether this is a television. Only the app can tell on Android; null
  /// until it does.
  static bool? television;

  /// Only where the shaders and their speed have been tested on a real device.
  /// The iOS simulator draws without a GPU and so without shaders. A test build
  /// opens the other platforms with `OPENPLAYX_TRY_ENHANCEMENT`.
  static bool get enhancementTested =>
      const bool.fromEnvironment('OPENPLAYX_TRY_ENHANCEMENT') ||
      Platform.isIOS ||
      isTvOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  @override
  bool get supportsEnhancement => enhancementTested && !nativeDesktopWindow;

  bool get _noGpu => _video?.softwareRendering ?? false;

  @override
  bool get enhancementAvailable => supportsEnhancement && !_noGpu;

  PlayerEnhancement _enhancement = PlayerEnhancement.off;
  PlayerEnhancement _activeEnhancement = PlayerEnhancement.off;
  final _enhancementLoad = EnhancementLoad();
  Future<void> _enhancementChange = Future.value();
  bool _enhancementBusy = false;

  /// mpv's own values of what an enhancement changes.
  Map<String, String>? _plainPicture;

  @override
  PlayerEnhancement get activeEnhancement => _activeEnhancement;

  PlayerEnhancementLimit? _enhancementLimit;

  @override
  PlayerEnhancementLimit? get enhancementLimit =>
      _noGpu ? PlayerEnhancementLimit.noGpu : _enhancementLimit;

  @override
  Map<String, PlayerEnhancement> get enhancementLimits =>
      _enhancementLoad.limits;

  @override
  void restoreEnhancementLimits(Map<String, PlayerEnhancement> limits) =>
      _enhancementLoad.limits = Map.unmodifiable(limits);

  String? _enhancementResolution;

  @override
  Future<void> retryEnhancement() async {
    if (!supportsEnhancement) return;
    _enhancementLoad.forget(_enhancementResolution);
    notifyListeners();
    await _choosePicture();
  }

  @override
  Future<void> setEnhancement(PlayerEnhancement mode) async {
    if (!supportsEnhancement || mode == _enhancement) return;
    _enhancement = mode;
    _enhancementLoad.reset();
    await _choosePicture();
  }

  @override
  bool get supportsHighlights => _video?.supportsHighlights ?? false;

  bool _highlights = false;
  bool _activeHighlights = false;

  @override
  bool get activeHighlights => _activeHighlights;

  /// Remembered before the output exists: [supportsHighlights] is false then.
  @override
  Future<void> setHighlights(bool enabled) async {
    if (enabled == _highlights) return;
    _highlights = enabled;
    await _choosePicture();
  }

  /// Counts the choices: only the latest is worth a comparison.
  int _pictureChoice = 0;

  Future<void> _choosePicture() async {
    _pictureChoice++;
    unawaited(_releasePicture());
    await _ready;
    await _updateEnhancement(compare: true);
  }

  /// HDR video keeps its own path, and a device that dropped pictures gets
  /// the next lighter mode for the rest of the media.
  /// [compare] shows the change next to the picture before it.
  Future<void> _updateEnhancement({bool compare = false}) async {
    if (_disposed) return;
    var source = 'unknown';
    if ((_enhancement != PlayerEnhancement.off || _highlights) && _opened) {
      try {
        final params = jsonDecode(await getProperty('video-params'));
        if (params is Map<String, dynamic>) {
          source = HdrPolicy.sourceFormat(params);
          _enhancementResolution = enhancementResolution(
            (params['w'] as num?)?.toInt(),
            (params['h'] as num?)?.toInt(),
            double.tryParse(await getProperty('container-fps')),
          );
        }
      } catch (_) {
        // No video yet; [_sampleEnhancement] asks again.
      }
    }
    final session = _session;
    final change = _enhancementChange.then((_) async {
      if (session != _session) return;
      final mode = source == 'SDR' && !_noGpu
          ? _enhancementLoad.limit(_enhancement, _enhancementResolution)
          : PlayerEnhancement.off;
      final limit = mode == _enhancement || source == 'unknown'
          ? null
          : source == 'SDR'
          ? PlayerEnhancementLimit.tooSlow
          : PlayerEnhancementLimit.hdr;
      final highlights = source == 'SDR' && _highlights && supportsHighlights;
      // A mode is never shown as the chosen one and as its replacement: a limit
      // goes before the change, which may take a while to show, and comes
      // after it.
      if (!_disposed && limit == null && _enhancementLimit != null) {
        _enhancementLimit = null;
        notifyListeners();
      }
      if (mode != _activeEnhancement || highlights != _activeHighlights) {
        Future<void> apply() async {
          await _applyEnhancement(mode);
          await _changeHighlights(highlights);
        }

        await (compare ? _comparePicture(apply) : apply());
      }
      if (_disposed || session != _session || limit == _enhancementLimit) {
        return;
      }
      _enhancementLimit = limit;
      notifyListeners();
    });
    _enhancementChange = change.catchError((Object _) {});
    await change;
  }

  final _comparison = PictureComparison();

  /// Playback stands still for a comparison and goes on after it, unless this
  /// is reset. Outside it counts as playing.
  bool _comparing = false;
  bool _nativePicture = false;

  void _endComparison() {
    if (!_comparing) return;
    _comparing = false;
    unawaited(_releasePicture());
    _sync();
  }

  Future<void> _releasePicture() async {
    _comparison.release();
    if (!_nativePicture) return;
    try {
      await _video?.releasePicture();
    } catch (error) {
      debugPrint('Could not release the picture: $error');
    }
  }

  Future<bool> _holdPicture() async {
    final native = await _video?.holdPicture();
    _nativePicture = native != null;
    return native ?? await _comparison.hold();
  }

  /// Runs [change] behind the picture as it was and wipes over to the new
  /// one, both of the same moment of the video.
  Future<void> _comparePicture(Future<void> Function() change) async {
    if (_disposed) return;
    final choice = _pictureChoice, session = _session;
    final playing = _player.state.playing;
    var held = false;
    try {
      if (playing) {
        _comparing = true;
        await _player.pause();
        // The last picture before the pause may still be on its way.
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      held = await _holdPicture();
    } catch (error) {
      debugPrint('Could not compare the picture: $error');
    }
    try {
      await change();
      if (!held || _disposed || session != _session) return;
      // Another way of decoding seeks to the same picture again.
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (_disposed || choice != _pictureChoice || session != _session) {
          return;
        }
        if (i >= 3 && await getProperty('seeking') != 'yes') break;
      }
      await (_nativePicture ? _video!.revealPicture() : _comparison.reveal())
          .timeout(const Duration(seconds: 5));
    } on TimeoutException {
      debugPrint('The picture comparison did not end.');
    } finally {
      if (held) await _releasePicture();
      if (_comparing && !_disposed) {
        if (session == _session) await _player.play();
        _comparing = false;
        _sync();
      }
    }
  }

  Future<void> _changeHighlights(bool on) async {
    if (_disposed || on == _activeHighlights) return;
    _activeHighlights = on;
    try {
      await _video?.setHighlights(on);
    } on MissingPluginException {
      // Platforms such as tvOS do not implement VideoOutput.SetHighlights.
      _activeHighlights = false;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _applyEnhancement(PlayerEnhancement mode) async {
    if (_disposed || mode == _activeEnhancement) return;
    final shaders = await enhancementShaders(mode);
    final plain = _plainPicture ??= {
      for (final name in enhancementOptions(PlayerEnhancement.standard).keys)
        name: await getProperty(name),
      if (Platform.isMacOS || Platform.isAndroid)
        'hwdec': await getProperty('hwdec'),
    };
    if (_disposed) return;
    final on = mode != PlayerEnhancement.off;
    final options = {
      ...plain,
      ...enhancementOptions(mode),
      if (plain['hwdec'] case final hwdec? when on)
        'hwdec': enhancementHwdec(hwdec, Platform.operatingSystem),
      'glsl-shaders': shaderList(shaders),
    };
    for (final MapEntry(:key, :value) in options.entries) {
      if (_disposed) return;
      await setProperty(key, value);
    }
    _activeEnhancement = mode;
    try {
      await _video?.setUpscaling(on);
    } on MissingPluginException {
      // Best effort: platforms without native upscaling still apply shaders.
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _sampleEnhancement() async {
    if (_disposed ||
        !_opened ||
        _enhancementBusy ||
        (_enhancement == PlayerEnhancement.off &&
            _activeEnhancement == PlayerEnhancement.off &&
            !_highlights &&
            !_activeHighlights)) {
      return;
    }
    _enhancementBusy = true;
    final session = _session;
    try {
      if (_activeEnhancement != PlayerEnhancement.off) {
        final dropped = int.tryParse(await getProperty('frame-drop-count'));
        if (_disposed || session != _session) return;
        _enhancementLoad.sample(
          _activeEnhancement,
          _enhancementResolution,
          dropped ?? 0,
          // Faster playback drops pictures on purpose, and so does a system
          // that covers the app or puts it away.
          steady:
              _onScreen &&
              _player.state.playing &&
              !_player.state.buffering &&
              _player.state.rate <= 1,
        );
      }
      await _updateEnhancement();
    } catch (error) {
      debugPrint('Could not update the picture enhancement: $error');
    } finally {
      _enhancementBusy = false;
    }
  }

  /// On a computer a window without the focus is still in view.
  static bool get _onScreen => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    AppLifecycleState.inactive =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux,
    _ => false,
  };

  String? _smoothLibrary;
  bool _smoothChecked = false;
  String? _smoothModel;
  PlayerSmoothMotion _smoothMotion = PlayerSmoothMotion.off;
  Future<void> _smoothChange = Future.value();
  bool _smoothBusy = false;

  /// Checked when first asked, not with every player: it wakes the GPU.
  Future<void> _checkSmoothMotion() async {
    _smoothChecked = true;
    final library = await SmoothMotion.library();
    if (_disposed || library == null || library == _smoothLibrary) return;
    _smoothLibrary = library;
    notifyListeners();
  }

  @override
  bool get supportsSmoothMotion {
    if (!_smoothChecked) unawaited(_checkSmoothMotion());
    return _smoothLibrary != null;
  }

  @override
  PlayerSmoothMotion get smoothMotion => _smoothMotion;

  @override
  Future<void> setSmoothMotion(String? model) {
    final change = _smoothChange.then((_) async {
      if (model == _smoothModel) return;
      await _checkSmoothMotion();
      await _ready;
      final library = _smoothLibrary;
      if (_disposed || library == null) return;
      if (_smoothModel != null) {
        await _native.command(['vf', 'remove', '@${SmoothMotion.label}']);
        _smoothModel = null;
      }
      if (model != null && !_disposed) {
        await _native.command([
          'vf',
          'add',
          SmoothMotion.filter(library, model),
        ]);
        _smoothModel = model;
      }
      _setSmoothMotion(
        _smoothModel == null
            ? PlayerSmoothMotion.off
            : PlayerSmoothMotion.starting,
      );
    });
    _smoothChange = change.catchError((Object _) {});
    return change;
  }

  void _setSmoothMotion(PlayerSmoothMotion status) {
    if (_disposed || status == _smoothMotion) return;
    _smoothMotion = status;
    notifyListeners();
  }

  /// Follows the filter, which starts anew with every media, and rests it
  /// during faster playback: there are frames enough, and less time for more.
  Future<void> _sampleSmoothMotion() async {
    if (_disposed || _smoothBusy || !_opened || _smoothModel == null) return;
    _smoothBusy = true;
    try {
      final status = SmoothMotion.status(
        await getProperty('vf-metadata/${SmoothMotion.label}'),
      );
      if (_disposed || _smoothModel == null || status == null) return;
      final rest = _player.state.rate > 1;
      if (rest != (status == PlayerSmoothMotion.paused)) {
        await _native.command([
          'vf-command',
          SmoothMotion.label,
          'enabled',
          rest ? 'no' : 'yes',
        ]);
      }
      if (_smoothModel == null) return;
      _setSmoothMotion(rest ? PlayerSmoothMotion.paused : status);
    } catch (error) {
      debugPrint('Could not follow the frame interpolation: $error');
    } finally {
      _smoothBusy = false;
    }
  }

  Future<void> _updateNativeSubtitleVisibility() async {
    if (_disposed) return;
    // media_kit's Flutter subtitle overlay handles text, but has no bitmap
    // content to draw. Its default libass=false also disables mpv's native
    // subtitle visibility, silently hiding PGS/VobSub/DVBSub even when decoded.
    final tracks = jsonDecode(await getProperty('track-list')) as List;
    final bitmap = tracks.cast<Map<String, dynamic>>().any(
      (track) =>
          track['type'] == 'sub' &&
          track['selected'] == true &&
          {
            'hdmv_pgs_subtitle',
            'dvd_subtitle',
            'dvb_subtitle',
            'xsub',
          }.contains(track['codec']),
    );
    _embeddedBitmapSelected =
        bitmap &&
        tracks.cast<Map<String, dynamic>>().any(
          (track) =>
              track['type'] == 'sub' &&
              track['selected'] == true &&
              track['external'] != true,
        );
    if (!_disposed) {
      await setProperty(
        'sub-visibility',
        (bitmap ||
                _discMenu ||
                _experimentalMacOSSurface != null ||
                nativeDesktopWindow)
            ? 'yes'
            : 'no',
      );
      // A cached seek can bypass the demuxer's subtitle preroll and flush the
      // bitmap decoder without replaying its palette/object/display packets.
      await setProperty(
        'demuxer-seekable-cache',
        _embeddedBitmapSelected ? 'no' : _seekableCacheOption,
      );
      if (!_embeddedBitmapSelected) {
        await setProperty(
          'demuxer-mkv-subtitle-preroll-secs',
          _mkvPrerollSeconds,
        );
      }
    }
  }

  static const _textSubtitleExts = {
    'srt',
    'ass',
    'ssa',
    'vtt',
    'sami',
    'smi',
    'sub',
    'sbv',
    'lrc',
    'txt',
    'scc',
    'ttml',
    'dfxp',
  };

  /// libmpv on Android/Windows is built without iconv/uchardet, so non-UTF-8
  /// external text subtitles (GB18030/GBK, UTF-16LE/BE) either render as
  /// mojibake or fail to load. Detect & transcode them to a temp UTF-8 file.
  Future<Uri> _normalizeExternalSubtitle(Uri uri) async {
    if (!uri.isScheme('file')) return uri;
    final path = uri.toFilePath();
    final dot = path.lastIndexOf('.');
    if (dot < 0) return uri;
    final ext = path.substring(dot + 1).toLowerCase();
    if (ext == 'sup') {
      return _normalizeExternalPgsSup(path, uri);
    }
    if (!_textSubtitleExts.contains(ext)) return uri;
    final isTtml = ext == 'ttml' || ext == 'dfxp';
    try {
      final src = File(path);
      if (!await src.exists()) return uri;
      final length = await src.length();
      if (length == 0 || length > 20 * 1024 * 1024) return uri;
      final bytes = await src.readAsBytes();
      // Skip binary VobSub .sub (MPEG-PS pack header 00 00 01 BA).
      if (ext == 'sub' &&
          bytes.length >= 4 &&
          bytes[0] == 0x00 &&
          bytes[1] == 0x00 &&
          bytes[2] == 0x01 &&
          bytes[3] == 0xBA) {
        return uri;
      }

      String? decoded;
      // 1. UTF-16 BOM
      if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
        decoded = _decodeUtf16(bytes.sublist(2), Endian.little);
      } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
        decoded = _decodeUtf16(bytes.sublist(2), Endian.big);
      } else if (bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF) {
        if (!isTtml) return uri; // Already UTF-8 with BOM
        decoded = utf8.decode(bytes.sublist(3));
      } else {
        // 2. BOM-less UTF-16LE / UTF-16BE heuristic (ASCII timestamps have 0x00 high bytes)
        final sampleLen = bytes.length < 512 ? bytes.length : 512;
        if (bytes.length.isEven && sampleLen >= 8) {
          var zeroEven = 0, zeroOdd = 0;
          final pairs = sampleLen ~/ 2;
          for (var i = 0; i < pairs; i++) {
            if (bytes[i * 2] == 0) zeroEven++;
            if (bytes[i * 2 + 1] == 0) zeroOdd++;
          }
          if (zeroOdd >= pairs * 0.25 && zeroEven < pairs * 0.05) {
            decoded = _decodeUtf16(bytes, Endian.little);
          } else if (zeroEven >= pairs * 0.25 && zeroOdd < pairs * 0.05) {
            decoded = _decodeUtf16(bytes, Endian.big);
          }
        }
        // 3. Valid UTF-8 needs no transcoding
        if (decoded == null) {
          try {
            final text = utf8.decode(bytes, allowMalformed: false);
            if (!isTtml) return uri;
            decoded = text;
          } on FormatException {
            // 4. Non-UTF-8 8-bit encoding: try GBK/GB18030 first, then charset detector
            try {
              decoded = gbk.decode(bytes, allowMalformed: false);
            } catch (_) {
              final enc = Charset.detect(bytes);
              decoded = enc != null
                  ? enc.decode(bytes)
                  : gbk.decode(bytes, allowMalformed: true);
            }
          }
        }
      }

      if (isTtml) decoded = ttmlToWebVtt(decoded);
      final tmpDir = await Directory.systemTemp.createTemp('opx-sub-utf8-');
      final out = File('${tmpDir.path}/normalized.${isTtml ? 'vtt' : ext}');
      await out.writeAsBytes(utf8.encode(decoded), flush: true);
      _tempSubtitles.add(out);
      return out.uri;
    } catch (_) {
      return uri;
    }
  }

  /// Coalesces raw Blu-ray PGS (`.sup`) segments into one Matroska block per
  /// display set so libmpv backward seeks do not land on trailing `END` packets.
  Future<Uri> _normalizeExternalPgsSup(String path, Uri uri) async {
    try {
      final src = File(path);
      if (!await src.exists()) return uri;
      final length = await src.length();
      if (length == 0 || length > 64 * 1024 * 1024) return uri;
      final mks = pgsSupToMks(await src.readAsBytes());
      if (mks == null) return uri;
      final tmpDir = await Directory.systemTemp.createTemp('opx-sub-pgs-');
      final out = File('${tmpDir.path}/normalized.mks');
      await out.writeAsBytes(mks, flush: true);
      _tempSubtitles.add(out);
      return out.uri;
    } catch (_) {
      return uri;
    }
  }

  static String _decodeUtf16(Uint8List bytes, Endian endian) {
    final len = bytes.length ~/ 2;
    final data = ByteData.sublistView(bytes);
    final units = Uint16List(len);
    for (var i = 0; i < len; i++) {
      units[i] = data.getUint16(i * 2, endian);
    }
    return String.fromCharCodes(units);
  }

  @override
  bool get supportsDelays => true;
  @override
  bool get supportsSnapshot => true;
  @override
  bool get supportsMediaInfo => true;
  @override
  Future<void> setAudioDelay(Duration delay) =>
      setProperty('audio-delay', (delay.inMicroseconds / 1e6).toString());
  @override
  Future<void> setSubtitleDelay(Duration delay) =>
      setProperty('sub-delay', (delay.inMicroseconds / 1e6).toString());

  /// Saves the picture as mpv draws it, at the size of its output: Flutter
  /// cannot read a native surface.
  @visibleForTesting
  Future<void> saveWindow(String path) =>
      _native.command(['screenshot-to-file', path, 'window']);

  /// Exact seeks in 4K AV1 take 2 to 3 seconds on phones.
  static const _snapshotWait = Duration(seconds: 5);

  @override
  Future<Uint8List> takeSnapshot({bool includeSubtitles = false}) async {
    // mpv holds no frame while it seeks or gets a new video output, as Android
    // does shortly after opening: wait for the picture to come back.
    final waited = Stopwatch()..start();
    final session = _session;
    while (true) {
      final png = await _player.screenshot(
        format: 'image/png',
        includeLibassSubtitles: includeSubtitles,
      );
      if (png != null) return png;
      if (value.videoSize == null || waited.elapsed >= _snapshotWait) {
        throw StateError('No video frame to snapshot');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (_disposed || session != _session) {
        throw StateError('Media closed before the snapshot');
      }
    }
  }

  @override
  Future<PlayerMediaInfo> getMediaInfo() async {
    final list = jsonDecode(await getProperty('track-list')) as List;
    return PlayerMediaInfo(
      title: await getProperty('media-title'),
      tracks: [
        for (final t in list.cast<Map<String, dynamic>>())
          PlayerTrackInfo(
            type: switch (t['type']) {
              'video' => 'video',
              'audio' => 'audio',
              'sub' => 'subtitle',
              _ => 'unknown',
            },
            codec: t['codec'] as String?,
            language: t['lang'] as String?,
            bitrate: (t['demux-bitrate'] as num?)?.toInt(),
            width: (t['demux-w'] as num?)?.toInt(),
            height: (t['demux-h'] as num?)?.toInt(),
            channels: (t['demux-channel-count'] as num?)?.toInt(),
            sampleRate: (t['demux-samplerate'] as num?)?.toInt(),
          ),
      ],
    );
  }

  /// mpv has no libVLC-style decoder counters. Pictures: frames presented
  /// (estimated frame number) and dropped by decoder or output; audio buffer
  /// counters stay 0 (audio is checked with [audioLevels] instead).
  @override
  Future<PlayerStats?> getStats() async {
    Future<int> prop(String name) async =>
        int.tryParse(await getProperty(name)) ?? 0;
    var frame = await prop('estimated-frame-number');
    if (frame == 0) {
      // Containers without a frame rate (Ogg): time × filter-chain fps.
      final time = double.tryParse(await getProperty('time-pos')) ?? 0;
      final fps = double.tryParse(await getProperty('estimated-vf-fps')) ?? 0;
      frame = (time * fps).round();
    }
    final dropped =
        await prop('frame-drop-count') + await prop('decoder-frame-drop-count');
    bool? hardwareDecoding;
    String? hardwareDecoder;
    if ((_player.state.width ?? 0) > 0 && (_player.state.height ?? 0) > 0) {
      try {
        // `hwdec` is only a preference. `hwdec-current` reports what the
        // decoder actually selected, including a fallback to software.
        final current = (await getProperty('hwdec-current')).trim();
        if (current == 'no') {
          hardwareDecoding = false;
        } else if (current.isNotEmpty && current != 'auto') {
          hardwareDecoding = true;
          hardwareDecoder = current;
        }
      } catch (_) {
        // Optional diagnostics must not hide the existing frame counters.
      }
    }
    return PlayerStats(
      hardwareDecoding: hardwareDecoding,
      hardwareDecoder: hardwareDecoder,
      softwareDecodingReason: hardwareDecoding == false
          ? _softwareReason.value
          : null,
      enhancementLayer: await readEnhancementLayer(getProperty),
      decodedVideo: frame + dropped,
      displayedPictures: frame,
      lostPictures: dropped,
    );
  }

  /// mpv property access that never waits for mpv on Flutter's platform
  /// thread. mpv's core can be busy for seconds, for example starting a video
  /// output, and its render worker can need that thread to deliver a frame.
  /// Not for mpv hooks and property observers: the reply comes after them.
  Future<String> getProperty(String name) =>
      _native.getProperty(name, nonBlocking: true);
  Future<void> setProperty(String name, String value) async {
    if (_disposed) return;
    await _native.setProperty(name, value, nonBlocking: true);
  }

  static const _inversionFilter = '@openplayx-color-invert';
  bool _colorsInverted = false;

  /// The hwdec to go back to once the filter is gone.
  String? _hwdecBeforeInversion;

  bool get colorsInverted => _colorsInverted;

  Future<void> setColorsInverted(bool inverted) async {
    if (inverted == _colorsInverted) return;
    // The filter works in memory, where iOS's zero-copy pictures never are.
    if (inverted && Platform.isIOS && _hwdecBeforeInversion == null) {
      _hwdecBeforeInversion = await getProperty('hwdec');
      await setProperty('hwdec', 'videotoolbox-copy');
    }
    // Use a labeled filter so toggling it preserves the rest of the chain.
    await _native.command([
      'vf',
      inverted ? 'add' : 'remove',
      inverted ? '$_inversionFilter:lavfi=[negate]' : _inversionFilter,
    ]);
    final filters = await getProperty('vf');
    _colorsInverted = filters.contains('$_inversionFilter:');
    if (!_colorsInverted && _hwdecBeforeInversion != null) {
      await setProperty('hwdec', _hwdecBeforeInversion!);
      _hwdecBeforeInversion = null;
    }
    if (_colorsInverted != inverted) {
      throw StateError('Could not change the mpv color inversion filter');
    }
  }

  @override
  bool get supportsPictureInPictureOutput =>
      !isTvOS && _experimentalMacOSSurface == null && !nativeDesktopWindow;
  @override
  Future<int?> pictureInPictureHandle() => _player.handle;

  /// Text subtitles are drawn by [SubtitleOverlay]; mpv draws bitmap ones
  /// (and all of them on the experimental surface), so both get the scale.
  final _subtitleScale = ValueNotifier<double>(1);

  @override
  bool get supportsSubtitleScale => true;

  @override
  Future<void> setSubtitleScale(double scale) async {
    if (_disposed) return;
    _subtitleScale.value = scale;
    await setProperty('sub-scale', scale.toString());
  }

  @override
  Widget buildVideo() => nativeDesktopWindow
      ? Builder(
          builder: (context) => ColoredBox(
            color: const Color(0xFF000000),
            child: Center(
              child: Text(
                Localizations.maybeLocaleOf(context)?.languageCode == 'zh'
                    ? '视频正在独立原生窗口播放'
                    : 'Playing in the native video window',
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Color(0xFFFFFFFF)),
              ),
            ),
          ),
        )
      : _experimentalMacOSSurface?.buildView() ??
            Stack(
              fit: StackFit.expand,
              // Subtitles may reach beyond a small picture in a larger view.
              clipBehavior: Clip.none,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    _video!.setDisplaySize(
                      box.biggest *
                          (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1),
                    );
                    return PictureComparisonView(
                      comparison: _comparison,
                      child: Video(
                        controller: _video,
                        controls: null,
                        fill: const Color(0xFF000000),
                        // The app decides about background playback itself:
                        // phones pause when hidden, but not while the video
                        // plays in PiP.
                        pauseUponEnteringBackgroundMode: false,
                        subtitleViewConfiguration:
                            const SubtitleViewConfiguration(visible: false),
                      ),
                    );
                  },
                ),
                _buildSubtitles(),
              ],
            );

  Widget _buildSubtitles() => StreamBuilder<List<String>>(
    stream: _player.stream.subtitle,
    initialData: _player.state.subtitle,
    builder: (context, subtitle) => ListenableBuilder(
      listenable: Listenable.merge([this, _subtitleScale]),
      builder: (context, _) => SubtitleOverlay(
        text: (subtitle.data ?? const []).join('\n'),
        videoSize: value.videoSize,
        scale: _subtitleScale.value,
      ),
    ),
  );

  Future<void>? _closing;

  @override
  Future<void> close() {
    dispose();
    return _closing ?? Future.value();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ownPause?.cancel();
    _statsTimer.cancel();
    unawaited(_splitServer?.close());
    _splitServer = null;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    for (final f in _tempSubtitles) {
      unawaited(f.parent.delete(recursive: true).catchError((_) => f.parent));
    }
    _tempSubtitles.clear();
    _closing = () async {
      await _loudness.dispose();
      await _volumeLeveling.dispose();
      await _player.dispose();
      await _gcAudio?.close();
      _gcAudio = null;
      await _nmfAudio?.close();
      _nmfAudio = null;
      await _experimentalMacOSSurface?.dispose();
    }();
    unawaited(
      _closing!.catchError((Object error) {
        debugPrint("Could not close mpv: $error");
      }),
    );
    super.dispose();
  }
}

/// Ephemeral loopback HTTP range server that serves virtual byte streams
/// (split `.001/.002/...` volumes, `.mogg` Ogg slices, or `.vox` with a WAV
/// header) without copying media files to disk.
class _SplitVolumeServer {
  _SplitVolumeServer._(
    this._server,
    this._parts,
    this._partOffsets,
    this._lengths,
    this._prefix,
    this._total,
    this.url,
  );

  final HttpServer _server;
  final List<File> _parts;
  final List<int> _partOffsets;
  final List<int> _lengths;
  final Uint8List _prefix;
  final int _total;
  final Uri url;

  static Future<_SplitVolumeServer> start(List<String> paths) async {
    final files = paths.map(File.new).toList(growable: false);
    final offsets = List<int>.filled(files.length, 0);
    final lengths = <int>[];
    var total = 0;
    for (final f in files) {
      final len = await f.length();
      lengths.add(len);
      total += len;
    }
    // Preserve inner extension when present (e.g. movie.mkv.001 -> /stream.mkv).
    final firstName = files.first.uri.pathSegments.last;
    final stem = firstName.substring(0, firstName.length - 4);
    final innerDot = stem.lastIndexOf('.');
    final suffix = innerDot > 0 ? stem.substring(innerDot) : '';
    return _bind(files, offsets, lengths, Uint8List(0), total, suffix);
  }

  static Future<_SplitVolumeServer> startSlice(
    String path, {
    required int startOffset,
    required String suffix,
  }) async {
    final file = File(path);
    final len = await file.length();
    final sliceLen = (len - startOffset).clamp(0, len);
    return _bind(
      [file],
      [startOffset],
      [sliceLen],
      Uint8List(0),
      sliceLen,
      suffix,
    );
  }

  static Future<_SplitVolumeServer> startPrefixed(
    String path, {
    required Uint8List prefix,
    required String suffix,
  }) async {
    final file = File(path);
    final len = await file.length();
    return _bind([file], [0], [len], prefix, prefix.length + len, suffix);
  }

  static Future<_SplitVolumeServer> _bind(
    List<File> files,
    List<int> partOffsets,
    List<int> lengths,
    Uint8List prefix,
    int total,
    String suffix,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = Uri.parse('http://127.0.0.1:${server.port}/stream$suffix');
    final instance = _SplitVolumeServer._(
      server,
      files,
      partOffsets,
      lengths,
      prefix,
      total,
      url,
    );
    unawaited(instance._serve());
    return instance;
  }

  Future<void> _serve() async {
    await for (final req in _server) {
      final res = req.response;
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.contentType = ContentType.binary;
      var start = 0;
      var end = _total - 1;
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final spec = rangeHeader.substring(6).split(',').first.trim();
        final dash = spec.indexOf('-');
        if (dash >= 0) {
          final a = spec.substring(0, dash).trim();
          final b = spec.substring(dash + 1).trim();
          if (a.isNotEmpty) start = int.tryParse(a) ?? 0;
          if (b.isNotEmpty) end = int.tryParse(b) ?? (_total - 1);
          if (a.isEmpty && b.isNotEmpty) {
            final suffixLen = int.tryParse(b) ?? 0;
            start = (_total - suffixLen).clamp(0, _total - 1);
            end = _total - 1;
          }
        }
        if (start >= _total || start > end) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$_total');
          await res.close();
          continue;
        }
        end = end.clamp(start, _total - 1);
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$_total',
        );
      } else {
        res.statusCode = HttpStatus.ok;
      }
      final count = end - start + 1;
      res.headers.contentLength = count;
      if (req.method == 'HEAD') {
        await res.close();
        continue;
      }
      try {
        var remaining = count;
        var pos = start;
        var offset = 0;
        if (_prefix.isNotEmpty) {
          if (pos < _prefix.length) {
            final take = (_prefix.length - pos) < remaining
                ? (_prefix.length - pos)
                : remaining;
            res.add(_prefix.sublist(pos, pos + take));
            pos += take;
            remaining -= take;
          }
          offset += _prefix.length;
        }
        for (var i = 0; i < _parts.length && remaining > 0; i++) {
          final len = _lengths[i];
          if (pos >= offset + len) {
            offset += len;
            continue;
          }
          final localStart = _partOffsets[i] + (pos - offset);
          final take = (len - (pos - offset)) < remaining
              ? (len - (pos - offset))
              : remaining;
          await res.addStream(
            _parts[i].openRead(localStart, localStart + take),
          );
          pos += take;
          remaining -= take;
          offset += len;
        }
      } catch (_) {
        // Client closed connection early (e.g. during seek or probe).
      } finally {
        try {
          await res.close();
        } catch (_) {}
      }
    }
  }

  Future<void> close() => _server.close(force: true);
}
