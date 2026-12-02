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
}
