/// Why libmpv decodes the current video in software, from its `vd` log.
///
/// Log text is only matched here and never kept: callers get one of a fixed
/// set of labels. The messages are from mpv's `vd_lavc.c` and FFmpeg's
/// `get_format`; unknown wording ends as `unknown`, not as a wrong reason.
class SoftwareDecodingReason {
  bool _opened = false, _looked = false, _tried = false;
  // The first failure of the hwdec being looked at, and the one kept from the
  // hwdecs looked at before it.
  String? _attempt, _failure;

  /// Forgets the previous media.
  void reset() {
    _opened = _looked = _tried = false;
    _attempt = _failure = null;
  }

  void add(String prefix, String text) {
    if (prefix == 'ffmpeg/video') {
      if (!_tried) return;
      if (text.contains("doesn't support hardware accelerated") ||
          text.contains('No decoder device for codec found')) {
        // FFmpeg's D3D11VA/DXVA2 and other hwaccels: the GPU has no decoder
        // for this codec or profile, the reason behind the setup error.
        _attempt = 'format_unsupported';
        _failure = _attempt;
      } else if (text.contains('Failed setup for format')) {
        _fail('init_failed');
      }
      return;
    }
    if (prefix != 'vd') return;
    if (text.startsWith('Opening decoder')) {
      reset();
      _opened = true;
    } else if (text.startsWith('Looking at hwdec')) {
      // mpv falls back after the last hwdec it looked at, so that one's
      // failure is the cause. On Windows the embedded player always fails
      // `d3d11va` (no device from the VO) before trying `d3d11va-copy`.
      _looked = true;
      _attempt = null;
    } else if (text.startsWith('Trying hardware decoding')) {
      _tried = true;
    } else if (text.startsWith('Using hardware decoding')) {
      // Only what goes wrong from here on explains a later fallback.
      _attempt = _failure = null;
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

  /// Within one hwdec the first failure is the cause; what follows are its
  /// consequences. A failing later hwdec replaces an earlier one's cause.
  void _fail(String reason) {
    if (_attempt != null) return;
    _attempt = reason;
    _failure = reason;
  }

  /// Meaningful only while mpv reports software decoding.
  String get value =>
      _failure ??
      (_opened && !_tried
          // Either no hardware decoder exists for the codec in this build, or
          // none of those found suits the current output.
          ? (_looked ? 'no_usable_decoder' : 'no_decoder')
          : 'unknown');
}
