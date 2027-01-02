import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/volume_leveling.dart';
import 'package:openplayx_playback/playback.dart' show PlayerVolumeLeveling;

void main() {
  test('hasVideoTrack distinguishes video from audio-only and album art', () {
    expect(
      VolumeLeveling.hasVideoTrack(
        jsonEncode([
          {'type': 'video', 'id': 1, 'albumart': false, 'image': false},
          {'type': 'audio', 'id': 1},
        ]),
      ),
      isTrue,
    );
    expect(
      VolumeLeveling.hasVideoTrack(
        jsonEncode([
          {'type': 'audio', 'id': 1},
        ]),
      ),
      isFalse,
    );
    expect(
      VolumeLeveling.hasVideoTrack(
        jsonEncode([
          {'type': 'video', 'id': 1, 'albumart': true, 'image': true},
          {'type': 'audio', 'id': 1},
        ]),
      ),
      isFalse,
    );
    expect(VolumeLeveling.hasVideoTrack(''), isFalse);
    expect(VolumeLeveling.hasVideoTrack('{bad'), isFalse);
  });

  test('filter presets target standard and strong dynamic range control', () {
    expect(VolumeLeveling.filterFor(PlayerVolumeLeveling.off), isNull);
    expect(
      VolumeLeveling.filterFor(PlayerVolumeLeveling.standard),
      '@openplayx-leveling:lavfi=[dynaudnorm=f=250:g=11:p=0.9:m=6:r=0.2:n=1:b=1:t=0.005]',
    );
    expect(
      VolumeLeveling.filterFor(PlayerVolumeLeveling.strong),
      '@openplayx-leveling:lavfi=[dynaudnorm=f=200:g=9:p=0.9:m=12:r=0.15:n=1:b=1:t=0.005]',
    );
  });

  test('switches modes live on video, bypasses music and passthrough, and cleans up on track switch', () async {
    var aid = '1';
    var format = 'floatp';
    var tracks = jsonEncode([
      {'type': 'video', 'id': 1, 'albumart': false},
      {'type': 'audio', 'id': 1},
    ]);
    final commands = <List<String>>[];
    final activeEvents = <bool>[];
    final leveling = VolumeLeveling(
      read: (property) async => switch (property) {
        'aid' => aid,
        'audio-out-params/format' => format,
        'audio-params/channels' || 'audio-out-params/channels' => 'stereo',
        'track-list' => tracks,
        _ => '',
      },
      command: (args) async => commands.add(args),
      onActiveChanged: activeEvents.add,
    );
    addTearDown(leveling.dispose);

    await leveling.setOpened(true);
    expect(commands, isEmpty);
    expect(leveling.isActive, isFalse);

    // Off -> Standard
    await leveling.setMode(PlayerVolumeLeveling.standard);
    expect(leveling.isActive, isTrue);
    expect(activeEvents, [true]);
    expect(commands, [
      ['af', 'add', VolumeLeveling.filterFor(PlayerVolumeLeveling.standard)!],
    ]);

    // Standard -> Strong (live switch removes then adds without extra active churn)
    commands.clear();
    await leveling.setMode(PlayerVolumeLeveling.strong);
    expect(leveling.isActive, isTrue);
    expect(activeEvents, [true]);
    expect(commands, [
      ['af', 'remove', '@${VolumeLeveling.label}'],
      ['af', 'add', VolumeLeveling.filterFor(PlayerVolumeLeveling.strong)!],
    ]);

    // Audio passthrough disables filter automatically.
    commands.clear();
    format = 'spdif-dts';
    await leveling.refresh();
    expect(leveling.isActive, isFalse);
    expect(activeEvents, [true, false]);
    expect(commands, [
      ['af', 'remove', '@${VolumeLeveling.label}'],
    ]);

    // Back to PCM re-enables filter.
    commands.clear();
    format = 'floatp';
    await leveling.refresh();
    expect(leveling.isActive, isTrue);
    expect(activeEvents, [true, false, true]);

    // invalidateTrack removes filter before track switch.
    commands.clear();
    await leveling.invalidateTrack();
    expect(leveling.isActive, isFalse);
    expect(commands, [
      ['af', 'remove', '@${VolumeLeveling.label}'],
    ]);

    // Music file with embedded cover art stays bypassed.
    commands.clear();
    tracks = jsonEncode([
      {'type': 'video', 'id': 1, 'albumart': true, 'image': true},
      {'type': 'audio', 'id': 1},
    ]);
    await leveling.refresh();
    expect(leveling.isActive, isFalse);
    expect(commands, isEmpty);

    // Back to video, then turn off.
    tracks = jsonEncode([
      {'type': 'video', 'id': 1},
      {'type': 'audio', 'id': 1},
    ]);
    await leveling.refresh();
    expect(leveling.isActive, isTrue);

    commands.clear();
    await leveling.setMode(PlayerVolumeLeveling.off);
    expect(leveling.isActive, isFalse);
    expect(commands, [
      ['af', 'remove', '@${VolumeLeveling.label}'],
    ]);
  });

  const strong = PlayerVolumeLeveling.strong;
  const dynaudnorm = 'dynaudnorm=f=200:g=9:p=0.9:m=12:r=0.15:n=1:b=1:t=0.005';

  test('strong raises the centre of 5.1 and 7.1 mixed down to stereo', () {
    String? filter(String source, {String output = 'stereo'}) =>
        VolumeLeveling.filterFor(strong, source: source, output: output);
    String boosted(String source, String surrounds) =>
        '@openplayx-leveling:lavfi=[aformat=sample_fmts=fltp,'
        'pan=$source|FL=FL|FR=FR|FC=1.4*FC|LFE=LFE|$surrounds,$dynaudnorm]';
    const plain = '@openplayx-leveling:lavfi=[$dynaudnorm]';

    expect(filter('5.1'), boosted('5.1', 'BL=BL|BR=BR'));
    expect(filter('5.1(side)'), boosted('5.1(side)', 'SL=SL|SR=SR'));
    expect(filter('7.1'), boosted('7.1', 'BL=BL|BR=BR|SL=SL|SR=SR'));
    for (final source in ['', 'mono', 'stereo', '3.0', '7.1(wide)']) {
      expect(filter(source), plain, reason: source);
    }
    for (final output in ['', 'mono', '5.1', '7.1']) {
      expect(filter('5.1', output: output), plain, reason: output);
    }
    expect(
      VolumeLeveling.filterFor(
        PlayerVolumeLeveling.standard,
        source: '5.1',
        output: 'stereo',
      ),
      VolumeLeveling.filterFor(PlayerVolumeLeveling.standard),
    );
  });

  test('follows the channels of the track and the output device', () async {
    final properties = {
      'aid': '1',
      'audio-out-params/format': 'floatp',
      'audio-params/channels': '5.1(side)',
      'audio-out-params/channels': 'stereo',
      'track-list': jsonEncode([
        {'type': 'video', 'id': 1},
        {'type': 'audio', 'id': 1},
      ]),
    };
    final commands = <List<String>>[];
    final activeEvents = <bool>[];
    final leveling = VolumeLeveling(
      read: (property) async => properties[property] ?? '',
      command: (args) async => commands.add(args),
      onActiveChanged: activeEvents.add,
    );
    addTearDown(leveling.dispose);
    const remove = ['af', 'remove', '@openplayx-leveling'];
    List<String> add(String source) => [
      'af',
      'add',
      VolumeLeveling.filterFor(strong, source: source, output: 'stereo')!,
    ];

    await leveling.setOpened(true);
    await leveling.setMode(strong);
    expect(commands, [add('5.1(side)')]);

    // Nothing changed: the filter stays, so the sound is not interrupted.
    commands.clear();
    await leveling.refresh();
    expect(commands, isEmpty);

    // Headphones -> HDMI receiver -> headphones.
    properties['audio-out-params/channels'] = '5.1(side)';
    await leveling.refresh();
    expect(commands, [remove, add('')]);
    commands.clear();
    properties['audio-out-params/channels'] = 'stereo';
    await leveling.refresh();
    expect(commands, [remove, add('5.1(side)')]);

    // Another audio track.
    commands.clear();
    properties['audio-params/channels'] = 'stereo';
    await leveling.refresh();
    expect(commands, [remove, add('stereo')]);
    expect(activeEvents, [true]);

    // A new track whose decoder has not started: the output is still that of
    // the track before it.
    commands.clear();
    await leveling.invalidateTrack();
    properties['audio-params/channels'] = '';
    await leveling.refresh();
    expect(commands, [remove]);
    properties['audio-params/channels'] = '7.1';
    await leveling.refresh();
    expect(commands, [remove, add('7.1')]);

    // mpv does not report a format that is gone for a moment: the filter
    // comes without another refresh.
    commands.clear();
    await leveling.invalidateTrack();
    properties['audio-out-params/format'] = '';
    await leveling.refresh();
    expect(commands, [remove]);
    properties['audio-out-params/format'] = 'floatp';
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(commands, [remove, add('7.1')]);

    // Passthrough and music have no filter at all.
    commands.clear();
    properties['audio-params/channels'] = '5.1(side)';
    properties['audio-out-params/format'] = 'spdif-ac3';
    await leveling.refresh();
    expect(commands, [remove]);
    commands.clear();
    properties['audio-out-params/format'] = 'floatp';
    properties['track-list'] = jsonEncode([
      {'type': 'audio', 'id': 1},
    ]);
    await leveling.refresh();
    expect(commands, isEmpty);
  });
}
