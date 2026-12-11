import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;

import 'orientation_pixels.dart';

class NativeSurfaceCaptureUnavailable implements Exception {
  const NativeSurfaceCaptureUnavailable();
  @override
  String toString() =>
      'Flutter layer omits this native surface; use native GPU/pixel-buffer regression or explicitly authorize --desktop-capture';
}

/// From example/: dart run tool/test_video_orientation.dart DEVICE OUTPUT
/// --platform=android|ios|tvos|macos|linux|windows --engines=auto,vlc
/// --fixtures=PATH --only=sdr-landscape,rotate-90 --flutter=FLUTTER_BIN
Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--check') {
    orientationPixels(img.decodePng(File(args[1]).readAsBytesSync())!, [
      'red',
      'green',
      'blue',
      'yellow',
    ], 2);
    stdout.writeln('PASS: ${args[1]}');
    return;
  }
  final options = <String, String>{};
  final positional = <String>[];
  for (final arg in args) {
    if (arg == '--android') {
      options['platform'] = 'android';
    } else if (arg == '--desktop-capture') {
      options['capture'] = 'desktop';
    } else if (arg.startsWith('--') && arg.contains('=')) {
      final index = arg.indexOf('=');
      options[arg.substring(2, index)] = arg.substring(index + 1);
    } else {
      positional.add(arg);
    }
  }
  if (positional.isEmpty) throw ArgumentError('Expected DEVICE [OUTPUT]');
  final device = positional.first;
  final platform =
      options['platform'] ??
      (['macos', 'linux', 'windows'].contains(device) ? device : 'ios');
  final output = positional.length > 1
      ? Directory(positional[1]).absolute
      : Directory.systemTemp.createTempSync('opx-orientation-$platform-');
  output.createSync(recursive: true);
  final root = Directory.current.parent;
  final fixtures = Directory(options['fixtures'] ?? '${output.path}/fixtures')
      .absolute;
  if (!File('${fixtures.path}/cases.json').existsSync()) {
    final result = await Process.run('python3', [
      '${root.path}/tool/prepare_orientation.py',
      fixtures.path,
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
  }
  final only = options['only']?.split(',');
  final samples =
      (jsonDecode(File('${fixtures.path}/cases.json').readAsStringSync())
              as List)
          .cast<Map<String, dynamic>>()
          .where((s) => only == null || only.contains(s['id']))
          .toList();
  if (samples.isEmpty) throw ArgumentError('No selected orientation fixtures');
  final engines = (options['engines'] ?? 'auto,vlc').split(',');
  final defines = File('${output.path}/defines.json')
    ..writeAsStringSync(
      jsonEncode({
        'OPX_ORIENTATION_CASES_B64': base64Encode(
          utf8.encode(jsonEncode(samples)),
        ),
        'OPX_ORIENTATION_ENGINES': engines.join(','),
        'OPX_ORIENTATION_HOLD_MS': 4000,
        'OPX_ORIENTATION_CAPTURE': options['capture'] ?? 'layer',
      }),
    );
  final macCapture = File('${output.path}/capture-window');
  if (platform == 'macos' && options['capture'] == 'desktop') {
    final built = await Process.run('swiftc', [
      '${root.path}/tool/capture_orientation.swift',
      '-o',
      macCapture.path,
    ]);
    if (built.exitCode != 0) throw StateError('${built.stderr}');
    final permission = await Process.run(macCapture.path, [
      '--check-permission',
    ]);
    if (permission.exitCode != 0) {
      File('${output.path}/report.json').writeAsStringSync(
        jsonEncode({
          'platform': platform,
          'device': device,
          'status': 'blocked',
          'reason': '${permission.stderr}',
          'observations': [],
        }),
      );
      throw StateError('${permission.stderr}');
    }
  }
  final log = File('${output.path}/flutter.log').openWrite();
  final observations = <Map<String, dynamic>>[];
  final failures = <String>[];
  var done = false;
  final process = await Process.start(options['flutter'] ?? 'flutter', [
    'run',
    '-d',
    device,
    '-t',
    'lib/orientation_probe.dart',
    '--dart-define-from-file=${defines.path}',
  ]);
  final stderrDone = process.stderr
      .transform(utf8.decoder)
      .listen(log.write)
      .asFuture<void>();
  try {
    await for (final line
        in process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      log.writeln(line);
      final match = RegExp(
        r'(ORIENTATION_CAPTURE_READY|ORIENTATION_CASE_ERROR|ORIENTATION_DONE) ([A-Za-z0-9+/=]+)',
      ).firstMatch(line);
      if (match == null) continue;
      final record = (jsonDecode(utf8.decode(base64Decode(match[2]!))) as Map)
          .cast<String, dynamic>();
      if (match[1] == 'ORIENTATION_DONE') {
        done = true;
        continue;
      }
      if (match[1] == 'ORIENTATION_CASE_ERROR') {
        failures.add('${record['engine']}/${record['id']}: ${record['error']}');
        observations.add({...record, 'status': 'failed'});
        continue;
      }
      final name = '${record['engine']}-${record['id']}-${record['phase']}';
      final screenshot = File('${output.path}/$name.png');
      try {
        await captureDisplay(
          platform,
          device,
          record,
          screenshot,
          macCapture,
          root,
        );
        final colors = orientationPixels(
          img.decodePng(screenshot.readAsBytesSync())!,
          (record['colors'] as List).cast<String>(),
          (record['width'] as num) / (record['height'] as num),
        );
        observations.add({
          ...record,
          'status': 'passed',
          'pixels': colors,
          'screenshot': screenshot.path,
        });
        stdout.writeln('PASS $platform $name (${record['renderer']})');
      } catch (error) {
        failures.add('$name: $error');
        observations.add({
          ...record,
          'status': error is NativeSurfaceCaptureUnavailable
              ? 'blocked'
              : 'failed',
          'error': '$error',
          'screenshot': screenshot.path,
        });
        stdout.writeln(
          '${error is NativeSurfaceCaptureUnavailable ? 'BLOCKED' : 'FAIL'} $platform $name: $error',
        );
      }
    }
  } finally {
    await stderrDone;
    await log.close();
  }
  final code = await process.exitCode;
  if (!done) {
    failures.add(
      'Missing completion marker (process exit $code); see flutter.log',
    );
  }
  for (final engine in engines) {
    for (final sample in samples) {
      for (final phase in ['paused', 'after-seek']) {
        if (!observations.any(
          (r) =>
              r['engine'] == engine &&
              r['id'] == sample['id'] &&
              r['phase'] == phase,
        )) {
          failures.add('Missing capture: $engine/${sample['id']}/$phase');
        }
      }
    }
  }
  File('${output.path}/report.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'platform': platform,
      'device': device,
      'observations': observations,
      'failures': failures,
      'status': failures.isEmpty
          ? 'passed'
          : observations.any((r) => r['status'] == 'failed') || !done
          ? 'failed'
          : observations.any((r) => r['status'] == 'blocked')
          ? 'blocked'
          : 'failed',
    }),
  );
  if (failures.isNotEmpty) {
    throw StateError(
      '${failures.join('\n')}\nReport: ${output.path}/report.json',
    );
  }
  stdout.writeln(
    'PASS ${observations.length} displayed frames; report: ${output.path}/report.json',
  );
}

