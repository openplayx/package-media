import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/dvd_menu.dart';

Uint8List _ifo(String kind, {int menu = 0}) {
  final out = Uint8List(2048)..setAll(0, 'DVDVIDEO-$kind'.codeUnits);
  ByteData.sublistView(out).setUint32(0xc0, menu);
  return out;
}

Uint8List _record(String name, int sector, int length) {
  final size = 33 + name.length + (name.length.isEven ? 1 : 0);
  final out = Uint8List(size)
    ..[0] = size
    ..[32] = name.length
    ..setAll(33, name.codeUnits);
  ByteData.sublistView(out)
    ..setUint32(2, sector, Endian.little)
    ..setUint32(10, length, Endian.little);
  return out;
}

/// An ISO 9660 image: root in sector 20, VIDEO_TS in 21, files from 23.
Uint8List _image(Map<String, Uint8List> files) {
  final out = Uint8List(2048 * (23 + files.length))
    ..setAll(2048 * 16 + 1, 'CD001'.codeUnits)
    ..setAll(2048 * 16 + 156, _record('\x00', 20, 2048));
  out.setAll(2048 * 20, [
    ..._record('\x00', 20, 2048),
    ..._record('\x01', 20, 2048),
    ..._record('VIDEO_TS', 21, 4096),
  ]);
  // The directory goes on in its second sector.
  var at = 2048 * 21, sector = 23;
  for (final MapEntry(:key, :value) in files.entries) {
    out
      ..setAll(at, _record('$key;1', sector, value.length))
      ..setAll(2048 * sector++, value);
    at = 2048 * 22;
  }
  return out;
}

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('opx-menu-'));
  tearDown(() => temp.delete(recursive: true));

  final discs = {
    'no menu': (
      {'VIDEO_TS.IFO': _ifo('VMG'), 'VTS_01_0.IFO': _ifo('VTS')},
      false,
    ),
    'a disc menu': ({'VIDEO_TS.IFO': _ifo('VMG', menu: 6)}, true),
    'a menu of a title set': (
      {'VIDEO_TS.IFO': _ifo('VMG'), 'VTS_01_0.IFO': _ifo('VTS', menu: 9)},
      true,
    ),
    'a broken IFO': ({'VIDEO_TS.IFO': Uint8List(2048)..[0xc3] = 1}, false),
  };
  for (final MapEntry(key: what, value: (files, menu)) in discs.entries) {
    test('$what in a folder and in an image', () async {
      final dir = await Directory('${temp.path}/Фильм/video_ts')
          .create(recursive: true);
      for (final MapEntry(:key, :value) in files.entries) {
        await File('${dir.path}/$key').writeAsBytes(value);
      }
      expect(await hasDvdMenu(dir.parent.path), menu);
      expect(await hasDvdMenu(dir.path), menu, reason: 'the files themselves');
      final image = File('${temp.path}/disc.iso');
      await image.writeAsBytes(_image(files));
      expect(await hasDvdMenu(image.path), menu);
    });
  }

  test('what is no disc has no menu', () async {
    expect(await hasDvdMenu('${temp.path}/none'), isFalse);
    final file = File('${temp.path}/data.iso');
    for (final bytes in [Uint8List(10), Uint8List(2048 * 40)]) {
      await file.writeAsBytes(bytes);
      expect(await hasDvdMenu(file.path), isFalse);
    }
  });
}
