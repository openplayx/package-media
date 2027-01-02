import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Engine stand-in: records calls; [failOpen] reports an error on open,
/// [gaveUp] reports that status instead (opening first) without playing.
class _FakeEngine extends PlayerBackend {
  _FakeEngine(
    this.name, {
    this.failOpen = false,
    this.gaveUp,
    this.failsOn,
    this.afterFailure = const [],
  });
  final String name;
  final bool failOpen;
  final PlaybackStatus? gaveUp;

  /// Reported once more after a failure, before [open] returns.
  final List<PlaybackStatus> afterFailure;

  /// When set, failures apply only to URIs containing it.
  final String? failsOn;
  final calls = <String>[];
  bool disposed = false;

  @override
  Future<void> open(Uri uri) async {
    calls.add('open $uri');
    final fails = failsOn == null || uri.toString().contains(failsOn!);
    final failNow = failOpen && fails;
    if (gaveUp != null && fails) {
      value = const PlayerSnapshot(status: PlaybackStatus.opening);
      value = PlayerSnapshot(status: gaveUp!);
      return;
    }
    value = PlayerSnapshot(
      status: failNow ? PlaybackStatus.error : PlaybackStatus.playing,
      position: failNow ? Duration.zero : const Duration(milliseconds: 40),
    );
    if (!failNow) return;
    for (final status in afterFailure) {
      value = PlayerSnapshot(status: status, volume: calls.length);
      await null;
    }
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> seek(Duration position) async => calls.add('seek $position');
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> setVolume(int volume) async => calls.add('volume $volume');
  @override
  Future<List<PlayerAudioTrack>> getAudioTracks() async => const [];
  @override
  Future<void> setAudioTrack(int id) async {}
  @override
  Future<List<PlayerSubtitleTrack>> getSubtitleTracks() async => const [];
  @override
  Future<void> setSubtitleTrack(int id) async {}
  @override
  Future<void> disableSubtitle() async {}
  @override
  Future<List<PlayerChapter>> getChapters() async => [
    PlayerChapter(Duration.zero, name),
  ];
  @override
  Future<PlayerDiscState?> getDiscState() async => const PlayerDiscState(
    titles: [PlayerDiscTitle(id: 0, isMenu: true)],
    current: 0,
    menuActive: true,
  );
  @override
  Future<void> setDiscTitle(int id) async => calls.add('title $id');
  @override
  Future<void> sendDiscAction(PlayerDiscAction action) async =>
      calls.add('disc ${action.name}');
  @override
  bool get supportsDiscPointer => true;
  @override
  Future<void> sendDiscPointer(Offset position, {bool click = false}) async =>
      calls.add('pointer ${position.dx} ${position.dy} $click');
  @override
  bool get supportsDeinterlace => true;
  @override
  Future<void> setDeinterlace(PlayerDeinterlace mode) async =>
      calls.add('deinterlace ${mode.name}');
  @override
  bool get supportsEnhancement => name == 'mpv';

  /// Whether the CPU draws the video.
  bool noGpu = false;
  @override
  bool get enhancementAvailable => supportsEnhancement && !noGpu;
  @override
  Map<String, PlayerEnhancement> enhancementLimits = const {};
  @override
  void restoreEnhancementLimits(Map<String, PlayerEnhancement> limits) =>
      enhancementLimits = limits;
  @override
  Future<void> setEnhancement(PlayerEnhancement mode) async =>
      calls.add('enhancement ${mode.name}');
  @override
  Future<void> setHighlights(bool enabled) async =>
      calls.add('highlights $enabled');

  /// As the macOS engine, which knows only once it has opened media.
  @override
  bool get supportsVolumeLeveling => calls.any((c) => c.startsWith('open'));
  @override
  Future<void> setVolumeLeveling(PlayerVolumeLeveling mode) async =>
      calls.add('leveling ${mode.name}');
  @override
  Widget buildVideo() => Text(name, textDirection: TextDirection.ltr);
  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

void main() {
  const both = EngineRouter(available: {MediaEngine.mpv, MediaEngine.vlc});

  group('EngineRouter', () {
    test('libmpv by default, tracker modules included', () {
      expect(both.engineFor(Uri.file('/m/a.mkv')), MediaEngine.mpv);
      expect(both.engineFor(Uri.file('/m/b.thd')), MediaEngine.mpv);
      expect(both.engineFor(Uri.file('/m/tone.MOD')), MediaEngine.mpv);
      expect(both.engineFor(Uri.file('/m/song.nsf')), MediaEngine.mpv);
      expect(both.engineFor(Uri.parse('http://h/stream')), MediaEngine.mpv);
    });

    test('byExtension overrides the default engine', () {
      const custom = EngineRouter(
        available: {MediaEngine.mpv, MediaEngine.vlc},
        byExtension: {'xm': MediaEngine.vlc},
      );
      expect(custom.engineFor(Uri.file('/m/song.XM')), MediaEngine.vlc);
      expect(
        custom.engineFor(Uri.parse('http://h/x/a.xm?token=1')),
        MediaEngine.vlc,
      );
      expect(custom.engineFor(Uri.file('/m/a.mkv')), MediaEngine.mpv);
    });

    test('libVLC only where libmpv is not built', () {
      const vlcOnly = EngineRouter(available: {MediaEngine.vlc});
      expect(vlcOnly.engineFor(Uri.file('/m/a.mkv')), MediaEngine.vlc);
      expect(vlcOnly.fallbackFor(MediaEngine.vlc), isNull);
      expect(both.fallbackFor(MediaEngine.mpv), MediaEngine.vlc);
      expect(both.fallbackFor(MediaEngine.vlc), MediaEngine.mpv);
    });

    test('extensionOf', () {
      expect(EngineRouter.extensionOf(Uri.file('/a/b.c.MP4')), 'mp4');
      expect(EngineRouter.extensionOf(Uri.file('/a/.hidden')), '');
      expect(EngineRouter.extensionOf(Uri.parse('http://h/')), '');
    });

    test('desktop disc URIs use the native mpv readers', () {
      expect(
        both.engineFor(Uri.parse('bluray:///movies/disc')),
        MediaEngine.mpv,
      );
      expect(both.engineFor(Uri.parse('dvd:///movies/disc')), MediaEngine.mpv);
    });

    test('MpvBackend.resolveStrmContent resolves URLs and relative paths', () {
      expect(
        MpvBackend.resolveStrmContent(
          '# comment\n\nhttps://example.com/movie.mp4\n',
        ),
        Uri.parse('https://example.com/movie.mp4'),
      );
      expect(
        MpvBackend.resolveStrmContent(
          '../common/baseline.mp4\n',
          strmFile: Uri.file('/tmp/ref/test.strm'),
        ),
        Uri.file('/tmp/common/baseline.mp4'),
      );
      expect(MpvBackend.resolveStrmContent('# only comments\n  '), isNull);
    });

    test('MpvBackend.resolveAsxContent resolves <ref href> URLs and relative paths', () {
      expect(
        MpvBackend.resolveAsxContent(
          '<ASX version="3.0"><ENTRY><REF HREF="https://example.com/a.mp4?x=1&amp;y=2"/></ENTRY></ASX>',
        ),
        Uri.parse('https://example.com/a.mp4?x=1&y=2'),
      );
      expect(
        MpvBackend.resolveAsxContent(
          "<asx><entry><ref href='../common/baseline.mp4'/></entry></asx>",
          asxFile: Uri.file('/tmp/ref/test.asx'),
        ),
        Uri.file('/tmp/common/baseline.mp4'),
      );
      expect(MpvBackend.resolveAsxContent('<asx></asx>'), isNull);
    });

    test(
      'MpvBackend.detectIsoScheme identifies DVD, Blu-ray, and data ISOs',
      () {
        expect(MpvBackend.detectIsoScheme('...BDMV...'.codeUnits), 'bluray');
        expect(
          MpvBackend.detectIsoScheme([0, 0x42, 0, 0x44, 0, 0x4d, 0, 0x56, 0]),
          'bluray',
        );
        expect(MpvBackend.detectIsoScheme('...VIDEO_TS...'.codeUnits), 'dvd');
        expect(MpvBackend.detectIsoScheme('plain data iso'.codeUnits), isNull);
      },
    );

    test('MpvBackend.resolveIfoDirectory strips VIDEO_TS parent', () {
      expect(
        MpvBackend.resolveIfoDirectory('/movies/disc/VIDEO_TS/VIDEO_TS.IFO'),
        '/movies/disc',
      );
      expect(
        MpvBackend.resolveIfoDirectory('/movies/disc/VTS_01_0.IFO'),
        '/movies/disc',
      );
    });

    test(
      'MpvBackend.discoverSplitParts finds consecutive .001/.002 volumes',
      () {
        final existing = {
          '/tmp/clip.mkv.001',
          '/tmp/clip.mkv.002',
          '/tmp/clip.mkv.003',
        };
        expect(
          MpvBackend.discoverSplitParts(
            '/tmp/clip.mkv.001',
            exists: existing.contains,
          ),
          ['/tmp/clip.mkv.001', '/tmp/clip.mkv.002', '/tmp/clip.mkv.003'],
        );
        expect(
          MpvBackend.discoverSplitParts(
            '/tmp/solo.001',
            exists: (p) => p == '/tmp/solo.001',
          ),
          isEmpty,
        );
      },
    );
  });

  group('RoutedPlayerBackend', () {
    late List<_FakeEngine> created;
    RoutedPlayerBackend routed({
      EngineRouter router = both,
      bool mpvFails = false,
      bool vlcFails = false,
      PlaybackStatus? vlcGivesUp,
      String? failsOn,
    }) {
      created = [];
      return RoutedPlayerBackend(
        router: router,
        createMpv: () {
          final e = _FakeEngine('mpv', failOpen: mpvFails, failsOn: failsOn);
          created.add(e);
          return e;
        },
        createVlc: () {
          final e = _FakeEngine(
            'vlc',
            failOpen: vlcFails,
            gaveUp: vlcGivesUp,
            failsOn: failsOn,
          );
          created.add(e);
          return e;
        },
      );
    }

    test('opens with the routed engine and forwards calls', () async {
      final b = routed();
      await b.open(Uri.file('/m/a.mkv'));
      expect(b.engine, MediaEngine.mpv);
      expect(b.value.status, PlaybackStatus.playing);
      await b.seek(const Duration(seconds: 2));
      await b.setVolume(30);
      expect(created.single.calls, [
        'open file:///m/a.mkv',
        'seek 0:00:02.000000',
        'volume 30',
      ]);
      await b.close();
      expect(created.single.disposed, isTrue);
    });

    test('a newer queued open supersedes the stale URI', () async {
      final b = routed();
      final stale = b.open(Uri.file('/m/stale.mkv'));
      final latest = b.open(Uri.file('/m/latest.mkv'));
      await Future.wait([stale, latest]);
      expect(created.single.calls, ['open file:///m/latest.mkv']);
      await b.close();
    });

    test('closing cancels a queued open without creating an engine', () async {
      final b = routed();
      final opening = b.open(Uri.file('/m/stale.mkv'));
      await b.close();
      await opening;
      expect(created, isEmpty);
    });

    test('switches engines between media and disposes the old one', () async {
      final b = routed(
        router: const EngineRouter(
          available: {MediaEngine.mpv, MediaEngine.vlc},
          byExtension: {'vlconly': MediaEngine.vlc},
        ),
      );
      await b.open(Uri.file('/m/a.mkv'));
      await b.open(Uri.file('/m/b.vlconly'));
      expect(b.engine, MediaEngine.vlc);
      expect(created.map((e) => e.name), ['mpv', 'vlc']);
      expect(created.first.disposed, isTrue);
      await b.open(Uri.file('/m/c.vlconly'));
      expect(created.length, 2, reason: 'same engine is reused');
      b.dispose();
    });

    test('falls back to the other engine when opening fails', () async {
      final b = routed(mpvFails: true);
      await b.open(Uri.file('/m/a.ast'));
      await pumpEventQueue();
      expect(b.engine, MediaEngine.vlc);
      expect(b.fellBack, isTrue);
      expect(b.value.status, PlaybackStatus.playing);
      expect(created.last.calls, ['open file:///m/a.ast']);
      b.dispose();
    });

    test(
      'late reports of the failed engine are not those of the other',
      () async {
        final b = RoutedPlayerBackend(
          router: both,
          createMpv: () => _FakeEngine(
            'mpv',
            failOpen: true,
            afterFailure: [
              PlaybackStatus.error,
              PlaybackStatus.opening,
              PlaybackStatus.idle,
            ],
          ),
          createVlc: () => _FakeEngine('vlc'),
        );
        final seen = <PlaybackStatus>[];
        b.addListener(() => seen.add(b.value.status));
        await b.open(Uri.file('/m/scrambled.iso'));
        await pumpEventQueue();
        expect(b.engine, MediaEngine.vlc);
        expect(seen, isNot(contains(PlaybackStatus.error)));
        expect(b.value.status, PlaybackStatus.playing);
        b.dispose();
      },
    );

    test(
      'reports the error when both engines fail (one fallback only)',
      () async {
        final b = routed(mpvFails: true, vlcFails: true);
        await b.open(Uri.file('/m/a.asx'));
        await pumpEventQueue();
        expect(b.value.status, PlaybackStatus.error);
        expect(created.length, 2);
        b.dispose();
      },
    );

    for (final status in [PlaybackStatus.ended, PlaybackStatus.idle]) {
      test(
        'a fallback that gives up without playing ($status) is an error',
        () async {
          final b = routed(
            mpvFails: true,
            vlcGivesUp: status,
            failsOn: 'corrupt',
          );
          await b.open(Uri.file('/m/corrupt.mp4'));
          await pumpEventQueue();
          expect(b.fellBack, isTrue);
          expect(b.value.status, PlaybackStatus.error);
          // The next media starts clean.
          await b.open(Uri.file('/m/ok.mkv'));
          await pumpEventQueue();
          expect(b.value.status, PlaybackStatus.playing);
          b.dispose();
        },
      );
    }

    for (final status in [PlaybackStatus.ended, PlaybackStatus.idle]) {
      test('a fallback that plays after all is no error ($status)', () async {
        final b = routed(mpvFails: true, vlcGivesUp: status, failsOn: 'slow');
        await b.open(Uri.file('/m/slow.mp4'));
        await pumpEventQueue();
        created.last.value = const PlayerSnapshot(
          status: PlaybackStatus.playing,
        );
        expect(b.value.status, PlaybackStatus.error, reason: 'still at 0');
        created.last.value = const PlayerSnapshot(
          status: PlaybackStatus.playing,
          position: Duration(milliseconds: 40),
        );
        expect(b.value.status, PlaybackStatus.playing);
        created.last.value = const PlayerSnapshot(status: PlaybackStatus.ended);
        expect(b.value.status, PlaybackStatus.ended);
        b.dispose();
      });
    }

    test('a source behind the App gets more time than a server', () {
      int timeout(String uri) => MpvBackend.networkTimeoutFor(Uri.parse(uri));
      expect(timeout('http://127.0.0.1:5000/film.mkv'), 30);
      expect(timeout('http://media.example/film.mkv'), 5);
      expect(timeout('file:///m/film.mkv'), 5);
    });

    test('a media that ends before playing falls back too', () async {
      created = [];
      final b = RoutedPlayerBackend(
        router: both,
        createMpv: () {
          final e = _FakeEngine('mpv', gaveUp: PlaybackStatus.ended);
          created.add(e);
          return e;
        },
        createVlc: () {
          final e = _FakeEngine('vlc');
          created.add(e);
          return e;
        },
      );
      await b.open(Uri.file('/m/a.mkv'));
      await pumpEventQueue();
      expect(b.fellBack, isTrue);
      expect(b.engine, MediaEngine.vlc);
      expect(b.value.status, PlaybackStatus.playing);
      b.dispose();
    });

    test('playing at 0 then ending is not a start', () async {
      created = [];
      final b = RoutedPlayerBackend(
        router: both,
        createMpv: () {
          final e = _FakeEngine('mpv', failOpen: true);
          created.add(e);
          return e;
        },
        createVlc: () {
          final e = _FakeEngine('vlc', gaveUp: PlaybackStatus.ended);
          created.add(e);
          return e;
        },
      );
      await b.open(Uri.file('/m/corrupt.mp4'));
      await pumpEventQueue();
      // libVLC: playing at position 0, then ended.
      created.last.value = const PlayerSnapshot(status: PlaybackStatus.playing);
      created.last.value = const PlayerSnapshot(status: PlaybackStatus.ended);
      expect(b.value.status, PlaybackStatus.error);
      b.dispose();
    });

    testWidgets('video view follows the engine', (tester) async {
      final b = routed(
        router: const EngineRouter(
          available: {MediaEngine.mpv, MediaEngine.vlc},
          byExtension: {'vlconly': MediaEngine.vlc},
        ),
      );
      await tester.pumpWidget(PlayerVideoView(backend: b));
      await tester.runAsync(() => b.open(Uri.file('/m/a.mkv')));
      await tester.pump();
      expect(find.text('mpv'), findsOneWidget);
      await tester.runAsync(() => b.open(Uri.file('/m/a.vlconly')));
      await tester.pump();
      expect(find.text('vlc'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      b.dispose();
    });

    test('volume leveling chosen before the first media reaches an engine '
        'that only then knows it can', () async {
      final mpv = _FakeEngine('mpv');
      final b = RoutedPlayerBackend(
        router: both,
        createMpv: () => mpv,
        createVlc: () => _FakeEngine('vlc'),
      );
      await b.setVolumeLeveling(PlayerVolumeLeveling.standard);
      expect(mpv.supportsVolumeLeveling, isFalse);
      await b.open(Uri.parse('file:///a.mkv'));
      expect(mpv.calls, ['leveling standard', 'open file:///a.mkv']);
      await b.setVolumeLeveling(PlayerVolumeLeveling.off);
      expect(mpv.calls.last, 'leveling off');
      b.dispose();
    });

    test(
      'disc control reaches the playing engine, also after a fallback',
      () async {
        final mpv = _FakeEngine('mpv', failOpen: true),
            vlc = _FakeEngine('vlc');
        final b = RoutedPlayerBackend(
          router: both,
          createMpv: () => mpv,
          createVlc: () => vlc,
        );
        expect(await b.getDiscState(), isNull);
        expect(await b.getChapters(), isEmpty);
        expect(b.supportsDiscPointer, isFalse);
        await b.setDeinterlace(PlayerDeinterlace.on);
        await b.setEnhancement(PlayerEnhancement.movie);
        await b.setHighlights(true);
        await b.open(Uri.parse('dvd:///movies/disc'));
        await pumpEventQueue();
        expect(b.engine, MediaEngine.vlc);
        expect((await b.getDiscState())!.menuActive, isTrue);
        expect((await b.getChapters()).single.name, 'vlc');
        await b.setDiscTitle(2);
        await b.sendDiscAction(PlayerDiscAction.select);
        await b.sendDiscPointer(const Offset(0.25, 0.5), click: true);
        expect(vlc.calls, [
          'deinterlace on',
          'enhancement movie',
          'highlights true',
          'open dvd:///movies/disc',
          'title 2',
          'disc select',
          'pointer 0.25 0.5 true',
        ]);
        b.dispose();
      },
    );

    test('enhancement stays offered while the other engine plays', () async {
      const slow = {'2160p': PlayerEnhancement.standard};
      final engines = <_FakeEngine>[];
      _FakeEngine create(String name) {
        final engine = _FakeEngine(name);
        engines.add(engine);
        return engine;
      }

      final b = RoutedPlayerBackend(
        router: both,
        createMpv: () => create('mpv'),
        createVlc: () => create('vlc'),
      );
      addTearDown(b.dispose);
      // The tests run where it is supported.
      expect(b.supportsEnhancement, MpvBackend.enhancementTested);
      await b.open(Uri.file('/m/a.mkv'));
      expect(b.enhancementAvailable, isTrue);
      engines.last.noGpu = true;
      expect(b.supportsEnhancement, isTrue);
      expect(b.enhancementAvailable, isFalse);
      engines.last.noGpu = false;
      engines.last.enhancementLimits = slow;
      await b.open(Uri.file('/m/a.mpc'));
      expect(b.enhancementAvailable, isFalse);
      expect(b.supportsEnhancement, MpvBackend.enhancementTested);
      expect(b.enhancementLimits, slow);
      // What the device is too slow for outlives the engine.
      await b.open(Uri.file('/m/b.mkv'));
      expect(engines.last.enhancementLimits, slow);
    });

    test('reads the disc titles of mpv', () {
      final titles = MpvBackend.discTitles([
        {'id': 0, 'title': 'title: 1 (01:02:03.004)'},
        {'id': 1, 'title': 'Main Feature (00:00:12.000)'},
        {'id': 2, 'title': 'title: 3'},
        {'id': 3, 'title': 'Disc Menu'},
      ]);
      expect(titles.map((t) => t.id), [0, 1, 2, 3]);
      expect(titles.map((t) => t.name), [null, 'Main Feature', null, null]);
      expect(
        titles[0].duration,
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 4),
      );
      expect(titles[2].duration, Duration.zero);
      expect(titles.map((t) => t.isMenu), [false, false, false, true]);
      expect(MpvBackend.discTitles(null), isEmpty);
    });

    test('parses unencrypted Harmonix MOGG header offsets', () {
      final valid = [
        0x0A, 0x00, 0x00, 0x00, // version 0x0A
        0x14, 0x00, 0x00, 0x00, // offset 20
        ...List.filled(12, 0),
        0x4F, 0x67, 0x67, 0x53, // OggS
      ];
      expect(MpvBackend.parseMoggOffset(valid), 20);
      // Encrypted MOGG (version 0x0B) is rejected.
      final encrypted = [0x0B, ...valid.sublist(1)];
      expect(MpvBackend.parseMoggOffset(encrypted), isNull);
    });

    test('builds Dialogic OKI ADPCM WAV header for raw .vox files', () {
      final hdr = MpvBackend.buildVoxWavHeader(17597);
      expect(hdr.length, 44);
      expect(String.fromCharCodes(hdr.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(hdr.sublist(8, 12)), 'WAVE');
      expect(hdr[20] | (hdr[21] << 8), 0x0017);
      expect(hdr[22] | (hdr[23] << 8), 1);
      final rate = hdr[24] | (hdr[25] << 8) | (hdr[26] << 16) | (hdr[27] << 24);
      expect(rate, 8000);
    });
  });
}
