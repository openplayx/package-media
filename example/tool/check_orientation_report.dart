import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;

import 'orientation_pixels.dart';

void main(List<String> args) {
  final path = File(args.single);
  final report = jsonDecode(path.readAsStringSync()) as Map<String, dynamic>;
  final observations = (report['observations'] as List)
      .cast<Map<String, dynamic>>();
  var failures = 0, passed = 0, unsupported = 0;
  for (final record in observations) {
    if (record['status'] == 'unsupported') {
      unsupported++;
      continue;
    }
    try {
      if (record['status'] == 'failed') throw StateError('${record['error']}');
      record['pixels'] = orientationPixels(
        img.decodePng(File(record['screenshot'] as String).readAsBytesSync())!,
        (record['colors'] as List).cast<String>(),
        (record['width'] as num) / (record['height'] as num),
      );
      record['status'] = 'passed';
      passed++;
    } catch (error) {
      failures++;
      record.addAll({'status': 'failed', 'error': '$error'});
    }
  }
  report['status'] = failures == 0 && passed > 0 ? 'passed' : 'failed';
  report['counts'] = {
    'passed': passed,
    'unsupported': unsupported,
    'failed': failures,
  };
  path.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln(
    '${report['platform']}: $passed passed, $unsupported unsupported, $failures failed',
  );
  if (failures > 0 || passed == 0) exitCode = 1;
}
