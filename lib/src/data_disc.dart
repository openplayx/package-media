import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

const _sector = 2048;

/// Whether the disc image at [uri] (a file or an HTTP URL that serves ranges)
/// certainly holds no video disc, such as the installer of an operating
/// system.
///
/// Only a plain ISO 9660 image whose root directory shows neither a video
/// disc nor a media file counts. Everything else, unreadable images included,
/// is left to the player.
Future<bool> isDataDisc(Uri uri) async {
  try {
    if (uri.isScheme('file')) {
      final input = await File.fromUri(uri).open();
      try {
        return await isDataDiscImage((offset, length) async {
          await input.setPosition(offset);
          return input.read(length);
        });
      } finally {
        await input.close();
      }
    }
    if (uri.isScheme('http') || uri.isScheme('https')) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      try {
        return await isDataDiscImage(
          (offset, length) => _readRange(client, uri, offset, length),
        ).timeout(const Duration(seconds: 8));
      } finally {
        client.close(force: true);
      }
    }
  } catch (_) {
    // The player reports what is wrong with it.
  }
  return false;
}

Future<Uint8List> _readRange(
  HttpClient client,
  Uri uri,
  int offset,
  int length,
) async {
  final request = await client.getUrl(uri);
  request.headers.set('Range', 'bytes=$offset-${offset + length - 1}');
  final response = await request.close();
  // A server without ranges would send the image from its start.
  if (response.statusCode != HttpStatus.partialContent) {
    throw const HttpException('No partial content');
  }
  final out = BytesBuilder(copy: false);
  await for (final chunk in response) {
    out.add(chunk);
    if (out.length >= length) break;
  }
  final bytes = out.takeBytes();
  return bytes.length > length
      ? Uint8List.sublistView(bytes, 0, length)
      : bytes;
}

const _discFolders = {
  'VIDEO_TS', 'AUDIO_TS', 'BDMV', 'HVDVD_TS', // DVD, Blu-ray, HD DVD
  'MPEGAV', 'MPEG2', 'VCD', 'SVCD', 'CDDA', // Video CD
};

final _mediaFile = RegExp(
  r'\.(?:VOB|IFO|DAT|MPE?G|M2?TS|TS|MP4|M4V|MKV|AVI|MOV|WMV|MP3|FLAC|WAV)$',
);

/// [isDataDisc] for an image that [read] returns the bytes of.
Future<bool> isDataDiscImage(
  Future<Uint8List> Function(int offset, int length) read,
) async {
  // Volume descriptors, followed by the marks of UDF if there is one: its
  // directories are elsewhere, and Blu-ray discs have only those.
  final volume = await read(16 * _sector, 16 * _sector);
  if (volume.length < 2 * _sector || volume[0] != 1) return false;
  for (var at = 0; at + _sector <= volume.length; at += _sector) {
    final id = String.fromCharCodes(volume, at + 1, at + 6);
    if (at == 0 && id != 'CD001') return false;
    if (id == 'BEA01' || id.startsWith('NSR0')) return false;
  }
  final data = ByteData.sublistView(volume);
  final sector = data.getUint32(156 + 2, Endian.little);
  final length = data.getUint32(156 + 10, Endian.little);
  if (sector == 0 || length == 0 || length > 1 << 20) return false;
  final root = await read(sector * _sector, length);
  if (root.length < length) return false;

  var entries = 0;
  for (var at = 0; at < root.length;) {
    final size = root[at];
    if (size == 0) {
      // Records do not cross sectors; the rest of this one is empty.
      at = (at ~/ _sector + 1) * _sector;
      continue;
    }
    if (size < 34 || at + size > root.length) return false;
    final nameLength = root[at + 32];
    if (33 + nameLength > size) return false;
    final name = String.fromCharCodes(
      root,
      at + 33,
      at + 33 + nameLength,
    ).split(';').first.toUpperCase();
    if (_discFolders.contains(name) || _mediaFile.hasMatch(name)) return false;
    entries++;
    at += size;
  }
  // The first two are the directory itself and its parent.
  return entries > 2;
}
