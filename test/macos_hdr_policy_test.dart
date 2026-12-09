import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/openplayx_media.dart';

void main() {
  test('Decoded transfer and scene metadata identify the source', () {
    expect(MacOSMpvBackend.sourceFormat({}), 'unknown');
    expect(MacOSMpvBackend.sourceFormat({'gamma': 'bt.1886'}), 'SDR');
    expect(MacOSMpvBackend.sourceFormat({'gamma': 'hlg'}), 'HLG');
    expect(MacOSMpvBackend.sourceFormat({'gamma': 'pq'}), 'HDR10');
    expect(
      MacOSMpvBackend.sourceFormat({'gamma': 'pq', 'max-pq-y': 1}),
      'HDR10',
    );
    expect(
      MacOSMpvBackend.sourceFormat({'gamma': 'pq', 'scene-max-r': 1000}),
      'HDR10+',
    );
    expect(
      MacOSMpvBackend.sourceFormat({'colormatrix': 'dolbyvision'}),
      'Dolby Vision',
    );
  });

  test('EDR output is enabled only when display reports headroom > 1', () {
    expect(MacOSMpvBackend.shouldUseEdr(null), isFalse);
    expect(
      MacOSMpvBackend.shouldUseEdr({'headroom': 1.0, 'potentialHeadroom': 1.0}),
      isFalse,
    );
    expect(
      MacOSMpvBackend.shouldUseEdr({
        'headroom': double.nan,
        'potentialHeadroom': double.infinity,
      }),
      isFalse,
    );
    expect(
      MacOSMpvBackend.shouldUseEdr({'headroom': 1.0, 'potentialHeadroom': 4.0}),
      isTrue,
    );
    expect(
      MacOSMpvBackend.shouldUseEdr({'headroom': 2.0, 'potentialHeadroom': 1.0}),
      isTrue,
    );
  });
}
