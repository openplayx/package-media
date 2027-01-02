import 'package:openplayx_playback/playback.dart';

/// Whether mpv adds the full enhancement layer of Dolby Vision profile 7 to
/// the picture on the screen. Null for other video, including a minimal
/// enhancement layer (MEL), which adds no detail, and when it is not known.
Future<PlayerEnhancementLayer?> readEnhancementLayer(
  Future<String> Function(String property) read,
) async {
  try {
    if (await read('video-frame-info/dolby-vision-el-type') != 'fel') {
      return null;
    }
    // The renderer names the pass that combines the layers.
    return (await read('vo-passes')).contains('enhancement layer')
        ? PlayerEnhancementLayer.composited
        : PlayerEnhancementLayer.baseOnly;
  } catch (_) {
    // Optional diagnostics; an older libmpv does not have the property.
    return null;
  }
}
