import 'dart:typed_data';

import 'dvd_menu.dart';

/// What a DVD says about one of its audio or subtitle streams.
typedef DvdStream = ({String? language, String? format});

const _sector = 2048;

/// The audio and subtitle streams of title [title] (from 1) of the DVD-Video
/// at [path], by the stream's number in the MPEG program stream: 0x80 for the
/// first AC-3 stream, 0x20 for the first subtitle.
///
/// Players only read a stream's language when they first meet it, which can
/// be in a menu that has no languages. Null when the disc cannot be read.
Future<Map<int, DvdStream>?> readDvdStreams(String path, int title) async {
  try {
    final disc = await readIfo(path, 'VIDEO_TS.IFO');
    if (disc == null) return null;
    final (set, number) = _titleSet(ByteData.sublistView(disc), title);
    final name = 'VTS_${'$set'.padLeft(2, '0')}_0.IFO';
    final bytes = await readIfo(path, name);
    return bytes == null ? null : _streams(ByteData.sublistView(bytes), number);
  } catch (_) {
    // Broken tables; the tracks are still listed without names.
    return null;
  }
}

/// The title set of a title of the disc, and the title's number in it.
(int, int) _titleSet(ByteData disc, int title) {
  final table = disc.getUint32(0xc4) * _sector;
  if (title < 1 || title > disc.getUint16(table)) throw RangeError('title');
  final entry = table + 8 + (title - 1) * 12;
  return (disc.getUint8(entry + 6), disc.getUint8(entry + 7));
}

Map<int, DvdStream> _streams(ByteData set, int title) {
  final chain = _programChain(set, title);
  final streams = <int, DvdStream>{};

  final audioCount = set.getUint16(0x202).clamp(0, 8);
  for (var i = 0; i < audioCount; i++) {
    final control = set.getUint16(chain + 0x0c + i * 2);
    if (control & 0x8000 == 0) continue;
    final at = 0x204 + i * 8;
    final (codec, base) = switch (set.getUint8(at) >> 5) {
      0 => ('AC-3', 0x80),
      2 || 3 => ('MPEG', 0xc0),
      4 => ('LPCM', 0xa0),
      6 => ('DTS', 0x88),
      _ => (null, 0),
    };
    if (codec == null) continue;
    final channels = switch ((set.getUint8(at + 1) & 7) + 1) {
      final n when n <= 2 => '$n.0',
      final n when n >= 6 => '${n - 1}.1',
      final n => '$n ch',
    };
    streams.putIfAbsent(
      base + (control >> 8 & 7),
      () => (language: _language(set, at), format: '$codec $channels'),
    );
  }

  final wide = set.getUint8(0x200) >> 2 & 3 == 3;
  final subtitleCount = set.getUint16(0x254).clamp(0, 32);
  for (var i = 0; i < subtitleCount; i++) {
    final control = set.getUint32(chain + 0x1c + i * 4);
    if (control & 0x80000000 == 0) continue;
    final at = 0x256 + i * 6;
    // One subtitle can have a stream each for wide, letterbox and pan & scan.
    for (final shift in wide ? const [16, 8, 0] : const [24]) {
      streams.putIfAbsent(
        0x20 + (control >> shift & 0x1f),
        () => (language: _language(set, at), format: null),
      );
    }
  }
  return streams;
}

/// Offset of the program chain that starts [title], which says what streams
/// carry the audio and subtitles.
int _programChain(ByteData set, int title) {
  final table = set.getUint32(0xcc) * _sector;
  final count = set.getUint16(table);
  for (var i = 0; i < count; i++) {
    final entry = table + 8 + i * 8;
    if (set.getUint8(entry) == 0x80 | title) {
      return table + set.getUint32(entry + 4);
    }
  }
  throw RangeError('program chain');
}

/// The ISO 639-1 code of the stream attributes at [at], if they have one.
String? _language(ByteData set, int at) {
  // Bits 2-3 of audio and 0-1 of subtitle attributes say whether there is a
  // language; discs get that wrong, so only the code itself counts.
  final code = String.fromCharCodes([
    set.getUint8(at + 2),
    set.getUint8(at + 3),
  ]).toLowerCase();
  return RegExp(r'^[a-z]{2}$').hasMatch(code) && code != 'xx' ? code : null;
}
