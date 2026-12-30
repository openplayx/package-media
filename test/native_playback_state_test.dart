import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

// Run with LIBMPV_LIBRARY_PATH pointing to the bundled or installed libmpv.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('native playback state', () {
    late Player player;
    late NativePlayer native;
    late File file;

    setUp(() async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['LIBMPV_LIBRARY_PATH'],
      );
      NativePlayer.test = true;
      addTearDown(() => NativePlayer.test = false);
      final directory = await Directory.systemTemp.createTemp(
        'playback-state-',
      );
      addTearDown(() => directory.delete(recursive: true));
      // Ten seconds of silent PCM, independent of network fixtures.
      final bytes = Uint8List(44 + 160000);
      final header = ByteData.sublistView(bytes);
      void tag(int offset, String text) =>
          bytes.setRange(offset, offset + text.length, text.codeUnits);
      tag(0, 'RIFF');
      header.setUint32(4, bytes.length - 8, Endian.little);
      tag(8, 'WAVEfmt ');
      header.setUint32(16, 16, Endian.little);
      header.setUint16(20, 1, Endian.little);
      header.setUint16(22, 1, Endian.little);
      header.setUint32(24, 8000, Endian.little);
      header.setUint32(28, 16000, Endian.little);
      header.setUint16(32, 2, Endian.little);
      header.setUint16(34, 16, Endian.little);
      tag(36, 'data');
      header.setUint32(40, bytes.length - 44, Endian.little);
      file = await File('${directory.path}/silence.wav').writeAsBytes(bytes);
      player = Player();
      addTearDown(player.dispose);
      native = player.platform as NativePlayer;
    });

    Future<void> resumeNatively() async {
      final resumed = player.stream.playing.firstWhere((playing) => playing);
      await native.setProperty('pause', 'no');
      await resumed.timeout(const Duration(seconds: 3));
      expect(await native.getProperty('pause'), 'no');
      expect(player.state.playing, isTrue);
      final position = player.state.position;
      await player.stream.position
          .firstWhere((next) => next > position)
          .timeout(const Duration(seconds: 3));
    }

    test(
      'native resume after pause updates state, stream and progress',
      () async {
        await player.open(Media(file.path));
        await player.pause();
        expect(await native.getProperty('pause'), 'yes');
        expect(player.state.playing, isFalse);

        // Simulate an engine-side change without Player.play()'s optimistic update.
        await resumeNatively();
        await player.pause();
        expect(player.state.playing, isFalse);
      },
    );

    test('opening paused still accepts native play and pause events', () async {
      await player.open(Media(file.path), play: false);
      expect(await native.getProperty('pause'), 'yes');
      expect(player.state.playing, isFalse);
      await resumeNatively();
      final paused = player.stream.playing.firstWhere((playing) => !playing);
      await native.setProperty('pause', 'yes');
      await paused.timeout(const Duration(seconds: 3));
      expect(player.state.playing, isFalse);
    });

    test(
      'custom property observers receive values alongside built-in events',
      () async {
        final paused = Completer<void>();
        final playing = Completer<void>();
        await player.open(Media(file.path), play: false);
        await native.observeProperty('pause', (value) async {
          if (value == 'yes' && !paused.isCompleted) paused.complete();
          if (value == 'no' && !playing.isCompleted) playing.complete();
        });
        await paused.future.timeout(const Duration(seconds: 3));

        await resumeNatively();
        await playing.future.timeout(const Duration(seconds: 3));
        await native.unobserveProperty('pause');
      },
    );

    test(
      'stop ignores pause changes and reopening restores observation',
      () async {
        await player.open(Media(file.path));
        await player.stop();
        await native.setProperty('pause', 'yes');
        await native.setProperty('pause', 'no');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(player.state.playing, isFalse);
        await player.open(Media(file.path), play: false);
        expect(player.state.playing, isFalse);
        await resumeNatively();
      },
    );
  }, skip: Platform.environment['LIBMPV_LIBRARY_PATH'] == null);
}
