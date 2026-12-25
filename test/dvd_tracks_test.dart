import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';
import 'package:openplayx_media/src/dvd_tracks.dart';

/// Title 1 is title 1 of set 1, title 2 is title 2 of set 2.
Uint8List _disc() {
  final out = Uint8List(4096)..setAll(0, 'DVDVIDEO-VMG'.codeUnits);
  ByteData.sublistView(out)
    ..setUint32(0xc4, 1)
    ..setUint16(2048, 2)
    ..setUint8(2048 + 8 + 6, 1)
    ..setUint8(2048 + 8 + 7, 1)
    ..setUint8(2048 + 20 + 6, 2)
    ..setUint8(2048 + 20 + 7, 2);
  return out;
}

/// A title set whose [title] uses the given streams: (coding, channels,
/// language, control) and (language, control).
Uint8List _set(
  int title, {
  bool wide = false,
  List<(int, int, String, int)> audio = const [],
  List<(String, int)> subtitles = const [],
}) {
  final out = Uint8List(4096)..setAll(0, 'DVDVIDEO-VTS'.codeUnits);
  const table = 2048, chain = table + 100;
  final data = ByteData.sublistView(out)
    ..setUint32(0xcc, 1)
    ..setUint8(0x200, wide ? 0x5f : 0x53)
    ..setUint16(0x202, audio.length)
    ..setUint16(0x254, subtitles.length)
    ..setUint16(table, 2)
    ..setUint8(table + 8, 0x80 | (title + 1))
    ..setUint32(table + 12, 1000)
    ..setUint8(table + 16, 0x80 | title)
    ..setUint32(table + 20, 100);
  for (final (i, (coding, channels, language, control)) in audio.indexed) {
    data
      ..setUint8(0x204 + i * 8, coding << 5 | 4)
      ..setUint8(0x205 + i * 8, 0xc0 | channels - 1)
      ..setUint16(chain + 0x0c + i * 2, control);
    out.setAll(0x206 + i * 8, language.codeUnits);
  }
  for (final (i, (language, control)) in subtitles.indexed) {
    data
      ..setUint8(0x256 + i * 6, 1)
      ..setUint32(chain + 0x1c + i * 4, control);
    out.setAll(0x258 + i * 6, language.codeUnits);
  }
  return out;
}

class _Vlc extends PlayerBackend {
  @override
  Future<void> open(Uri uri) async => value = const PlayerSnapshot(
    status: PlaybackStatus.playing,
    position: Duration(seconds: 1),
  );
  @override
  Future<List<PlayerAudioTrack>> getAudioTracks() async => const [
    PlayerAudioTrack(id: 0xbd80, name: 'Track 1'),
    PlayerAudioTrack(id: 0xbd89, name: 'Track 2'),
  ];
  @override
  Future<List<PlayerSubtitleTrack>> getSubtitleTracks() async => const [
    PlayerSubtitleTrack(id: 0xbd20, name: 'Track 1', isDefault: true),
  ];
  @override
  Future<PlayerDiscState?> getDiscState() async => const PlayerDiscState(
    titles: [PlayerDiscTitle(id: 0, isMenu: true), PlayerDiscTitle(id: 1)],
    current: 1,
  );
  @override
  Widget buildVideo() => const SizedBox();
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('opx-tracks-');
    final dir = await Directory('${temp.path}/VIDEO_TS').create();
    Future<void> write(String name, Uint8List bytes) =>
        File('${dir.path}/$name').writeAsBytes(bytes);
    await write('VIDEO_TS.IFO', _disc());
    await write(
      'VTS_01_0.IFO',
      _set(
        1,
        audio: [
          (0, 6, 'en', 0x8000),
          (6, 6, 'fr', 0x8100),
          (0, 2, 'de', 0), // Not in this title.
          (4, 2, '\x00\x00', 0x8200),
        ],
        subtitles: [('EN', 0x80000000), ('it', 0x83000000)],
      ),
    );
    await write(
      'VTS_02_0.IFO',
      _set(
        2,
        wide: true,
        audio: [(2, 2, 'ja', 0x8000)],
        subtitles: [('ko', 0x80010200), ('zh', 0x80030400)],
      ),
    );
  });
  tearDown(() => temp.delete(recursive: true));

  test('streams of a title have languages and formats', () async {
    expect(await readDvdStreams(temp.path, 1), {
      0x80: (language: 'en', format: 'AC-3 5.1'),
      0x89: (language: 'fr', format: 'DTS 5.1'),
      0xa2: (language: null, format: 'LPCM 2.0'),
      0x20: (language: 'en', format: null),
      0x23: (language: 'it', format: null),
    });
  });

  test('a wide title has subtitle streams for each display', () async {
    final streams = (await readDvdStreams(temp.path, 2))!;
    expect(streams[0xc0], (language: 'ja', format: 'MPEG 2.0'));
    expect(streams[0x21]?.language, 'ko');
    expect(streams[0x22]?.language, 'ko');
    expect(streams[0x23]?.language, 'zh');
    expect(streams[0x24]?.language, 'zh');
  });

  test('missing titles and broken discs have none', () async {
    expect(await readDvdStreams(temp.path, 0), isNull);
    expect(await readDvdStreams(temp.path, 3), isNull);
    expect(await readDvdStreams('${temp.path}/none', 1), isNull);
    await File('${temp.path}/VIDEO_TS/VTS_01_0.IFO').writeAsBytes([1, 2, 3]);
    expect(await readDvdStreams(temp.path, 1), isNull);
  });

  test('libVLC tracks of a DVD get them by stream', () async {
    final b = RoutedPlayerBackend(
      router: const EngineRouter(
        defaultEngine: MediaEngine.vlc,
        available: {MediaEngine.vlc},
      ),
      createMpv: _Vlc.new,
      createVlc: _Vlc.new,
    );
    await b.open(Uri.directory(temp.path).replace(scheme: 'dvd'));
    if (b.engine != MediaEngine.vlc) fail('played by ${b.engine}');
    final audio = await b.getAudioTracks();
    expect(audio.map((t) => (t.id, t.language, t.format)), [
      (0xbd80, 'en', 'AC-3 5.1'),
      (0xbd89, 'fr', 'DTS 5.1'),
    ]);
    final subtitle = (await b.getSubtitleTracks()).single;
    expect((subtitle.language, subtitle.isDefault), ('en', true));
  });
}
