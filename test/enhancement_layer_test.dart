import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/enhancement_layer.dart';
import 'package:openplayx_playback/playback.dart';

void main() {
  Future<PlayerEnhancementLayer?> layer(String? type, [String passes = '']) =>
      readEnhancementLayer((property) async {
        if (property == 'vo-passes') return passes;
        if (type == null) throw StateError('property not found');
        return type;
      });

  test(
    'a full layer is combined only when the renderer has its pass',
    () async {
      expect(
        await layer('fel', '{"fresh":[{"desc":"enhancement layer"}]}'),
        PlayerEnhancementLayer.composited,
      );
      expect(
        await layer('fel', '{"fresh":[{"desc":"tone mapping"}]}'),
        PlayerEnhancementLayer.baseOnly,
      );
      expect(await layer('fel'), PlayerEnhancementLayer.baseOnly);
    },
  );

  test('other video and an older libmpv have no answer', () async {
    expect(await layer('mel'), isNull);
    expect(await layer(''), isNull);
    expect(await layer(null), isNull);
  });
}
