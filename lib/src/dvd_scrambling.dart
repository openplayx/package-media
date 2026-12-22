import 'dart:io';
import 'dart:math';

const _sector = 2048;
const _windowSectors = 32;

/// Whether the 2048-byte sectors in [bytes] hold CSS-scrambled MPEG packs.
///
/// A scrambled pack keeps its first 128 bytes readable and marks its PES
/// packet with a non-zero scrambling control field; plain discs leave it 0.
bool hasScrambledPacks(List<int> bytes) {
  for (var o = 0; o + _sector <= bytes.length; o += _sector) {
    if (bytes[o] != 0 ||
        bytes[o + 1] != 0 ||
        bytes[o + 2] != 1 ||
        bytes[o + 3] != 0xba ||
        bytes[o + 14] != 0 ||
        bytes[o + 15] != 0 ||
        bytes[o + 16] != 1) {
      continue;
    }
    final stream = bytes[o + 17];
    final audioOrVideo = stream == 0xbd || (stream >= 0xc0 && stream <= 0xef);
    final flags = bytes[o + 20];
    if (audioOrVideo && flags & 0xc0 == 0x80 && flags & 0x30 != 0) return true;
  }
  return false;
}

/// Whether the DVD-Video at [path] (disc folder or `.iso` image) is
/// CSS-scrambled, judged from sectors sampled across its largest titles.
///
/// Unreadable discs count as plain, leaving the error to the player.
Future<bool> isScrambledDvd(String path) async {
  try {
    if (await FileSystemEntity.isFile(path)) {
      return await _sample(File(path), 64);
    }
    final root = Directory(path);
    final vobs = <(File, int)>[];
    await for (final dir in root.list()) {
      final isRootVob = dir is File && _isVob(dir.path);
      if (isRootVob) vobs.add((dir, await dir.length()));
      if (dir is! Directory || _name(dir.path) != 'VIDEO_TS') continue;
      await for (final file in dir.list()) {
        if (file is File && _isVob(file.path)) {
          vobs.add((file, await file.length()));
        }
      }
    }
    vobs.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (file, _) in vobs.take(4)) {
      if (await _sample(file, 16)) return true;
    }
  } on FileSystemException {
    return false;
  }
  return false;
}

String _name(String path) =>
    path.split(RegExp(r'[/\\]')).lastWhere((s) => s.isNotEmpty).toUpperCase();

bool _isVob(String path) => _name(path).endsWith('.VOB');

Future<bool> _sample(File file, int windows) async {
  final input = await file.open();
  try {
    final sectors = await input.length() ~/ _sector;
    final step = max(_windowSectors, sectors ~/ windows);
    for (var at = 0; at < sectors; at += step) {
      await input.setPosition(at * _sector);
      if (hasScrambledPacks(await input.read(_windowSectors * _sector))) {
        return true;
      }
    }
    return false;
  } finally {
    await input.close();
  }
}
