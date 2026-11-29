import 'package:flutter_test/flutter_test.dart';
import 'package:openplayx_media/src/ttml_subtitle.dart';

void main() {
  test('converts namespaced DFXP cues, entities, spans and line breaks', () {
    final vtt = ttmlToWebVtt('''
      <tt:tt xmlns:tt="http://www.w3.org/ns/ttml"><tt:body><tt:div>
        <tt:p begin="00:00:01.000" end="00:00:02.500">中文 &amp; <tt:span>&lt;test&gt;</tt:span><tt:br/>line 2</tt:p>
      </tt:div></tt:body></tt:tt>''');
    expect(
      vtt,
      'WEBVTT\n\n00:00:01.000 --> 00:00:02.500\n中文 &amp; &lt;test&gt;\nline 2\n\n',
    );
  });

  test('resolves inherited offsets, duration and parent clipping', () {
    final vtt = ttmlToWebVtt('''<tt><body begin="2s" end="10s"><div begin="1s">
      <p begin="500ms" dur="2s">one</p>
      <p begin="6s" dur="5s">two</p>
    </div></body></tt>''');
    expect(vtt, contains('00:00:03.500 --> 00:00:05.500\none'));
    expect(vtt, contains('00:00:09.000 --> 00:00:10.000\ntwo'));
  });

  test('handles frame, subframe and tick time expressions', () {
    final vtt = ttmlToWebVtt(
      '''<tt xmlns:ttp="http://www.w3.org/ns/ttml#parameter"
      ttp:frameRate="25" ttp:subFrameRate="2" ttp:tickRate="100">
      <body><div><p begin="00:00:01:12.1" end="200t">frame</p>
      <p begin="75f" dur="1s">offset</p></div></body></tt>''',
    );
    expect(vtt, contains('00:00:01.500 --> 00:00:02.000'));
    expect(vtt, contains('00:00:03.000 --> 00:00:04.000'));
  });

  test('rejects invalid XML, missing times and unsupported timed spans', () {
    for (final source in [
      '<tt>',
      '<html/>',
      '<tt><body><p>text</p></body></tt>',
      '<tt><body><p begin="1s" end="2s"><span begin="1s">late</span></p></body></tt>',
    ]) {
      expect(() => ttmlToWebVtt(source), throwsA(isA<Exception>()));
    }
  });
}
