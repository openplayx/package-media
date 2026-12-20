/// Why libmpv decodes the current video in software, from its `vd` log.
///
/// Log text is only matched here and never kept: callers get one of a fixed
/// set of labels. The messages are from mpv's `vd_lavc.c` and FFmpeg's
/// `get_format`; unknown wording ends as `unknown`, not as a wrong reason.
class SoftwareDecodingReason {
  bool _opened = false, _looked = false, _tried = false;
  String? _failure;

  /// Forgets the previous media.
  void reset() {
    _opened = _looked = _tried = false;
    _failure = null;
  }

  void add(String prefix, String text) {
    if (prefix == 'ffmpeg/video') {
      if (_tried && text.contains('Failed setup for format')) {
        _fail('init_failed');
      }
      return;
    }
    if (prefix != 'vd') return;
    if (text.startsWith('Opening decoder')) {
      reset();
      _opened = true;
    } else if (text.startsWith('Looking at hwdec')) {
      _looked = true;
    } else if (text.startsWith('Trying hardware decoding')) {
      _tried = true;
    } else if (text.startsWith('Using hardware decoding')) {
      // Only what goes wrong from here on explains a later fallback.
      _failure = null;
    } else if (text.startsWith('No hardware decoding requested')) {
      _fail('disabled');
    } else if (text.contains('is not on whitelist')) {
      // Our own `hwdec-codecs` option (or mpv's default one), not the device.
      _fail('codec_not_allowed');
    } else if (text.startsWith('Could not create device')) {
      _fail('device_unavailable');
    } else if (text.startsWith('Hardware decoding of') &&
        text.contains('is disabled on this device')) {
      _fail('device_unavailable');
    } else if (text.startsWith("Requesting pixfmt '-'") ||
        text.startsWith('Hardware decoding of this stream is unsupported')) {
      _fail('format_unsupported');
    } else if (_tried && text.startsWith('Could not open codec')) {
      _fail('init_failed');
    } else if (text.contains('(hardware decoding)') ||
        text.startsWith('Could not copy back hardware') ||
        text.startsWith('Failed to allocate hw frames')) {
      _fail('decode_failed');
    }
  }

  /// The first failure is the cause; what follows are its consequences.
  void _fail(String reason) => _failure ??= reason;

  /// Meaningful only while mpv reports software decoding.
  String get value =>
      _failure ??
      (_opened && !_tried
          // Either no hardware decoder exists for the codec in this build, or
          // none of those found suits the current output.
          ? (_looked ? 'no_usable_decoder' : 'no_decoder')
          : 'unknown');
}
