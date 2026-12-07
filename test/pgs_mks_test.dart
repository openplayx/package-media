import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/pgs_mks.dart';

Uint8List _pgsSegment(int ptsMs, int segType, List<int> payload) {
  final pts = (ptsMs * 90).round();
  final header = ByteData(13)
    ..setUint8(0, 0x50) // 'P'
    ..setUint8(1, 0x47) // 'G'
    ..setUint32(2, pts, Endian.big)
    ..setUint32(6, 0, Endian.big)
    ..setUint8(10, segType)
    ..setUint16(11, payload.length, Endian.big);
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...payload,
  ]);
}

void main() {
  test('pgsSupToMks coalesces multi-segment display sets into Matroska', () {
    final sup = Uint8List.fromList([
      ..._pgsSegment(1000, 0x16, [1, 2, 3]), // PCS
      ..._pgsSegment(1000, 0x17, [4, 5]), // WDS
      ..._pgsSegment(1000, 0x80, []), // END
      ..._pgsSegment(2000, 0x16, [6]), // clear PCS
      ..._pgsSegment(2000, 0x80, []), // END
    ]);

    final mks = pgsSupToMks(sup);
    expect(mks, isNotNull);
    // EBML header magic 1A 45 DF A3
    expect(mks!.sublist(0, 4), [0x1A, 0x45, 0xDF, 0xA3]);
    // Contains S_HDMV/PGS codec ID
    final ascii = String.fromCharCodes(mks);
    expect(ascii, contains('matroska'));
    expect(ascii, contains('S_HDMV/PGS'));
  });

  test('pgsSupToMks rejects non-PGS and truncated inputs', () {
    expect(pgsSupToMks(Uint8List.fromList([0, 1, 2, 3])), isNull);
    expect(pgsSupToMks(Uint8List.fromList(List.filled(20, 0x41))), isNull);
    // Truncated payload
    final bad = _pgsSegment(1000, 0x16, [1, 2, 3]);
    expect(pgsSupToMks(bad.sublist(0, bad.length - 1)), isNull);
  });

  test('pgsSupToMks converts real sub-pgs.sup fixture if present', () {
    final f = File('../test-materials/subtitle-sync/subtitles/sub-pgs.sup');
    if (!f.existsSync()) return;
    final mks = pgsSupToMks(f.readAsBytesSync());
    expect(mks, isNotNull);
    expect(mks!.length, greaterThan(100));
  });
}
