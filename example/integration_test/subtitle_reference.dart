/// Spatial error after fitting a color matrix and lift. This accounts for
/// wide-gamut conversion when PQ/HLG frames are compared with SDR reference
/// pixels. SDR sources always use the unmodified RGB gate.
double? hdrReferenceError(List<double> measured, List<int> reference) {
  if (measured.length != reference.length ||
      measured.isEmpty ||
      measured.length % 3 != 0) {
    return null;
  }
  final matrix = List.generate(4, (_) => List.filled(4, 0.0));
  final targets = List.generate(3, (_) => List.filled(4, 0.0));
  for (var i = 0; i < measured.length; i += 3) {
    final x = [
      measured[i] / 255,
      measured[i + 1] / 255,
      measured[i + 2] / 255,
      1.0,
    ];
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 4; c++) {
        matrix[r][c] += x[r] * x[c];
      }
      for (var channel = 0; channel < 3; channel++) {
        targets[channel][r] += x[r] * reference[i + channel] / 255;
      }
    }
  }
  final coefficients = <List<double>>[];
  for (var channel = 0; channel < 3; channel++) {
    final a = [
      for (var r = 0; r < 4; r++) [...matrix[r], targets[channel][r]],
    ];
    for (var col = 0; col < 4; col++) {
      var pivot = col;
      for (var r = col + 1; r < 4; r++) {
        if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
      }
      if (a[pivot][col].abs() < 1e-8) return null;
      final row = a[col];
      a[col] = a[pivot];
      a[pivot] = row;
      final divisor = a[col][col];
      for (var c = col; c < 5; c++) {
        a[col][c] /= divisor;
      }
      for (var r = 0; r < 4; r++) {
        if (r == col) continue;
        final factor = a[r][col];
        for (var c = col; c < 5; c++) {
          a[r][c] -= factor * a[col][c];
        }
      }
    }
    final fit = [for (var r = 0; r < 4; r++) a[r][4]];
    // A display transfer may mix channels, but cannot invert or permute them.
    if (fit[channel] <= 0 || fit[channel] > 10) return null;
    for (var c = 0; c < 3; c++) {
      if (c != channel && fit[c].abs() > fit[channel]) return null;
    }
    coefficients.add(fit);
  }
  var error = 0.0;
  for (var i = 0; i < measured.length; i += 3) {
    for (var channel = 0; channel < 3; channel++) {
      final fit = coefficients[channel];
      final predicted =
          measured[i] * fit[0] +
          measured[i + 1] * fit[1] +
          measured[i + 2] * fit[2] +
          fit[3] * 255;
      error += (predicted - reference[i + channel]).abs();
    }
  }
  return error / measured.length;
}
