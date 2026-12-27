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

  test(
    'switches modes live on video, bypasses music and passthrough, and cleans up on track switch',
    () async {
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
    },
  );
}
