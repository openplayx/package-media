import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

void main() {
  const message =
      'Error opening/initializing the selected video_out (--vo) device.';

  test('recognizes that mpv has no video output', () {
    expect(
      MpvBackend.isVideoOutputFailure('cplayer', 'fatal', message),
      isTrue,
    );
  });

  test('other messages do not fail the media', () {
    for (final (prefix, level, text) in [
      ('cplayer', 'v', message),
      ('vo/gpu-next', 'error', 'Failed initializing any suitable GPU context!'),
      (
        'cplayer',
        'error',
        'Could not open/initialize audio device -> no sound.',
      ),
    ]) {
      expect(MpvBackend.isVideoOutputFailure(prefix, level, text), isFalse);
    }
  });
}
