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
        'file-size' => '10485760',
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

  test(
    'suspending clears gain, cancels scans, and restores cached gain when resumed',
    () async {
      final scans = <_Scan>[];
      final applied = <double>[];
      final normalization = LoudnessNormalization(
        read: (property) async => switch (property) {
          'aid' => '1',
          'audio-out-params/channels' => 'stereo',
          'audio-out-params/format' => 'float',
          'duration' => '120',
          'seekable' => 'yes',
          'file-size' => '10485760',
          _ => '',
        },
        apply: (gain) async => applied.add(gain),
        scan: (_) {
          final scan = _Scan();
          scans.add(scan);
          return scan;
        },
      );
      addTearDown(normalization.dispose);

      await normalization.setMedia(Uri.parse('https://example.test/movie.mkv'));
      await normalization.setEnabled(true);
      expect(scans, hasLength(1));

      // Suspending while a scan is in flight cancels it without applying gain.
      await normalization.setSuspended(true);
      expect(scans.first.cancelled, isTrue);
      scans.first.measurement.complete(const LoudnessMeasurement(-27, -12));
      await _settle();
      expect(applied, isEmpty);

      // Resuming starts a fresh scan and applies gain.
      await normalization.setSuspended(false);
      expect(scans, hasLength(2));
      scans.last.measurement.complete(const LoudnessMeasurement(-27, -12));
      await _settle();
      expect(applied, [4]);

      // Suspending clears gain to 0; resuming restores cached gain with no rescan.
      await normalization.setSuspended(true);
      expect(applied, [4, 0]);
      await normalization.setSuspended(false);
      expect(applied, [4, 0, 4]);
      expect(scans, hasLength(2));
    },
  );

  test(
    'skips remote scans for large or unknown-size streams to protect bandwidth',
    () async {
      var fileSize = '${LoudnessNormalization.maxRemoteScanBytes + 1}';
      final scans = <_Scan>[];
      final normalization = LoudnessNormalization(
        read: (property) async => switch (property) {
          'aid' => '1',
          'audio-out-params/channels' => 'stereo',
          'audio-out-params/format' => 'float',
          'duration' => '7200',
          'seekable' => 'yes',
          'file-size' => fileSize,
          _ => '',
        },
        apply: (_) async {},
        scan: (_) {
          final scan = _Scan();
          scans.add(scan);
          return scan;
        },
      );
      addTearDown(normalization.dispose);

      await normalization.setEnabled(true);
      await normalization.setMedia(Uri.parse('https://example.test/4k-movie.mkv'));
      await normalization.refresh();
      expect(scans, isEmpty);

      // Unknown Content-Length is also skipped.
      fileSize = '';
      await normalization.refresh();
      expect(scans, isEmpty);

      // Small remote files (<= 64 MiB) are still scanned.
      fileSize = '${LoudnessNormalization.maxRemoteScanBytes}';
      await normalization.refresh();
      expect(scans, hasLength(1));
    },
  );
}
