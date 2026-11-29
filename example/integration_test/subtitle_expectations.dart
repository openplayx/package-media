/// Standard fixtures repeat every two seconds. A two-second shifted track can
/// have a perfectly matching timestamp while displaying the previous cue.
bool? standardCueIdentityMatches(String? text, int expectedStartMs) {
  if (expectedStartMs < 1000 || (expectedStartMs - 1000) % 2000 != 0) {
    return null;
  }
  final cue = RegExp(r'\bCUE\s+(\d+)\b').firstMatch(text ?? '');
  return cue != null && int.parse(cue[1]!) == (expectedStartMs + 1000) ~/ 2000;
}
