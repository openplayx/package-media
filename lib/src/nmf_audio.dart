import 'dart:io';
import 'dart:typed_data';

/// NICE packet-stream NMF with one G.711 A-law or mu-law stream. The original
/// compressed bytes become a WAV stream for the native decoder. Other codecs
/// and multiple simultaneous streams require an explicit selection policy.
class NmfAudioFile {
  NmfAudioFile._(this.directory, this.file);
  final Directory directory;
  final File file;
  Future<void> close() => directory.delete(recursive: true);

  static Future<NmfAudioFile> prepare(File source) async {
    final input = await source.open();
    Directory? directory;
    try {
      final length = await input.length();
      final packets = <(int, int)>[];
      int? stream, compression;
      var offset = 0, total = 0;
      var ended = false;
      while (offset + 28 <= length) {
        if (packets.length > 1000000) {
          throw const FormatException('Too many NMF packets');
        }
        await input.setPosition(offset);
        final header = ByteData.sublistView(await input.read(28));
        if (header.lengthInBytes != 28) {
          throw const FormatException('Truncated NMF header');
        }
        final type = header.getUint8(0);
        final subtype = header.getUint16(1, Endian.little);
        final size = header.getUint32(20, Endian.little);
        final parameters = header.getUint32(24, Endian.little);
        if (size > length - offset - 28 ||
            parameters > size ||
            parameters > 65536) {
          throw const FormatException('Invalid NMF packet bounds');
        }
        if (type == 7) {
          ended = true;
          break;
        }
        if (type == 4 && subtype == 0) {
          final id = header.getUint8(3);
          if (stream != null && stream != id) {
            throw const FormatException(
              'NMF with multiple audio streams requires stream selection',
            );
          }
          stream = id;
          if (parameters % 22 != 0) {
            throw const FormatException('Invalid NMF parameters');
          }
          final params = ByteData.sublistView(await input.read(parameters));
          if (params.lengthInBytes != parameters) {
            throw const FormatException('Truncated NMF parameters');
          }
          for (var at = 0; at < parameters; at += 22) {
            if (params.getUint16(at, Endian.little) == 10) {
              if (params.getUint32(at + 2, Endian.little) != 1) {
                throw const FormatException(
                  'Invalid NMF compression parameter',
                );
              }
              final next = params.getUint8(at + 6);
              if (compression != null && compression != next) {
                throw const FormatException(
                  'NMF codec changes are not supported',
                );
              }
              compression = next;
            }
          }
          if (compression != 3 && compression != 7) {
            throw const FormatException(
              'Only single-stream NMF G.711 A-law/mu-law is supported',
            );
          }
          final bytes = size - parameters;
          packets.add((offset + 28 + parameters, bytes));
          total += bytes;
          if (total > 0xffffffff - 50) {
            throw const FormatException('NMF exceeds WAV size limit');
          }
        }
        offset += 28 + size;
      }
      if (!ended || total == 0) {
        throw const FormatException('Incomplete or empty NMF packet stream');
      }
      directory = await Directory.systemTemp.createTemp('opx-nmf-audio-');
      final destination = File('${directory.path}/audio.wav');
      final header = ByteData(58);
      void text(int at, String value) => header.buffer.asUint8List().setRange(
        at,
        at + value.length,
        value.codeUnits,
      );
      text(0, 'RIFF');
      header.setUint32(4, 50 + total + (total & 1), Endian.little);
      text(8, 'WAVE');
      text(12, 'fmt ');
      header.setUint32(16, 18, Endian.little);
      header.setUint16(20, compression == 3 ? 6 : 7, Endian.little);
      header.setUint16(22, 1, Endian.little);
      header.setUint32(24, 8000, Endian.little);
      header.setUint32(28, 8000, Endian.little);
      header.setUint16(32, 1, Endian.little);
      header.setUint16(34, 8, Endian.little);
      text(38, 'fact');
      header.setUint32(42, 4, Endian.little);
      header.setUint32(46, total, Endian.little);
      text(50, 'data');
      header.setUint32(54, total, Endian.little);
      final output = destination.openWrite();
      try {
        output.add(header.buffer.asUint8List());
        for (final (start, size) in packets) {
          await input.setPosition(start);
          var remaining = size;
          while (remaining > 0) {
            final chunk = await input.read(remaining.clamp(0, 65536));
            if (chunk.isEmpty) {
              throw const FormatException('Truncated NMF audio');
            }
            output.add(chunk);
            remaining -= chunk.length;
            await output.flush();
          }
        }
        if (total.isOdd) output.add([0]);
      } finally {
        await output.close();
      }
      return NmfAudioFile._(directory, destination);
    } catch (_) {
      await directory?.delete(recursive: true);
      rethrow;
    } finally {
      await input.close();
    }
  }
}