Future<void> captureDisplay(
  String platform,
  String device,
  Map<String, dynamic> record,
  File screenshot,
  File macCapture,
  Directory root,
) async {
  ProcessResult result;
  if (record['captureMode'] == 'layer') {
    if (record['nativeSurface'] == true) {
      throw const NativeSurfaceCaptureUnavailable();
    }
    final path = record['layerPath'] as String?;
    if (path == null) throw StateError('Missing Flutter layer artifact');
    if (platform == 'android') {
      result = await Process.run('adb', [
        '-s',
        device,
        'exec-out',
        'run-as',
        'com.openplayx.openplayx_media_example',
        'cat',
        path,
      ], stdoutEncoding: null);
      if (result.exitCode != 0) throw StateError('${result.stderr}');
      screenshot.writeAsBytesSync(result.stdout as List<int>);
    } else {
      File(path).copySync(screenshot.path);
    }
    return;
  }
  switch (platform) {
    case 'android':
      result = await Process.run('adb', [
        '-s',
        device,
        'exec-out',
        'screencap',
        '-p',
      ], stdoutEncoding: null);
      if (result.exitCode == 0) {
        screenshot.writeAsBytesSync(result.stdout as List<int>);
      }
    case 'macos':
      result = await Process.run(macCapture.path, [
        '${record['pid']}',
        screenshot.path,
      ]);
    case 'linux':
      result = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-f',
        'x11grab',
        '-video_size',
        Platform.environment['OPX_ORIENTATION_SCREEN'] ?? '1280x720',
        '-i',
        Platform.environment['DISPLAY'] ?? ':99',
        '-frames:v',
        '1',
        '-y',
        screenshot.path,
      ]);
    case 'windows':
      result = await Process.run('powershell', [
        '-NoProfile',
        '-File',
        '${root.path}/tool/capture_orientation.ps1',
        '-ProcessId',
        '${record['pid']}',
        '-VideoName',
        'orientation-${record['file']}',
        '-Output',
        screenshot.path,
      ]);
    case 'ios':
    case 'tvos':
      result = await Process.run('xcrun', [
        'devicectl',
        'device',
        'capture',
        'screenshot',
        '--device',
        device,
        '--destination',
        screenshot.path,
      ]);
      if (result.exitCode != 0) {
        result = await Process.run('xcrun', [
          'simctl',
          'io',
          device,
          'screenshot',
          screenshot.path,
        ]);
      }
    default:
      throw ArgumentError('Unsupported capture platform $platform');
  }
  if (result.exitCode != 0) throw StateError('${result.stderr}');
}
