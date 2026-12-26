import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Changes to mpv are commits in openplayx/mirror-mpv, not patches here (see
// CLAUDE.md). These are left until MPV_REVISION moves to a revision that has
// them (opx-main, e2538baa or later). Only ever remove entries: file -> git blob hash.
const _pending = {
  'tool/patches/android-egl-hdr.patch':
      '6284055e1f5183a5c27bc01ddca75e97dc20993d',
  'tool/patches/apple-mobile.patch': 'f8ff9766413c9fec19d6230e5be87198737c6ac8',
  'tool/patches/dvd-menu-buttons.patch':
      'f5e262623596f299953cbb16907e8b2c95c87854',
  'tool/patches/dvd-subtitle-palette.patch':
      'fd2c74b8a84a1bf0f1e21e6ce95cc20d92026a82',
  'tool/patches/libmpv-renderer-capabilities.patch':
      'a2802192c22ecbb7dd39f02d4ca855497fd4570a',
  'tool/patches/still-menu-seek.patch':
      'ff49d70071a6105818499f8a44e129730df31356',
};

const _hint =
    'Commit mpv changes to openplayx/mirror-mpv and update '
    'MPV_REVISION in tool/build_mpv.sh instead (see CLAUDE.md).';

String _git(List<String> args) {
  final result = Process.runSync('git', args);
  if (result.exitCode != 0) fail('git ${args.join(' ')}: ${result.stderr}');
  return result.stdout as String;
}

// Tracked files and new ones that are not ignored.
List<String> _files() =>
    _git([
          '-c',
          'core.quotePath=false',
          'ls-files',
          '--cached',
          '--others',
          '--exclude-standard',
        ])
        .split('\n')
        .where((path) => path.isNotEmpty && File(path).existsSync())
        .toSet()
        .toList();

void main() {
  test('has no new or changed local patches', () {
    final patches = _files().where(
      (path) =>
          RegExp(r'\.(patch|diff)$').hasMatch(path) ||
          path.startsWith('tool/patches/'),
    );
    for (final path in patches) {
      expect(_pending, contains(path), reason: '$path is a new patch. $_hint');
      expect(
        _git(['hash-object', path]).trim(),
        _pending[path],
        reason: '$path was changed. $_hint',
      );
    }
  });

  test('build scripts apply no other patches', () {
    final apply = RegExp(r'\bgit\b.*\s(apply|am)\s|\bpatch\s+(-\S+\s+)*-p\d');
    final scripts = _files().where(
      (path) =>
          path.startsWith('tool/') && RegExp(r'\.(sh|py|ps1)$').hasMatch(path),
    );
    for (final path in scripts) {
      for (final line in File(path).readAsLinesSync().where(apply.hasMatch)) {
        expect(
          _pending.keys.any(line.contains),
          isTrue,
          reason: '$path: ${line.trim()}\n$_hint',
        );
      }
    }
  });
}
