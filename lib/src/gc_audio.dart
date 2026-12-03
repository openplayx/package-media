import 'dart:io';
import 'dart:typed_data';

/// Repackages Nintendo DSP / HALPST ADPCM into GENH, retaining compressed
/// frames and coefficients for FFmpeg's native adpcm_thp decoder. No PCM
/// decoding or executable download occurs in Dart. Local files only.
class GcAudioFile {
  GcAudioFile._(this.directory, this.file);
  final Directory directory;
  final File file;

  Future<void> close() => directory.delete(recursive: true);

  static Future<GcAudioFile> prepare(File source, String extension) async {
    final input = await source.open();
    final directory = await Directory.systemTemp.createTemp('opx-gc-audio-');
    final destination = File('${directory.path}/audio.genh');
    final output = destination.openWrite();
    try {
      final length = await input.length();
      Future<Uint8List> read(int offset, int size) async {
        if (offset < 0 || size < 0 || offset + size > length) {
          throw const FormatException('Truncated Nintendo audio');
        }
        await input.setPosition(offset);
        final bytes = await input.read(size);
        if (bytes.length != size) {
          throw const FormatException('Truncated Nintendo audio');
        }
        return bytes;
      }

      final ymf = extension == 'ymf';
      final first = ByteData.sublistView(await read(0, ymf ? 384 : 96));
      final hps = extension == 'hps';
      final channels = ymf
          ? 2
          : hps
          ? first.getUint32(12)
          : (first.getUint16(0x4a) == 0 ? 1 : first.getUint16(0x4a));
      final rate = first.getUint32(ymf ? 0xa8 : 8);
      if (channels < 1 || channels > 2 || rate < 1000 || rate > 192000) {
        throw const FormatException('Unsupported Nintendo audio parameters');
      }
      int nibbleSamples(int nibbles) =>
          (nibbles ~/ 16) * 14 + ((nibbles % 16) - 2).clamp(0, 14);
      final samples = ymf
          ? first.getUint32(0xdc)
          : hps
          ? nibbleSamples(first.getUint32(0x18) + 1)
          : first.getUint32(0);
      if (samples <= 0) throw const FormatException('Empty Nintendo audio');
      final coefficients = <Uint8List>[];
      for (var channel = 0; channel < channels; channel++) {
        if (ymf) {
          coefficients.add(await read(0xae + channel * 0x60, 32));
          continue;
        }
        final offset = hps ? 16 + channel * 56 : channel * 96;
        final header = ByteData.sublistView(await read(offset, hps ? 56 : 96));
        final coefsOffset = hps ? 16 : 28;
        final historyOffset = hps ? 52 : 64;
        if (header.getInt16(historyOffset) != 0 ||
            header.getInt16(historyOffset + 2) != 0) {
          throw const FormatException(
            'Nintendo audio with nonzero initial history is not supported',
          );
        }
        if (!hps && header.getUint16(14) != 0) {
          throw const FormatException('DSP is not GC-ADPCM');
        }
        coefficients.add(
          Uint8List.sublistView(
            header.buffer.asUint8List(),
            coefsOffset,
            coefsOffset + 32,
          ),
        );
      }
      if (hps &&
          String.fromCharCodes(first.buffer.asUint8List(0, 8)) !=
              ' HALPST\u0000') {
        throw const FormatException('Missing HALPST signature');
      }
      if (ymf &&
          (first.getUint32(0) != 0x180 ||
              first.getUint32(8) != 3 ||
              first.getUint32(12) != 0xcccccccc)) {
        throw const FormatException('Not an audio Yuke YMF file');
      }
      if (!hps && !ymf && nibbleSamples(first.getUint32(4)) != samples) {
        throw const FormatException(
          'DSP sample count does not match nibble count',
        );
      }
      final start = 64 + channels * 32;
      final genh = ByteData(start);
      genh.buffer.asUint8List().setRange(0, 4, 'GENH'.codeUnits);
      for (final entry in <int, int>{
        4: channels,
        8: 8,
        12: rate,
        16: 0xffffffff,
        20: samples,
        24: 12,
        28: start,
        32: start,
        36: 64,
        40: channels == 2 ? 96 : 0,
      }.entries) {
        genh.setUint32(entry.key, entry.value, Endian.little);
      }
      for (var c = 0; c < channels; c++) {
        genh.buffer.asUint8List().setRange(
          64 + c * 32,
          96 + c * 32,
          coefficients[c],
        );
      }
      output.add(genh.buffer.asUint8List());

      Future<void> writeChannels(int offset, int stride, int usedBytes) async {
        if (stride <= 0 ||
            stride > 4 * 1024 * 1024 ||
            usedBytes <= 0 ||
            usedBytes > stride) {
          throw const FormatException('Invalid Nintendo audio block size');
        }
        final data = <Uint8List>[];
        for (var c = 0; c < channels; c++) {
          data.add(await read(offset + stride * c, usedBytes));
        }
        final interleaved = Uint8List(((usedBytes + 7) ~/ 8) * 8 * channels);
        var dest = 0;
        for (var frame = 0; frame < usedBytes; frame += 8) {
          final count = (usedBytes - frame).clamp(0, 8);
          for (var c = 0; c < channels; c++) {
            interleaved.setRange(dest, dest + count, data[c], frame);
            dest += 8;
          }
        }
        output.add(interleaved);
        await output.flush();
      }

      if (!hps) {
        final nibbles = ymf
            ? (samples ~/ 14) * 16 + (samples % 14 == 0 ? 0 : samples % 14 + 2)
            : first.getUint32(4);
        final byteCount = (nibbles + 1) ~/ 2;
        final stride = ymf
            ? 0x20000
            : channels == 1
            ? 64 * 1024
            : first.getUint16(0x4c) * 8;
        if (stride <= 0 || stride > 4 * 1024 * 1024) {
          throw const FormatException('Invalid DSP interleave');
        }
        var remaining = byteCount;
        var offset = ymf ? 384 : 96 * channels;
        while (remaining > 0) {
          final used = remaining < stride ? remaining : stride;
          await writeChannels(offset, stride, used);
          remaining -= used;
          offset += stride * channels;
        }
      } else {
        var offset = ((16 + 56 * channels + 31) ~/ 32) * 32;
        if (offset < 128) offset = 128;
        final visited = <int>{};
        var decodedSamples = 0;
        while (true) {
          if (!visited.add(offset)) {
            throw const FormatException('Invalid HPS block cycle');
          }
          final block = ByteData.sublistView(await read(offset, 12));
          final size = block.getUint32(0);
          final nibbles = block.getUint32(4) + 1;
          final next = block.getInt32(8);
          if (size % channels != 0) {
            throw const FormatException('Invalid HPS channel sizes');
          }
          final audioOffset = ((offset + 12 + channels * 8 + 31) ~/ 32) * 32;
          await writeChannels(
            audioOffset,
            size ~/ channels,
            (nibbles + 1) ~/ 2,
          );
          decodedSamples += nibbleSamples(nibbles);
          if (next == -1 || visited.contains(next)) {
            break; // play looped songs once
          }
          if (next < audioOffset + size) {
            throw const FormatException('Overlapping HPS blocks');
          }
          offset = next;
        }
        if (decodedSamples != samples) {
          throw const FormatException('HPS sample count mismatch');
        }
      }
      await output.close();
      return GcAudioFile._(directory, destination);
    } catch (_) {
      await output.close();
      await directory.delete(recursive: true);
      rethrow;
    } finally {
      await input.close();
    }
  }
}
