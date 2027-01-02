import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

/// A flash of the last video is short and does not come every time.
const _rounds = int.fromEnvironment('ROUNDS', defaultValue: 8);

/// The extension picks the engine. libVLC takes `.vlc` for a playlist.
const _extension = {MediaEngine.mpv: 'for-mpv', MediaEngine.vlc: 'for-vlc'};

enum _Picture { red, blue, black, other }

/// The colour in the middle of [image].
Future<_Picture> _pictureOf(ui.Image image) async {
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final at = (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
  image.dispose();
  final r = bytes.getUint8(at),
      g = bytes.getUint8(at + 1),
      b = bytes.getUint8(at + 2);
  if (r < 40 && g < 40 && b < 40) return _Picture.black;
  if (r > 150 && g < 90 && b < 90) return _Picture.red;
  if (b > 150 && r < 90 && g < 90) return _Picture.blue;
  return _Picture.other;
}

/// What happens between the red video and the blue one.
enum _Between { nothing, stop, failure }

/// Opens a blue video after a red one, as the App does: with the engine the
/// router picks. Once the red one is gone, only black may be seen until the
/// blue one's first picture (OPENP-495).
///
/// The blue one comes from a server that holds its pictures back for a while,
/// as a distant one does: its size is known long before its first picture.
///
/// An output drawn by Flutter, which includes an AndroidView, is looked at. Of
/// other native views this only sees when they are covered, and what picture
/// the engine has once they are not; of libVLC's only when.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  const mpv = MediaEngine.mpv, vlc = MediaEngine.vlc;
  for (final (from, to, next, between) in [
    for (final engine in [mpv, vlc]) ...[
      (engine, engine, 'blue', _Between.nothing),
      (engine, engine, 'blue-4x3', _Between.nothing),
      (engine, engine, 'blue', _Between.stop),
      (engine, engine, 'blue', _Between.failure),
    ],
    (mpv, vlc, 'blue', _Between.nothing),
    (vlc, mpv, 'blue', _Between.nothing),
  ]) {
    final name = '${from.name} to ${to.name}, $next, ${between.name}';
    testWidgets('the last video does not stay: $name', (tester) async {
      final directory = await Directory.systemTemp.createTemp('video_switch');
      Future<File> copy(String name, MediaEngine engine) async {
        final data = await rootBundle.load('assets/video_switch/$name.mp4');
        final file = File('${directory.path}/$name.${_extension[engine]}');
        await file.writeAsBytes(data.buffer.asUint8List());
        return file;
      }

      final red = (await copy('red', from)).uri;
      final server = await _SlowServer.start(
        await copy(next, to),
        _extension[to]!,
      );
      final backend = RoutedPlayerBackend(
        router: const EngineRouter(
          byExtension: {'for-vlc': vlc, 'for-mpv': mpv},
        ),
        fallback: false,
      );
      final boundary = GlobalKey();
      // What an engine that cannot be asked shows: the blue one only once the
      // red one has been covered.
      var opened = _Picture.red, coming = _Picture.red;
      PlayerBackend? output;

      bool native() => find
          .byWidgetPredicate(
            (w) => w is UiKitView || w is AppKitView || w is PlatformViewLink,
          )
          .evaluate()
          .isNotEmpty;

      bool covered() => find
          .descendant(
            of: find.byType(ValueListenableBuilder<bool>),
            matching: find.byType(ColoredBox),
          )
          .evaluate()
          .isNotEmpty;

      /// Null when a native view has nothing to copy.
      Future<_Picture?> look() async {
        do {
          await tester.pump();
        } while (boundary.currentContext == null);
        if (native()) {
          if (covered()) {
            opened = coming;
            output = backend.inner;
            return _Picture.black;
          }
          // VLCKit ends the App when it has no picture to copy. A new engine
          // has none to show before it was covered for the first time.
          if (backend.engine == vlc) {
            return identical(backend.inner, output) ? opened : _Picture.black;
          }
          try {
            return await _pictureOf(
              await decodeImageFromList(await backend.takeSnapshot()),
            );
          } catch (_) {
            return null;
          }
        }
        return _pictureOf(
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 0.1),
        );
      }

      /// What is seen until [picture] and since when, without repetitions.
      Future<List<(_Picture, int)>> until(_Picture picture) async {
        final seen = <(_Picture, int)>[];
        final clock = Stopwatch()..start();
        while (clock.elapsed < const Duration(seconds: 20)) {
          final now = await look();
          if (now == null) continue;
          if (seen.lastOrNull?.$1 != now) {
            seen.add((now, clock.elapsedMilliseconds));
          }
          if (now == picture) return seen;
        }
        fail(
          '$picture was not shown within 20 seconds, but $seen; ${backend.value.status} '
          'at ${backend.value.position}, '
          '${find.byType(Texture).evaluate().length} textures',
        );
      }

      /// libVLC can be told to play once its output is there.
      Future<void> play(Uri uri) async {
        await backend.open(uri);
        while (boundary.currentContext != null && !await _tryPlay(backend)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: boundary,
              child: ColoredBox(
                color: const Color(0xFF000000),
                child: SizedBox.expand(
                  child: PlayerVideoView(backend: backend),
                ),
              ),
            ),
          ),
        );
        for (var round = 1; round <= _rounds; round++) {
          opened = coming = _Picture.red;
          unawaited(play(red));
          for (var i = 0; round == 1 && i < 100; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (await look() == _Picture.red) break;
          }
          await until(_Picture.red);
          switch (between) {
            case _Between.nothing:
              break;
            case _Between.stop:
              await backend.stop();
            case _Between.failure:
              unawaited(
                backend
                    .open(
                      server.uri.replace(path: '/missing.${_extension[to]}'),
                    )
                    .catchError((Object _) {}),
              );
              await tester.pump(const Duration(seconds: 1));
          }
          server.hold();
          coming = _Picture.blue;
          unawaited(play(server.uri));
          final seen = await until(_Picture.blue);
          debugPrint(
            'VIDEO SWITCH $name, round $round${native() ? ' (native)' : ''}: '
            '${seen.map((s) => '${s.$1.name} from ${s.$2} ms').join(', ')}',
          );
          final after = seen.skipWhile((s) => s.$1 == _Picture.red).toList();
          expect(after.first.$1, _Picture.black, reason: 'It stayed: $seen');
          expect(server.held, isFalse, reason: 'Uncovered too early: $seen');
          expect(after.map((s) => s.$1), [_Picture.black, _Picture.blue]);

          // Pausing, seeking and going on never hide the picture.
          Matcher still() =>
              native() ? isNot(_Picture.black) : equals(_Picture.blue);
          await backend.pause();
          for (var i = 0; i < 5; i++) {
            expect(await look(), still());
          }
          unawaited(backend.seek(const Duration(seconds: 20)));
          for (var i = 0; i < 20; i++) {
            expect(await look(), still());
          }
          await backend.play();
          for (var i = 0; i < 10; i++) {
            expect(await look(), still());
          }
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        await backend.close();
        await server.close();
        await directory.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 60 + 5 * _rounds)));
  }
}

