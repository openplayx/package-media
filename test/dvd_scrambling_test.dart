import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/dvd_scrambling.dart';

Uint8List _pack({int stream = 0xe0, bool scrambled = false}) => Uint8List(2048)
  ..setAll(0, [0, 0, 1, 0xba])
  ..setAll(14, [0, 0, 1, stream])
  ..[20] = scrambled ? 0xb0 : 0x80;

Uint8List _vob(int sectors, {int? scrambledFrom}) {
  final out = BytesBuilder();
  for (var i = 0; i < sectors; i++) {
    out.add(_pack(scrambled: scrambledFrom != null && i >= scrambledFrom));
  }
  return out.takeBytes();
}

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('opx-dvd-'));
  tearDown(() => temp.delete(recursive: true));

  Future<String> disc(Map<String, Uint8List> files) async {
    final dir = await Directory('${temp.path}/Фильм/VIDEO_TS')
        .create(recursive: true);
    for (final MapEntry(:key, :value) in files.entries) {
      await File('${dir.path}/$key').writeAsBytes(value);
    }
    return dir.parent.path;
  }

  test('only audio and video packs marked as scrambled count', () {
    expect(hasScrambledPacks(_pack()), isFalse);
    expect(hasScrambledPacks(_pack(scrambled: true)), isTrue);
    expect(hasScrambledPacks(_pack(stream: 0xbd, scrambled: true)), isTrue);
    expect(hasScrambledPacks(_pack(stream: 0xbb, scrambled: true)), isFalse);
    expect(
      hasScrambledPacks(Uint8List(2048)..fillRange(0, 2048, 0xb0)),
      isFalse,
    );
    expect(hasScrambledPacks(const [0, 0, 1, 0xba]), isFalse);
  });

  test('a disc folder is scrambled when its feature is', () async {
    final plain = {'VIDEO_TS.VOB': _vob(40), 'VTS_01_1.VOB': _vob(3000)};
    expect(await isScrambledDvd(await disc(plain)), isFalse);
    // The menu and the opening of the feature may stay plain.
    final path = await disc({'VTS_01_1.VOB': _vob(3000, scrambledFrom: 1500)});
    expect(await isScrambledDvd(path), isTrue);
  });

  test('a disc image is sampled over its whole length', () async {
    final image = File('${temp.path}/disc.iso');
    await image.writeAsBytes([...Uint8List(2048 * 300), ..._vob(6000)]);
    expect(await isScrambledDvd(image.path), isFalse);
    await image.writeAsBytes([
      ...Uint8List(2048 * 300),
      ..._vob(6000, scrambledFrom: 4000),
    ]);
    expect(await isScrambledDvd(image.path), isTrue);
  });

  test('a missing disc is left to the player', () async {
    expect(await isScrambledDvd('${temp.path}/none'), isFalse);
  });
}
