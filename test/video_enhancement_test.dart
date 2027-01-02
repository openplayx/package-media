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

  test('lists several shaders the way mpv reads them on each system', () {
    expect(
      shaderList(['/a.glsl', '/b.glsl'], windows: false),
      '/a.glsl:/b.glsl',
    );
    expect(
      shaderList([r'C:\a.glsl', r'C:\b.glsl'], windows: true),
      r'C:\a.glsl;C:\b.glsl',
    );
    expect(shaderList([], windows: true), isEmpty);
  });

  test('sorts videos by resolution', () {
    expect(enhancementResolution(1920, 1080), '1080p');
    expect(enhancementResolution(1920, 800), '1080p');
    expect(enhancementResolution(1440, 1080), '1080p');
    expect(enhancementResolution(1080, 1920), '1080p');
    expect(enhancementResolution(720, 576), '720p');
    expect(enhancementResolution(640, 360), '480p');
    expect(enhancementResolution(3840, 1600), '2160p');
    expect(enhancementResolution(4096, 2160), '2160p');
    expect(enhancementResolution(7680, 4320), '4320p');
    expect(enhancementResolution(1920, 1080, 23.976), '1080p');
    expect(enhancementResolution(1920, 1080, 30), '1080p');
    expect(enhancementResolution(1920, 1080, 50), '1080p60');
    expect(enhancementResolution(1920, 1080, 59.94), '1080p60');
    expect(enhancementResolution(7680, 4320, 60), '4320p60');
    expect(enhancementResolution(0, 0), isNull);
    expect(enhancementResolution(null, 1080), isNull);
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
      String resolution = '1080p',
    }) {
      for (var i = 0; i < seconds; i++) {
        load.sample(mode, resolution, dropped += drops, steady: steady);
      }
    }

    test('steps down while pictures keep being dropped', () {
      run(movie, 5, 10);
      expect(load.limit(movie, '1080p'), movie);
      run(movie, 1, 10);
      expect(load.limit(movie, '1080p'), standard);
      run(standard, 6, 10);
      expect(load.limit(movie, '1080p'), off);
      load.forget('1080p');
      expect(load.limit(movie, '1080p'), movie);
    });

    test('remembers it for other videos of the same resolution', () {
      run(movie, 6, 10, resolution: '2160p');
      load.reset();
      expect(load.limits, {'2160p': standard});
      expect(load.limit(movie, '2160p'), standard);
      expect(load.limit(movie, '1080p'), movie);
      // Kept over a restart, until the viewer tries again.
      final next = EnhancementLoad()..limits = load.limits;
      expect(next.limit(movie, '2160p'), standard);
      next.forget('1080p');
      expect(next.limits, load.limits);
      next.forget('2160p');
      expect(next.limits, isEmpty);
      expect(load.limits, {'2160p': standard});
    });

    test(
      'a film stays enhanced where only 60 pictures a second are too many',
      () {
        run(
          standard,
          6,
          16,
          resolution: enhancementResolution(1920, 1080, 60)!,
        );
        expect(load.limit(standard, '1080p60'), off);
        expect(
          load.limit(standard, enhancementResolution(1920, 1080, 24)),
          standard,
        );
      },
    );

    test('does not count the drops of two resolutions together', () {
      run(movie, 4, 10);
      run(movie, 4, 10, resolution: '2160p');
      expect(load.limits, isEmpty);
    });

    test('ignores single drops, seeks and fast playback', () {
      for (var i = 0; i < 10; i++) {
        run(movie, 4, 10);
        run(movie, 1, 0);
      }
      run(movie, 20, 1);
      run(movie, 20, 10, steady: false);
      expect(load.limit(movie, '1080p'), movie);
    });

    test('never turns an enhancement on', () {
      run(movie, 6, 10);
      expect(load.limit(off, '1080p'), off);
    });
  });

  test('decodes into memory where shaders cannot read the textures', () {
    const android = 'mediacodec,h264_mediacodec-mediacodec-copy';
    expect(
      enhancementHwdec(android, 'android'),
      'h264_mediacodec-mediacodec-copy',
    );
    expect(enhancementHwdec('mediacodec', 'android'), 'mediacodec-copy');
    expect(enhancementHwdec('auto', 'macos'), 'videotoolbox-copy');
    expect(enhancementHwdec('auto', 'windows'), 'auto');
    for (final system in ['android', 'macos', 'windows']) {
      expect(enhancementHwdec('no', system), 'no');
    }
  });
}
