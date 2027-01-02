import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// The state of the previous media must not pass for that of the next one.
/// Run with LIBMPV_LIBRARY_PATH pointing to the bundled or installed libmpv.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = Platform.environment['LIBMPV_LIBRARY_PATH'] == null;

  late Directory directory;
  late RoutedPlayerBackend backend;
  late List<PlayerSnapshot> seen;
  late Uri video, broken;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('replacing-');
    addTearDown(() => directory.delete(recursive: true));
    video = File('test/fixtures/video_with_sound.mp4').absolute.uri;
    broken = (await File(
      '${directory.path}/broken.mkv',
    ).writeAsBytes(List.filled(4096, 7))).uri;
    backend = RoutedPlayerBackend(
      router: const EngineRouter(available: {MediaEngine.mpv, MediaEngine.vlc}),
      // Without a window of the app, as it needs no texture.
      createMpv: () => MpvBackend(
        nativeDesktopWindow: true,
        mpvOptions: const {'ao': 'null', 'vo': 'null'},
      ),
      createVlc: _Vlc.new,
    );
    addTearDown(backend.close);
    seen = [];
    backend.addListener(() => seen.add(backend.value));
    await backend.setVolumeLeveling(PlayerVolumeLeveling.standard);
  });

  Future<void> until(bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed.inSeconds > 15) {
        fail(
          '${backend.engine} ${backend.value.status} '
          '${backend.value.position}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  bool plays() =>
      backend.value.status == PlaybackStatus.playing &&
      backend.value.position > const Duration(milliseconds: 200);
  Future<void> playToEnd() async {
    await until(() => plays() && backend.value.duration > Duration.zero);
    await backend.seek(
      backend.value.duration - const Duration(milliseconds: 400),
    );
    await until(() => backend.value.status == PlaybackStatus.ended);
  }

  test('the next media after the end keeps the engine', () async {
    await backend.open(video);
    await playToEnd();
    for (var i = 0; i < 3; i++) {
      seen.clear();
      await backend.open(video);
      await until(plays);
      expect(backend.engine, MediaEngine.mpv);
      expect(backend.fellBack, isFalse);
      expect(seen.map((s) => s.status), isNot(contains(PlaybackStatus.ended)));
      await until(() => backend.activeVolumeLeveling);
      await playToEnd();
    }
  }, skip: skip);

  test('media that plays to its end is not reported as paused first', () async {
    await backend.open(video);
    await until(() => plays() && backend.value.duration > Duration.zero);
    await backend.seek(
      backend.value.duration - const Duration(milliseconds: 400),
    );
    await until(plays);
    seen.clear();
    await until(() => backend.value.status == PlaybackStatus.ended);
    expect(seen.map((s) => s.status), isNot(contains(PlaybackStatus.paused)));
    // A pause that was asked for is told at once.
    await backend.open(video);
    await until(plays);
    await backend.pause();
    expect(backend.value.status, PlaybackStatus.paused);
  }, skip: skip);

  for (final atEnd in [true, false]) {
    test('a broken media ${atEnd ? 'after the end' : 'during playback'} '
        'goes to the other engine', () async {
      await backend.open(video);
      await (atEnd ? playToEnd() : until(plays));
      await backend.open(broken);
      await until(() => backend.engine == MediaEngine.vlc);
    }, skip: skip);
  }

  for (final atEnd in [true, false]) {
    final when = atEnd ? 'after the end' : 'during playback';

    test(
      'a broken media replaced before it opened is forgotten $when',
      () async {
        await backend.open(video);
        await (atEnd ? playToEnd() : until(plays));
        unawaited(backend.open(broken));
        await Future<void>.delayed(Duration.zero);
        await backend.open(video);
        await until(plays);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(backend.engine, MediaEngine.mpv);
        expect(backend.fellBack, isFalse);
        expect(backend.value.status, PlaybackStatus.playing);
        await playToEnd();
      },
      skip: skip,
    );

    test('a broken media chosen while another opens goes to the other engine '
        '$when', () async {
      await backend.open(video);
      await (atEnd ? playToEnd() : until(plays));
      unawaited(backend.open(video));
      await Future<void>.delayed(Duration.zero);
      await backend.open(broken);
      await until(() => backend.engine == MediaEngine.vlc);
    }, skip: skip);
  }
}

class _Vlc extends PlayerBackend {
  @override
  Future<void> open(Uri uri) async =>
      value = const PlayerSnapshot(status: PlaybackStatus.playing);

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