Future<bool> _tryPlay(PlayerBackend backend) async {
  try {
    await backend.play();
    return true;
  } on StateError {
    return false;
  }
}

/// Serves one MP4 with its index at the start, and holds the pictures back for
/// [_wait] after [hold].
class _SlowServer {
  _SlowServer._(this._server, this._bytes, this._name) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<_SlowServer> start(File file, String name) async =>
      _SlowServer._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        await file.readAsBytes(),
        name,
      );

  static const _wait = Duration(milliseconds: 1500);

  final HttpServer _server;
  final Uint8List _bytes;

  /// The extension of the film.
  final String _name;
  var _free = Future<void>.value();

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/film.$_name');

  /// Whether no picture has been sent since [hold].
  var held = false;

  void hold() {
    held = true;
    _free = Future<void>.delayed(_wait, () => held = false);
  }

  /// Where the pictures begin: after the header of the mdat box.
  late final _pictures = () {
    final data = ByteData.sublistView(_bytes);
    var at = 0;
    while (String.fromCharCodes(_bytes, at + 4, at + 8) != 'mdat') {
      at += data.getUint32(at);
    }
    return at + 8;
  }();

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    if (!request.uri.path.startsWith('/film.')) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final range = RegExp(r'bytes=(\d+)-')
        .firstMatch(request.headers.value('range') ?? '');
    final from = int.parse(range?.group(1) ?? '0');
    try {
      response.headers.contentType = ContentType('video', 'mp4');
      response.headers.set('accept-ranges', 'bytes');
      if (range != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          'content-range',
          'bytes $from-${_bytes.length - 1}/${_bytes.length}',
        );
      }
      response.contentLength = _bytes.length - from;
      if (from < _pictures) {
        response.add(Uint8List.sublistView(_bytes, from, _pictures));
      }
      await response.flush();
      await _free;
      response.add(
        Uint8List.sublistView(_bytes, from < _pictures ? _pictures : from),
      );
      await response.close();
    } catch (_) {
      // The player asks for another part.
    }
  }

  Future<void> close() => _server.close(force: true);
}
