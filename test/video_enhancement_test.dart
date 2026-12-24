import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';
import 'package:openplayx_media/src/video_enhancement.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('off changes nothing', () async {
    expect(enhancementOptions(PlayerEnhancement.off), isEmpty);
    expect(await enhancementShaders(PlayerEnhancement.off), isEmpty);
  });

  test('every mode has its shaders as files', () async {
    for (final mode in PlayerEnhancement.values) {
      final paths = await enhancementShaders(mode);
      expect(paths, hasLength(enhancementShaderNames(mode).length));
      for (final path in paths) {
        final text = await File(path).readAsString();
        expect(text, contains('//!HOOK'));
        // The gpu renderer on OpenGL ES 3.0 has neither.
        expect(text, isNot(contains('//!COMPUTE')));
        expect(text, isNot(contains('//!PARAM')));
        // They are distributed with the app.
        expect(text, contains('Permission is hereby granted'));
      }
    }
  });

  group('load', () {
    const movie = PlayerEnhancement.movie, off = PlayerEnhancement.off;
    const standard = PlayerEnhancement.standard;
    late EnhancementLoad load;
    var dropped = 0;
    setUp(() {
      load = EnhancementLoad();
      dropped = 0;
    });
    void run(
      PlayerEnhancement mode,
      int seconds,
      int drops, {
      bool steady = true,
    }) {
      for (var i = 0; i < seconds; i++) {
        load.sample(mode, dropped += drops, steady: steady);
      }
    }

    test('steps down while pictures keep being dropped', () {
      run(movie, 5, 10);
      expect(load.limit(movie), movie);
      run(movie, 1, 10);
      expect(load.limit(movie), standard);
      run(standard, 6, 10);
      expect(load.limit(movie), off);
      load.reset();
      expect(load.limit(movie), movie);
    });

    test('ignores single drops, seeks and fast playback', () {
      for (var i = 0; i < 10; i++) {
        run(movie, 4, 10);
        run(movie, 1, 0);
      }
      run(movie, 20, 1);
      run(movie, 20, 10, steady: false);
      expect(load.limit(movie), movie);
    });

    test('never turns an enhancement on', () {
      run(movie, 6, 10);
      expect(load.limit(off), off);
    });
  });
}
