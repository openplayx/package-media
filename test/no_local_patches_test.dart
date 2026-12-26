import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Changes to mpv are commits in openplayx/mirror-mpv, not patches here (see
// CLAUDE.md).
const _hint =
    'Commit mpv changes to openplayx/mirror-mpv and update '
    'MPV_REVISION in tool/build_mpv.sh instead (see CLAUDE.md).';

// Tracked files and new ones that are not ignored.
List<String> _files() {
  final result = Process.runSync('git', [
    '-c',
    'core.quotePath=false',
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
  ]);
  if (result.exitCode != 0) fail('git ls-files: ${result.stderr}');
  return (result.stdout as String)
      .split('\n')
      .where((path) => path.isNotEmpty && File(path).existsSync())
      .toSet()
      .toList();
}

void main() {
  test('has no local patches', () {
    final patches = _files().where(
      (path) =>
          RegExp(r'\.(patch|diff)$').hasMatch(path) ||
          path.startsWith('tool/patches/'),
    );
    expect(patches, isEmpty, reason: _hint);
  });

  test('build scripts apply no patches', () {
    final apply = RegExp(r'\bgit\b.*\s(apply|am)\s|\bpatch\s+(-\S+\s+)*-p\d');
    final scripts = _files().where(
      (path) =>
          path.startsWith('tool/') && RegExp(r'\.(sh|py|ps1)$').hasMatch(path),
    );
    expect(
      [
        for (final path in scripts)
          for (final line in File(path).readAsLinesSync())
            if (apply.hasMatch(line)) '$path: ${line.trim()}',
      ],
      isEmpty,
      reason: _hint,
    );
  });
}
