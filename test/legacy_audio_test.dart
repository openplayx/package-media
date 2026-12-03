import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/gc_audio.dart';
import 'package:openplayx_media/src/nmf_audio.dart';

void main() {
  test(
    'NMF rejects out-of-file lengths and simultaneous audio streams',
    () async {
      final directory = await Directory.systemTemp.createTemp('nmf-test-');
      addTearDown(() => directory.delete(recursive: true));
      Uint8List packet(int stream) {
        final data = ByteData(51);
        data.setUint8(0, 4);
        data.setUint8(3, stream);
        data.setUint32(20, 23, Endian.little);
        data.setUint32(24, 22, Endian.little);
        data.setUint16(28, 10, Endian.little);
        data.setUint32(30, 1, Endian.little);
        data.setUint8(34, 7);
        data.setUint8(50, 0xff);
        return data.buffer.asUint8List();
      }

      final file = File('${directory.path}/test.nmf');
      await file.writeAsBytes(packet(0).sublist(0, 50));
      await expectLater(NmfAudioFile.prepare(file), throwsFormatException);
      await file.writeAsBytes([
        ...packet(0),
        ...packet(1),
        7,
        ...List.filled(27, 0),
      ]);
      await expectLater(NmfAudioFile.prepare(file), throwsFormatException);
      await file.writeAsBytes([...packet(0), 7, ...List.filled(27, 0)]);
      final result = await NmfAudioFile.prepare(file);
      final wav = await result.file.readAsBytes();
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(wav[58], 0xff); // original compressed mu-law byte, not re-encoded
      await result.close();
      expect(await result.directory.exists(), isFalse);
    },
  );

  test(
    'Nintendo wrappers reject malformed headers without creating playable data',
    () async {
      final directory = await Directory.systemTemp.createTemp('gc-test-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/bad.dsp');
      await file.writeAsBytes(List.filled(384, 0));
      for (final extension in ['dsp', 'hps', 'ymf']) {
        await expectLater(
          GcAudioFile.prepare(file, extension),
          throwsFormatException,
        );
      }
    },
  );
}
