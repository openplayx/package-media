import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';
import 'package:openplayx_media/src/data_disc.dart';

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

/// An ISO 9660 image with [names] in its root directory, in sector 40.
Uint8List _image(List<String> names, {bool udf = false}) {
  final out = Uint8List(2048 * 42)
    ..[2048 * 16] = 1
    ..setAll(2048 * 16 + 1, 'CD001'.codeUnits)
    ..setAll(2048 * 16 + 156, _record('\x00', 40, 4096))
    ..[2048 * 17] = 255
    ..setAll(2048 * 17 + 1, 'CD001'.codeUnits);
  if (udf) {
    out
      ..setAll(2048 * 18 + 1, 'BEA01'.codeUnits)
      ..setAll(2048 * 19 + 1, 'NSR03'.codeUnits);
  }
  out.setAll(2048 * 40, [
    ..._record('\x00', 40, 4096),
    ..._record('\x01', 40, 4096),
  ]);
  // The directory goes on in its second sector.
  var at = 2048 * 41;
  for (final name in names) {
    final record = _record(name, 42, 2048);
    out.setAll(at, record);
    at += record.length;
  }
  return out;
}

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('opx-data-'));
  tearDown(() => temp.delete(recursive: true));

  const debian = ['BOOT', 'DISTS', 'INSTALL.AMD', 'MD5SUM.TXT;1'];
  final images = <String, (Uint8List, bool)>{
    'an installer': (_image(debian), true),
    'a DVD': (_image(['AUDIO_TS', 'VIDEO_TS']), false),
    'a Blu-ray': (_image(['BDMV', 'CERTIFICATE']), false),
    'a Video CD': (_image(['MPEGAV', 'VCD']), false),
    'a disc of films': (_image(['README.TXT;1', 'FILM.MKV;1']), false),
    'a disc with UDF': (_image(['README.TXT;1'], udf: true), false),
    'an empty root': (_image([]), false),
    'no ISO 9660': (Uint8List(2048 * 42), false),
    'a cut off image': (
      Uint8List.sublistView(_image(debian), 0, 2048 * 39),
      false,
    ),
  };
  for (final MapEntry(key: what, value: (bytes, data)) in images.entries) {
    test('$what, as a file and over HTTP', () async {
      final file = File('${temp.path}/disc.iso');
      await file.writeAsBytes(bytes);
      expect(await isDataDisc(file.uri), data);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final range = RegExp(r'bytes=(\d+)-(\d+)')
            .firstMatch(request.headers.value('range')!)!;
        final from = int.parse(range[1]!), to = int.parse(range[2]!) + 1;
        if (from < bytes.length) {
          request.response
            ..statusCode = HttpStatus.partialContent
            ..add(bytes.sublist(from, to.clamp(from, bytes.length)));
        } else {
          request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        }
        await request.response.close();
      });
      final url = Uri.parse('http://127.0.0.1:${server.port}/disc.iso');
      expect(await isDataDisc(url), data);
      await server.close(force: true);
    });
  }

  test('a server without ranges is left to the player', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(_image(debian));
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/disc.iso');
    expect(await isDataDisc(url), isFalse);
    await server.close(force: true);
    expect(await isDataDisc(Uri.file('${temp.path}/none.iso')), isFalse);
  });

  test('no engine is started for a data disc', () async {
    final file = File('${temp.path}/debian.iso');
    await file.writeAsBytes(_image(debian));
    PlayerBackend never() => fail('an engine was created');
    final backend = RoutedPlayerBackend(
      router: const EngineRouter(available: {MediaEngine.mpv, MediaEngine.vlc}),
      createMpv: never,
      createVlc: never,
    );
    await expectLater(
      backend.open(file.uri),
      throwsA(
        isA<MediaInputUnsupported>().having(
          (error) => error.problem,
          'problem',
          MediaInputProblem.dataDisc,
        ),
      ),
    );
    await backend.close();
  });
}
