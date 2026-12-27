import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/loudness_normalization.dart';

class _Scan implements LoudnessScan {
  final measurement = Completer<LoudnessMeasurement?>();
  bool cancelled = false;

  @override
  Future<LoudnessMeasurement?> get result => measurement.future;

  @override
  Future<void> cancel() async {
    cancelled = true;
  }
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('gain targets -23 LUFS and respects true peak and boost limits', () {
    expect(const LoudnessMeasurement(-27, -12).gain, 4);
    expect(const LoudnessMeasurement(-18, -3).gain, -5);
    expect(const LoudnessMeasurement(-35, -2).gain, .5);
    expect(const LoudnessMeasurement(-44, -25).gain, 12);
  });

  test('reads input stats and skips incomplete or silent analysis', () {
    final report = LoudnessMeasurement.fromAnalysisJson(
      '{"input_i":"-29.45","input_tp":"-9.15","output_i":"-24.0"}',
    );
    expect(report?.integrated, -29.45);
    expect(report?.truePeak, -9.15);
    for (final input in [
      '{"input_i":"-29.4"}',
      '{"input_i":"-inf","input_tp":"-inf"}',
      '{"input_i":"-70.0","input_tp":"-60.0"}',
      '{',
    ]) {
      expect(LoudnessMeasurement.fromAnalysisJson(input), isNull);
    }
  });

  test('track changes clear gain and late measurements cannot leak', () async {
    var trackId = '1';
    var format = 'float';
    final tracks = <LoudnessTrack>[];
    final scans = <_Scan>[];
    final applied = <double>[];
    final normalization = LoudnessNormalization(
      read: (property) async => switch (property) {
        'aid' => trackId,
        'audio-out-params/channels' => 'stereo',
        'audio-out-params/format' => format,
        'duration' => '120',
        'seekable' => 'yes',
        _ => '',
      },
      apply: (gain) async => applied.add(gain),
      scan: (track) {
        tracks.add(track);
        final scan = _Scan();
        scans.add(scan);
        return scan;
      },
    );
    addTearDown(normalization.dispose);
    await normalization.setMedia(Uri.parse('https://example.test/movie.mkv'));
    await normalization.refresh();
    expect(scans, isEmpty);
    await normalization.setEnabled(true);
    scans.last.measurement.complete(const LoudnessMeasurement(-27, -12));
    await _settle();
    expect(applied, [4]);

    trackId = '2';
    await normalization.refresh();
    expect(applied, [4, 0]);
    expect(tracks.last.id, 2);
    expect(tracks.last.layout, 'stereo');
    final old = scans.last;
    trackId = '3';
    await normalization.refresh();
    expect(old.cancelled, isTrue);
    old.measurement.complete(const LoudnessMeasurement(-30, -12));
    await _settle();
    expect(applied, [4, 0]);

    scans.last.measurement.complete(const LoudnessMeasurement(-19, -4));
    await _settle();
    expect(applied, [4, 0, -4]);
    await normalization.setEnabled(false);
    expect(applied, [4, 0, -4, 0]);

    await normalization.setEnabled(true);
    expect(applied.last, -4);
    expect(scans, hasLength(3));
    format = 'spdif-dts';
    await normalization.refresh();
    expect(applied.last, 0);
    expect(scans, hasLength(3));
  });
}
