import 'dart:io';
import 'dart:typed_data';

/// Detect encryption declarations in ISO BMFF/Audible audio, without reading
/// media payloads or attempting key extraction/decryption. CRI AAX is separate.
Future<bool> isProtectedAax(File file) async {
  final input = await file.open();
  try {
    final length = await input.length();
    var boxes = 0;
    Future<bool> inspect(int start, int end, int depth) async {
      if (depth > 12) {
        throw const FormatException('AAX atom nesting is too deep');
      }
      var offset = start;
      while (offset + 8 <= end) {
        if (++boxes > 10000) throw const FormatException('Too many AAX atoms');
        await input.setPosition(offset);
        final bytes = await input.read(16.clamp(0, end - offset));
        final header = ByteData.sublistView(bytes);
        var size = header.getUint32(0);
        final type = String.fromCharCodes(bytes.sublist(4, 8));
        var head = 8;
        if (size == 1) {
          if (bytes.length < 16) {
            throw const FormatException('Truncated AAX atom');
          }
          size = header.getUint64(8);
          head = 16;
        } else if (size == 0) {
          size = end - offset;
        }
        if (size < head || size > end - offset) {
          return false; // native decoder reports malformed content
        }
        if (type == 'adrm' || type == 'enca' || type == 'tenc') return true;
        if (type == 'ftyp' &&
            bytes.length >= 12 &&
            String.fromCharCodes(bytes.sublist(8, 12)) == 'aaxc') {
          return true;
        }
        if ({
          'moov',
          'trak',
          'mdia',
          'minf',
          'stbl',
          'sinf',
          'schi',
          'udta',
          'meta',
          'stsd',
        }.contains(type)) {
          final extra = type == 'meta'
              ? 4
              : type == 'stsd'
              ? 8
              : 0;
          if (await inspect(offset + head + extra, offset + size, depth + 1)) {
            return true;
          }
        }
        offset += size;
      }
      return false;
    }

    return await inspect(0, length, 0);
  } finally {
    await input.close();
  }
}
