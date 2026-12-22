import 'package:openplayx_playback/playback.dart';

/// Keep source metadata and verified native-output state separate. Codec names,
/// filenames, and an HDR-capable screen alone never prove HDR output.
abstract final class HdrPolicy {
  static String sourceFormat(Map<String, dynamic> params) {
    if (params['colormatrix'] == 'dolbyvision') return 'Dolby Vision';
    if (params['gamma'] == 'pq' &&
        (params.containsKey('scene-max-r') ||
            params.containsKey('scene-avg'))) {
      return 'HDR10+';
    }
    return switch (params['gamma']) {
      'hlg' => 'HLG',
      'pq' => 'HDR10',
      null || '' => 'unknown',
      _ => 'SDR',
    };
  }

  /// Some Android producers return UNKNOWN from the native-window default
  /// dataspace query even while queued buffers carry PQ (verified with
  /// SurfaceFlinger on Pixel 9). Our patched EGL context rejects a non-PQ or
  /// <10-bit swapchain. Couple that contract to a live gpu or gpu-next PQ output target;
  /// never infer it from the source's transfer function.
  static Map<String, dynamic> androidStatus(
    Map<String, dynamic> status,
    Map<String, dynamic> target,
    String vo,
  ) => {
    ...status,
    if (status['eglPqRequired'] == true &&
        status['attachedToWindow'] == true &&
        status['tenBit'] == true &&
        (vo == 'gpu' || vo == 'gpu-next') &&
        target['gamma'] == 'pq' &&
        target['primaries'] == 'bt.2020') ...{
      'hdrSignalled': true,
      'signalVerification':
          'Validated PQ EGL swapchain with active $vo PQ target',
    },
  };

  static PlayerVideoOutput output(
    String source,
    Map<String, dynamic>? status, {
    required String platform,
  }) {
    final native = status?['nativeSurface'] == true;
    final headroom = (status?['headroom'] as num?)?.toDouble() ?? 1;
    final attached = status?['attachedToWindow'] == true;
    final edr =
        attached &&
        status?['floatingPoint'] == true &&
        status?['wantsEDR'] == true &&
        (status?['framesPresented'] as num? ?? 0) > 0;
    final pq =
        attached &&
        status?['tenBit'] == true &&
        status?['hdrSignalled'] == true;
    final isHdr = source != 'SDR' && source != 'unknown';
    return PlayerVideoOutput(
      source: source,
      hdr: isHdr && headroom.isFinite && headroom > 1 && (edr || pq),
      edrReady: edr,
      headroom: headroom.isFinite ? headroom : 1,
      renderer: status?['renderer'] as String? ?? 'mpv / SDR texture',
      // Recognition of dynamic input metadata is not certification that a
      // platform applies Dolby Vision or HDR10+ dynamic display metadata.
      dynamicMetadata: false,
      fallbackReason:
          status?['fallbackReason'] as String? ??
          (!native && isHdr
              ? 'Native HDR output unavailable on $platform; tone mapping to SDR'
              : native && isHdr && !(edr || pq)
              ? 'Waiting for native HDR presentation or display signalling'
              : native && isHdr && headroom <= 1
              ? 'Display currently has SDR headroom'
              : null),
    );
  }
}
