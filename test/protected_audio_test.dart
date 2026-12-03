import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/protected_audio.dart';

void main() {
  Uint8List box(String name, List<int> payload) {
    final bytes = ByteData(payload.length + 8)
      ..setUint32(0, payload.length + 8);
    bytes.buffer.asUint8List().setRange(4, 8, name.codeUnits);
    bytes.buffer.asUint8List().setRange(8, payload.length + 8, payload);
    return bytes.buffer.asUint8List();
  }

  test('detects declared Audible and sample-entry encryption without scanning media payload', () async {
    final directory = await Directory.systemTemp.createTemp('aax-test-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/test.aax');
    await file.writeAsBytes(box('moov', box('adrm', List.filled(56, 0))));
    expect(await isProtectedAax(file), isTrue);
    await file.writeAsBytes(
      box(
        'moov',
        box(
          'trak',
          box(
            'mdia',
            box(
              'minf',
              box(
                'stbl',
                box('stsd', [...List.filled(8, 0), ...box('enca', [])]),
              ),
            ),
          ),
        ),
      ),
    );
    expect(await isProtectedAax(file), isTrue);
    await file.writeAsBytes([
      ...box('ftyp', 'aax '.codeUnits),
      ...box('mdat', 'adrm enca'.codeUnits),
    ]);
    expect(await isProtectedAax(file), isFalse);
    await file.writeAsBytes('@UTF'.codeUnits);
    expect(await isProtectedAax(file), isFalse);
  });
}
