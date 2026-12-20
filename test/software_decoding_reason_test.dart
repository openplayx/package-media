import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/software_decoding_reason.dart';

/// Lines as logged by the bundled libmpv on macOS.
void main() {
  String reason(List<String> lines) {
    final tracker = SoftwareDecodingReason();
    for (final line in lines) {
      final ffmpeg = line.startsWith('ffmpeg: ');
      tracker.add(
        ffmpeg ? 'ffmpeg/video' : 'vd',
        ffmpeg ? line.substring(8) : line,
      );
    }
    return tracker.value;
  }

  const trying = [
    'Opening decoder hevc',
    'Looking at hwdec hevc-videotoolbox...',
    'Trying hardware decoding via hevc-videotoolbox.',
  ];

  test('tells configuration, device and stream reasons apart', () {
    expect(
      reason(['Opening decoder hevc', 'No hardware decoding requested.']),
      'disabled',
    );
    expect(
      reason([
        'Opening decoder mpeg4',
        'Not trying to use hardware decoding: codec mpeg4 is not on whitelist.',
        'Using software decoding.',
      ]),
      'codec_not_allowed',
    );
    expect(
      reason(['Opening decoder vp8', 'Using software decoding.']),
      'no_decoder',
    );
    expect(
      reason([
        'Opening decoder h264',
        'Looking at hwdec h264-vulkan...',
        'Could not create device.',
        'Using software decoding.',
      ]),
      'device_unavailable',
    );
    expect(
      reason([
        ...trying,
        'Pixel formats supported by decoder: yuv422p12le',
        "Requesting pixfmt '-' from decoder.",
        'ffmpeg: hevc: Error parsing NAL unit #0.',
        'Attempting next decoding method after failure of hevc-videotoolbox.',
        'Using software decoding.',
      ]),
      'format_unsupported',
    );
    expect(
      reason([
        ...trying,
        "Requesting pixfmt 'videotoolbox_vld' from decoder.",
        'ffmpeg: mpeg4: Failed setup for format videotoolbox_vld: '
            'hwaccel initialisation returned error.',
        "Requesting pixfmt '-' from decoder.",
        'Using software decoding.',
      ]),
      'init_failed',
    );
  });

  // Logged by the Windows libmpv 1.0.10 ships, embedded (no VO device).
  const windowsAv1 = [
    'Opening decoder libdav1d',
    'Looking at hwdec av1-d3d11va...',
    'Could not create device.',
    'Looking at hwdec av1-d3d11va-copy...',
    'Trying hardware decoding via av1-d3d11va-copy.',
    "Using underlying hw-decoder 'av1'",
    "Requesting pixfmt 'd3d11' from decoder.",
  ];

  test('the last hwdec looked at explains the fallback', () {
    // A GPU without AV1 decoding: not the d3d11va device mpv cannot borrow.
    expect(
      reason([
        ...windowsAv1,
        'ffmpeg: av1: Failed setup for format d3d11: '
            'hwaccel initialisation returned error.',
        "Requesting pixfmt '-' from decoder.",
        "ffmpeg: av1: Your platform doesn't support hardware accelerated "
            'AV1 decoding.',
        'ffmpeg: av1: Failed to get pixel format.',
        'Error while decoding frame (hardware decoding)!',
        'Attempting next decoding method after failure of av1-d3d11va-copy.',
        'Using software decoding.',
      ]),
      'format_unsupported',
    );
    expect(
      reason([
        ...windowsAv1,
        'ffmpeg: av1: No decoder device for codec found',
        'ffmpeg: av1: Failed setup for format d3d11: '
            'hwaccel initialisation returned error.',
        'Using software decoding.',
      ]),
      'format_unsupported',
    );
    expect(
      reason([
        ...windowsAv1,
        'ffmpeg: av1: Failed setup for format d3d11: '
            'hwaccel initialisation returned error.',
        'Using software decoding.',
      ]),
      'init_failed',
    );
    // Only when no later hwdec got further does the device stay the cause.
    expect(
      reason([
        'Opening decoder h264',
        'Looking at hwdec h264-d3d11va...',
        'Could not create device.',
        'Looking at hwdec h264-d3d11va-copy...',
        'Could not create device.',
        'Using software decoding.',
      ]),
      'device_unavailable',
    );
  });

  test('a fallback during playback is not blamed on an earlier attempt', () {
    expect(
      reason([
        ...trying,
        "Requesting pixfmt '-' from decoder.",
        'Using hardware decoding (videotoolbox).',
        'Error while decoding frame (hardware decoding)!',
        'Using software decoding.',
      ]),
      'decode_failed',
    );
  });

  test('a new decoder starts over and unknown text stays unknown', () {
    expect(
      reason([
        'No hardware decoding requested.',
        ...trying,
        'Something mpv never said before.',
      ]),
      'unknown',
    );
    expect(reason([]), 'unknown');
  });
}
