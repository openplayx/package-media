import 'dart:io';
import 'dart:typed_data';

const _sector = 2048;

/// Whether the DVD-Video at [path] (disc folder or `.iso` image) has a menu.
///
/// Without one, a disc started from the beginning plays whichever title comes
/// first, often a trailer. Unreadable discs count as having none.
Future<bool> hasDvdMenu(String path) async {
  try {
    if (await FileSystemEntity.isFile(path)) return await _imageHasMenu(path);
    await for (final entry in Directory(path).list()) {
      if (entry is File && await _fileHasMenu(entry)) return true;
      if (entry is! Directory || _name(entry.path) != 'VIDEO_TS') continue;
      await for (final file in entry.list()) {
        if (file is File && await _fileHasMenu(file)) return true;
      }
    }
  } on FileSystemException {
    return false;
  }
  return false;
}

/// Whether an IFO file starting with [header] names a menu: the first sector
/// of its menu video is not 0.
bool ifoHasMenu(Uint8List header) {
  if (header.length < 0xc4) return false;
  final magic = String.fromCharCodes(header, 0, 12);
  if (magic != 'DVDVIDEO-VMG' && magic != 'DVDVIDEO-VTS') return false;
  return ByteData.sublistView(header).getUint32(0xc0) != 0;
}

String _name(String path) =>
    path.split(RegExp(r'[/\\]')).lastWhere((s) => s.isNotEmpty).toUpperCase();

Future<bool> _fileHasMenu(File file) async {
  if (!_name(file.path).endsWith('.IFO')) return false;
  final input = await file.open();
  try {
    return ifoHasMenu(await input.read(_sector));
  } finally {
    await input.close();
  }
}

Future<bool> _imageHasMenu(String path) async {
  final input = await File(path).open();
  try {
    await for (final file in _imageFiles(input)) {
      if (file.name.endsWith('.IFO') &&
          ifoHasMenu(await _read(input, file.sector, _sector))) {
        return true;
      }
    }
    return false;
  } finally {
    await input.close();
  }
}

/// The contents of the IFO file [name] (upper case) of the DVD-Video at
/// [path] (disc folder or `.iso` image), or null without one.
Future<Uint8List?> readIfo(String path, String name) async {
  if (await FileSystemEntity.isFile(path)) {
    final input = await File(path).open();
    try {
      await for (final file in _imageFiles(input)) {
        if (file.name != name) continue;
        return await _read(input, file.sector, file.length);
      }
    } finally {
      await input.close();
    }
    return null;
  }
  await for (final entry in Directory(path).list()) {
    if (entry is File && _name(entry.path) == name) return entry.readAsBytes();
    if (entry is! Directory || _name(entry.path) != 'VIDEO_TS') continue;
    await for (final file in entry.list()) {
      if (file is File && _name(file.path) == name) return file.readAsBytes();
    }
  }
  return null;
}

Future<Uint8List> _read(RandomAccessFile input, int sector, int length) async {
  await input.setPosition(sector * _sector);
  return input.read(length);
}

/// The files of VIDEO_TS, through the ISO 9660 directory that DVD-Video
/// images have next to UDF.
Stream<({String name, int sector, int length})> _imageFiles(
  RandomAccessFile input,
) async* {
  final volume = await _read(input, 16, _sector);
  if (volume.length < _sector ||
      String.fromCharCodes(volume, 1, 6) != 'CD001') {
    return;
  }
  final root = _entries(Uint8List.sublistView(volume, 156, 190)).firstOrNull;
  if (root == null) return;
  for (final dir in _entries(await _read(input, root.sector, root.length))) {
    if (dir.name != 'VIDEO_TS') continue;
    yield* Stream.fromIterable(
      _entries(await _read(input, dir.sector, dir.length)),
    );
  }
}

/// The records of an ISO 9660 directory.
Iterable<({String name, int sector, int length})> _entries(
  Uint8List bytes,
) sync* {
  final data = ByteData.sublistView(bytes);
  for (var at = 0; at + 33 < bytes.length;) {
    final size = bytes[at];
    if (size == 0) {
      // Records do not cross sectors; the rest of this one is empty.
      at = (at ~/ _sector + 1) * _sector;
      continue;
    }
    final nameEnd = at + 33 + bytes[at + 32];
    if (size < 34 || nameEnd > bytes.length) return;
    final name = String.fromCharCodes(bytes, at + 33, nameEnd);
    // A directory is at most a few sectors; a larger length is broken.
    final length = data.getUint32(at + 10, Endian.little);
    yield (
      name: name.split(';').first.toUpperCase(),
      sector: data.getUint32(at + 2, Endian.little),
      length: length < 1 << 20 ? length : 1 << 20,
    );
    at += size;
  }
}
