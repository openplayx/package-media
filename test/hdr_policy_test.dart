import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/hdr_policy.dart';

void main() {
  test('HLG metadata is identified independently of codec or filename', () {
    expect(HdrPolicy.sourceFormat({'gamma': 'hlg'}), 'HLG');
    expect(HdrPolicy.sourceFormat({'gamma': 'pq'}), 'HDR10');
    expect(HdrPolicy.sourceFormat({'gamma': 'bt.1886'}), 'SDR');
    expect(
      HdrPolicy.sourceFormat({'gamma': 'bt.1886', 'scene-max-r': 1000}),
      'SDR',
    );
  });
  test(
    'HDR capability and a prepared layer cannot claim HDR before frames',
    () {
      final state = <String, dynamic>{
        'nativeSurface': true,
        'attachedToWindow': true,
        'headroom': 4,
        'floatingPoint': true,
        'wantsEDR': true,
        'framesPresented': 0,
      };
      expect(HdrPolicy.output('HLG', state, platform: 'ios').hdr, isFalse);
      state['framesPresented'] = 10;
      expect(HdrPolicy.output('HLG', state, platform: 'ios').hdr, isTrue);
      expect(HdrPolicy.output('SDR', state, platform: 'ios').hdr, isFalse);
      state['headroom'] = 1;
      expect(HdrPolicy.output('HLG', state, platform: 'ios').hdr, isFalse);
    },
  );
  test('10-bit Android buffers need actual PQ dataspace signalling', () {
    final state = <String, dynamic>{
      'nativeSurface': true,
      'attachedToWindow': true,
      'headroom': 4,
      'tenBit': true,
      'hdrSignalled': false,
    };
    expect(HdrPolicy.output('HDR10', state, platform: 'android').hdr, isFalse);
    state['hdrSignalled'] = true;
    expect(HdrPolicy.output('HDR10', state, platform: 'android').hdr, isTrue);
    state['attachedToWindow'] = false;
    expect(HdrPolicy.output('HDR10', state, platform: 'android').hdr, isFalse);
  });
  test('Unavailable native output reports SDR and an explicit fallback', () {
    final output = HdrPolicy.output('HLG', null, platform: 'linux');
    expect(output.source, 'HLG');
    expect(output.hdr, isFalse);
    expect(output.fallbackReason, contains('tone mapping to SDR'));
  });
  test('Android validates the active output, never HDR input metadata', () {
    final status = <String, dynamic>{
      'eglPqRequired': true,
      'attachedToWindow': true,
      'tenBit': true,
      'hdrSignalled': false,
    };
    expect(
      HdrPolicy.androidStatus(status, {
        'gamma': 'hlg',
        'primaries': 'bt.2020',
      }, 'gpu')['hdrSignalled'],
      isFalse,
    );
    expect(
      HdrPolicy.androidStatus(status, {
        'gamma': 'pq',
        'primaries': 'bt.2020',
      }, 'null')['hdrSignalled'],
      isFalse,
    );
    expect(
      HdrPolicy.androidStatus(status, {
        'gamma': 'pq',
        'primaries': 'bt.2020',
      }, 'gpu')['hdrSignalled'],
      isTrue,
    );
    expect(
      HdrPolicy.androidStatus(status, {
        'gamma': 'pq',
        'primaries': 'bt.2020',
      }, 'gpu-next')['hdrSignalled'],
      isTrue,
    );
  });
}
