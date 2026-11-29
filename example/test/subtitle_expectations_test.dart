import 'package:flutter_test/flutter_test.dart';
import '../integration_test/subtitle_expectations.dart';

void main() {
  test('two-second periodic offset is detected even when cue start matches', () {
    expect(standardCueIdentityMatches('CUE 02', 5000), isFalse);
    expect(standardCueIdentityMatches('CUE 03', 5000), isTrue);
  });
  test('cue identity tolerates Chinese text and does not match longer numbers', () {
    expect(standardCueIdentityMatches('CUE 01 中文测试', 1000), isTrue);
    expect(standardCueIdentityMatches('CUE 010', 1000), isFalse);
  });
  test('nonstandard cue grids are left to their own expectations', () {
    expect(standardCueIdentityMatches('LONG CUE', 2000), isNull);
  });
}
