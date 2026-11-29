import 'dart:math' as math;

import 'package:xml/xml.dart';

/// Converts external TTML/DFXP text cues to WebVTT for libmpv.
/// Presentation styling is intentionally left to the player's subtitle style.
String ttmlToWebVtt(String source) {
  final root = XmlDocument.parse(source).rootElement;
  if (root.name.local != 'tt') {
    throw const FormatException('Expected a TTML tt document');
  }
  String? attribute(XmlElement element, String name) {
    for (final attr in element.attributes) {
      if (attr.name.local == name) return attr.value;
    }
    return null;
  }

  final nominalRate = double.parse(attribute(root, 'frameRate') ?? '30');
  final multiplier = (attribute(root, 'frameRateMultiplier') ?? '1 1')
      .trim()
      .split(RegExp(r'\s+'))
      .map(double.parse)
      .toList();
  if (multiplier.length != 2 || multiplier[1] <= 0 || nominalRate <= 0) {
    throw const FormatException('Invalid TTML frame rate');
  }
  final rate = nominalRate * multiplier[0] / multiplier[1];
  final subRate = double.parse(attribute(root, 'subFrameRate') ?? '1');
  final tickRate = double.parse(
    attribute(root, 'tickRate') ??
        (attribute(root, 'frameRate') == null ? '1' : '${rate * subRate}'),
  );
  if (rate <= 0 || subRate <= 0 || tickRate <= 0) {
    throw const FormatException('Invalid TTML time parameters');
  }

  double time(String value) {
    final offset = RegExp(r'^(\d+(?:\.\d+)?)(h|m|s|ms|f|t)$')
        .firstMatch(value.trim());
    if (offset != null) {
      final n = double.parse(offset[1]!);
      return n *
          switch (offset[2]) {
            'h' => 3600,
            'm' => 60,
            's' => 1,
            'ms' => .001,
            'f' => 1 / rate,
            't' => 1 / tickRate,
            _ => 1,
          };
    }
    final clock = RegExp(
      r'^(\d{2,}):(\d{2}):(\d{2})(?:\.(\d+)|:(\d{2})(?:\.(\d+))?)?$',
    ).firstMatch(value.trim());
    if (clock == null) throw FormatException('Invalid TTML time', value);
    return int.parse(clock[1]!) * 3600 +
        int.parse(clock[2]!) * 60 +
        int.parse(clock[3]!) +
        (clock[4] == null ? 0 : double.parse('0.${clock[4]}')) +
        (clock[5] == null
            ? 0
            : (int.parse(clock[5]!) +
                      (clock[6] == null ? 0 : int.parse(clock[6]!) / subRate)) /
                  rate);
  }

  String timestamp(double seconds) {
    final ms = (seconds * 1000).round();
    String pad(int n, int width) => n.toString().padLeft(width, '0');
    return '${pad(ms ~/ 3600000, 2)}:${pad(ms ~/ 60000 % 60, 2)}:'
        '${pad(ms ~/ 1000 % 60, 2)}.${pad(ms % 1000, 3)}';
  }

  String text(XmlNode node, {bool preserve = false}) {
    if (node is XmlText || node is XmlCDATA) {
      final value = node.value ?? '';
      return preserve ? value : value.replaceAll(RegExp(r'\s+'), ' ');
    }
    if (node is! XmlElement) return '';
    if (node.name.local == 'br') return '\n';
    final space = attribute(node, 'space');
    return node.children
        .map(
          (child) => text(
            child,
            preserve: space == null ? preserve : space == 'preserve',
          ),
        )
        .join();
  }

  final cues = <({double start, double end, String text})>[];
  void visit(XmlElement node, double parentStart, double parentEnd) {
    if (attribute(node, 'timeContainer') == 'seq') {
      throw const FormatException(
        'Sequential TTML time containers are unsupported',
      );
    }
    final begin = attribute(node, 'begin');
    final start = parentStart + (begin == null ? 0 : time(begin));
    final endAttr = attribute(node, 'end');
    final dur = attribute(node, 'dur');
    var end = endAttr == null
        ? parentEnd
        : math.min(parentEnd, parentStart + time(endAttr));
    if (dur != null) end = math.min(end, start + time(dur));
    if (node.name.local == 'p') {
      if (node.descendants.whereType<XmlElement>().any(
        (e) => ['begin', 'end', 'dur'].any((a) => attribute(e, a) != null),
      )) {
        throw const FormatException('Timed TTML spans are unsupported');
      }
      final content = text(node)
          .split('\n')
          .map((s) => s.trim())
          .join('\n')
          .trim();
      if (content.isNotEmpty && end.isFinite && end > start && start >= 0) {
        cues.add((start: start, end: end, text: content));
      }
    } else {
      for (final child in node.childElements) {
        if (['body', 'div', 'p'].contains(child.name.local)) {
          visit(child, start, end);
        }
      }
    }
  }

  visit(root, 0, double.infinity);
  if (cues.isEmpty) throw const FormatException('No finite TTML cues');
  cues.sort((a, b) => a.start.compareTo(b.start));
  final out = StringBuffer('WEBVTT\n\n');
  for (final cue in cues) {
    final escaped = cue.text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    out.writeln(
      '${timestamp(cue.start)} --> ${timestamp(cue.end)}\n$escaped\n',
    );
  }
  return out.toString();
}
