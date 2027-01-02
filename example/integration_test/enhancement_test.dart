import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// Plays a small video in every enhancement on the real renderer: shaders
/// compile, the picture is drawn at its size on screen and keeps its colours.
/// More files in assets/enhancement (OPX_ENHANCEMENT_MEDIA) measure the load.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const media = String.fromEnvironment(
    'OPX_ENHANCEMENT_MEDIA',
    defaultValue: 'sdr-360p',
  );
  const channel = MethodChannel('com.alexmercerind/media_kit_video');
  const columns = 16, rows = 9;

  // Profile builds on a wireless iPhone have no console: read this file with
  // `xcrun devicectl device copy from`.
  final reportFile = File(
    '${Directory.systemTemp.parent.path}/Documents/enhancement.txt',
  );
  if (Platform.isIOS && reportFile.existsSync()) reportFile.deleteSync();
  void report(String line) {
    debugPrint(line);
    if (Platform.isIOS) {
      reportFile.writeAsStringSync('$line\n', mode: FileMode.append);
    }
  }

  tearDownAll(
    () => report(
      'ENHANCEMENT done, failures ${binding.failureMethodsDetails.length}: '
      '${binding.failureMethodsDetails.map((f) => f.details).join('\n')}',
    ),
  );

  // Android phones without an HDR screen show a texture of Flutter.
  if (const bool.fromEnvironment('OPX_ANDROID_TEXTURE')) {
    final messenger = binding.defaultBinaryMessenger;
    messenger.allMessagesHandler = (name, handler, message) {
      if (name == channel.name &&
          channel.codec.decodeMethodCall(message).method ==
              'VideoOutput.HdrPrepare') {
        return Future.value(channel.codec.encodeSuccessEnvelope(false));
      }
      return handler?.call(message) ?? messenger.delegate.send(name, message);
    };
  }

  for (final name in media.split(',')) {
    testWidgets('$name in every enhancement', (tester) async {
      Future<void> wait(int milliseconds) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
        );
        await tester.pump();
      }

      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
      ]);
      final directory = await Directory.systemTemp.createTemp('enhancement');
      final file = File('${directory.path}/$name.mp4');
      final data = await rootBundle.load('assets/enhancement/$name.mp4');
      await file.writeAsBytes(data.buffer.asUint8List());
      final log = File('${directory.path}/mpv.log');
      final backend = MpvBackend(
        // The SDR texture of macos_mpv_backend.dart.
        experimentalMacOSRenderer: Platform.isMacOS ? 'gpu-next' : null,
        mpvOptions: {
          if (Platform.isMacOS) 'cscale': 'bilinear',
          'log-file': log.path,
          'loop-file': 'inf',
          'ao': 'null',
        },
      );
      final boundary = GlobalKey();
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: boundary,
              child: SizedBox.expand(child: PlayerVideoView(backend: backend)),
            ),
          ),
        );
        await tester.runAsync(() => backend.open(file.uri));
        for (var i = 0; i < 80 && backend.value.position.inSeconds < 1; i++) {
          await wait(250);
        }
        expect(backend.value.position.inSeconds, greaterThanOrEqualTo(1));

        Future<(List<double>, List<int>)> picture(String mode) async {
          if (Platform.isIOS) {
            final arguments = {
              'handle': '${await backend.pictureInPictureHandle()}',
              'columns': columns,
              'rows': rows,
            };
            final sample = await channel.invokeListMethod<double>(
              'VideoOutput.HdrSample',
              arguments,
            );
            final status = await channel.invokeMapMethod<String, dynamic>(
              'VideoOutput.HdrStatus',
              arguments,
            );
            return (sample!, (status!['renderSize'] as List).cast<int>());
          }
          late final ui.Image image;
          if (Platform.isAndroid) {
            // Flutter cannot read the native surface of HDR screens.
            final shot = File('${directory.path}/$mode-window.png');
            await backend.saveWindow(shot.path);
            final codec = await ui.instantiateImageCodec(
              await shot.readAsBytes(),
            );
            image = (await codec.getNextFrame()).image;
          } else {
            image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: tester.view.devicePixelRatio);
          }
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final path = '${directory.path}/$mode.png';
          await File(path).writeAsBytes(png!.buffer.asUint8List());
          report('ENHANCEMENT picture $path');
          final bytes = (await image.toByteData())!;
          final sums = List.filled(columns * rows * 3, 0.0);
          final counts = List.filled(columns * rows, 0);
          for (var y = 0; y < image.height; y += 2) {
            for (var x = 0; x < image.width; x += 2) {
              final cell =
                  y * rows ~/ image.height * columns +
                  x * columns ~/ image.width;
              counts[cell]++;
              for (var c = 0; c < 3; c++) {
                sums[cell * 3 + c] +=
                    bytes.getUint8((y * image.width + x) * 4 + c) / 255;
              }
            }
          }
          if (Platform.isAndroid) {
            return (
              [for (var i = 0; i < sums.length; i++) sums[i] / counts[i ~/ 3]],
              [image.width, image.height],
            );
          }
          final rect = tester.widget<SizedBox>(
            find
                .ancestor(
                  of: find.byType(Texture),
                  matching: find.byType(SizedBox),
                )
                .first,
          );
          return (
            [for (var i = 0; i < sums.length; i++) sums[i] / counts[i ~/ 3]],
            [rect.width!.toInt(), rect.height!.toInt()],
          );
        }

        List<double>? plain;
        late List<int> plainSize;
        for (final mode in [
          PlayerEnhancement.off,
          PlayerEnhancement.standard,
          PlayerEnhancement.movie,
          PlayerEnhancement.anime,
          PlayerEnhancement.off,
        ]) {
          await tester.runAsync(backend.play);
          await tester.runAsync(() => backend.setEnhancement(mode));
          expect(backend.activeEnhancement, mode);
          await wait(1500);
          final before = int.parse(
            await backend.getProperty('frame-drop-count'),
          );
          for (var i = 0; i < 16; i++) {
            await wait(250);
          }
          final drops =
              int.parse(await backend.getProperty('frame-drop-count')) - before;
          // mpv leaves out a shader it cannot use without an error.
          final passes = await backend.getProperty('vo-passes');
          expect(passes, switch (mode) {
            PlayerEnhancement.off => isNot(
              anyOf(contains('FidelityFX'), contains('Anime4K')),
            ),
            PlayerEnhancement.standard ||
            PlayerEnhancement.movie => contains('FidelityFX'),
            PlayerEnhancement.anime => contains('Anime4K'),
          }, reason: mode.name);
          // The same picture for every mode, changed while paused.
          await tester.runAsync(backend.pause);
          await tester.runAsync(() => backend.seek(const Duration(seconds: 5)));
          await wait(1500);
          final (colours, size) = (await tester.runAsync(
            () => picture(mode.name),
          ))!;
          var difference = 0.0;
          if (plain == null) {
            plain = colours;
            plainSize = size;
          }
          for (var i = 0; i < columns * rows * 3; i++) {
            difference = max(difference, (colours[i] - plain[i]).abs());
          }
          report(
            'ENHANCEMENT $name ${mode.name}: size $size, drops in 4 s $drops, '
            'largest colour difference ${difference.toStringAsFixed(4)}, '
            'hwdec ${await backend.getProperty('hwdec-current')}, '
            'active ${backend.activeEnhancement.name}',
          );
          expect(difference, lessThan(0.06), reason: mode.name);
          expect(backend.activeEnhancement, mode);
          if (mode == PlayerEnhancement.off) {
            expect(size, plainSize);
          } else if (name == 'sdr-360p') {
            expect(size.first, greaterThan(plainSize.first));
          }
        }
        if (backend.supportsHighlights) {
          await tester.runAsync(backend.play);
          for (final on in [true, false]) {
            final watch = Stopwatch()..start();
            await tester.runAsync(() => backend.setHighlights(on));
            final elapsed = watch.elapsedMilliseconds;
            final before = int.parse(
              await backend.getProperty('frame-drop-count'),
            );
            await wait(3000);
            final status = (await channel.invokeMapMethod<String, dynamic>(
              'VideoOutput.HdrStatus',
              {'handle': '${await backend.pictureInPictureHandle()}'},
            ))!;
            final drops =
                int.parse(await backend.getProperty('frame-drop-count')) -
                before;
            report(
              'ENHANCEMENT $name highlights $on: peak '
              '${status['highlightPeak']}, share ${status['highlightShare']}, '
              'headroom ${status['headroom']}, drops in 3 s $drops, '
              'comparison $elapsed ms, playing ${backend.value.status.name}',
            );
            expect(backend.activeHighlights, on);
            // As far as the display allows at its brightness.
            final headroom = status['headroom'] as double;
            expect(
              status['highlightPeak'],
              on ? closeTo(headroom.clamp(1, 3.5), 0.3) : 1,
            );
          }
        }
        final errors = (await log.readAsLines())
            .where(
              (line) =>
                  RegExp(r'\]\[[ef]\]').hasMatch(line) ||
                  line.contains('dumb mode') ||
                  line.contains('shader') && line.contains('rror'),
            )
            .toList();
        report('ENHANCEMENT log ${errors.join('\n')}');
        expect(
          errors.where(
            (line) =>
                !line.contains('No advanced processing') &&
                // Android's decoder on its way from one output to another.
                !line.contains('_mediacodec: Both surface') &&
                !line.contains('aimagereader] Failed to render buffer') &&
                !line.contains('[lavf]'),
          ),
          isEmpty,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(backend.close);
        await SystemChrome.setPreferredOrientations([]);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
