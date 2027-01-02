// Volume leveling on a real libmpv: the strong preset raises the centre only
// while a 5.1/7.1 track is mixed down to stereo.
//
//   ffmpeg -f lavfi -i testsrc=s=160x90:r=10:d=40 \
//     -f lavfi -i "sine=1000:d=40,pan=5.1|FL=c0|FR=c0|FC=c0|LFE=c0|BL=c0|BR=c0" \
//     -filter_complex "[1:a]asplit=4[a][b][c][d];[a]aformat=channel_layouts=5.1(side)[s];
//       [b]pan=7.1|FL=FL|FR=FR|FC=FC|LFE=LFE|BL=BL|BR=BR|SL=BL|SR=BR[e];
//       [c]pan=stereo|FL=FL|FR=FR[t]" \
//     -map 0:v -map "[s]" -map "[e]" -map "[t]" -map "[d]" -c:v mpeg4 \
//     -c:a:0 ac3 -c:a:1 flac -c:a:2 flac -c:a:3 flac surround.mkv
//   flutter test integration_test/volume_leveling_test.dart -d macos \
//     --dart-define=OPX_SURROUND_SAMPLE=<file:// or http:// URL of surround.mkv>
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

const _sample = String.fromEnvironment('OPX_SURROUND_SAMPLE');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the centre boost follows the track and the output', (
    tester,
  ) async {
    final backend = MpvBackend(
      mpvOptions: const {'ao': 'null', 'audio-channels': 'stereo'},
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PlayerVideoView(backend: backend),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      backend.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    });

    /// Waits for the filter and for playback to go on with it.
    Future<void> expectFilter(
      String step, {
      String? pan,
      bool on = true,
    }) async {
      var af = '';
      bool matches() =>
          af.contains('dynaudnorm') == on &&
          (pan == null
              ? !af.contains('pan=')
              : af.contains('pan=$pan|') && af.contains('FC=1.4*FC'));
      final watch = Stopwatch()..start();
      do {
        await tester.pump(const Duration(milliseconds: 100));
        af = await backend.getProperty('af');
      } while (!matches() && watch.elapsed < const Duration(seconds: 8));
      // Still so once everything has settled: no adding and removing in turn.
      await tester.pump(const Duration(milliseconds: 500));
      af = await backend.getProperty('af');
      debugPrint(
        'OPX_LEVELING $step in=${await backend.getProperty('audio-params/channels')} '
        'out=${await backend.getProperty('audio-out-params/channels')} '
        'format=${await backend.getProperty('audio-out-params/format')} af=$af',
      );
      expect(matches(), isTrue, reason: '$step: af=$af');
      final from = backend.value.position;
      final playing = Stopwatch()..start();
      while (backend.value.position <= from &&
          playing.elapsed < const Duration(seconds: 5)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(backend.value.position, greaterThan(from), reason: step);
    }

    await backend.setVolumeLeveling(PlayerVolumeLeveling.strong);
    await backend.open(Uri.parse(_sample));
    await expectFilter('5.1(side)', pan: '5.1(side)');
    await backend.setProperty('aid', '2');
    await expectFilter('7.1', pan: '7.1');
    await backend.setProperty('aid', '3');
    await expectFilter('stereo track');
    await backend.setProperty('aid', '4');
    await expectFilter('5.1', pan: '5.1');

    await backend.setProperty('audio-channels', '5.1');
    await backend.setProperty('ao', 'null');
    await expectFilter('5.1 output');
    await backend.setProperty('audio-channels', 'stereo');
    await expectFilter('stereo output again', pan: '5.1');

    await backend.setVolumeLeveling(PlayerVolumeLeveling.standard);
    await expectFilter('standard');
    await backend.setVolumeLeveling(PlayerVolumeLeveling.off);
    await expectFilter('off', on: false);
    await backend.setVolumeLeveling(PlayerVolumeLeveling.strong);
    await expectFilter('strong again', pan: '5.1');

    // The way the app changes tracks, back and forth.
    final tracks = await backend.getAudioTracks();
    for (var round = 1; round <= 3; round++) {
      await backend.setAudioTrack(tracks.first.id);
      await expectFilter('first track $round', pan: '5.1(side)');
      await backend.setAudioTrack(tracks[2].id);
      await expectFilter('stereo track $round');
    }
  }, skip: _sample.isEmpty);
}
