import 'dart:math' as math;
import 'dart:typed_data';

/// One-Euro filter (Casiez et al., 2012) over a flat vector (e.g. 478 landmarks * 2).
/// Low jitter when still, low lag when moving. [beta] scales with speed (px/s).
class OneEuroFilter {
  OneEuroFilter({this.minCutoff = 1.5, this.beta = 0.01, this.dCutoff = 1.0});

  final double minCutoff, beta, dCutoff;
  Float64List? _x, _dx;
  double? _t;

  void reset() {
    _x = _dx = null;
    _t = null;
  }

  static double _alpha(double cutoff, double dt) => 1 / (1 + 1 / (2 * math.pi * cutoff) / dt);

  Float64List call(Float64List x, double t) {
    final prev = _x, prevT = _t;
    if (prev == null || prevT == null || prev.length != x.length || t <= prevT) {
      _x = Float64List.fromList(x);
      _dx = Float64List(x.length);
      _t = t;
      return Float64List.fromList(x);
    }
    final dt = t - prevT;
    final aD = _alpha(dCutoff, dt);
    final dx = _dx!;
    final out = Float64List(x.length);
    for (var i = 0; i < x.length; i++) {
      dx[i] = aD * ((x[i] - prev[i]) / dt) + (1 - aD) * dx[i];
      final a = _alpha(minCutoff + beta * dx[i].abs(), dt);
      out[i] = a * x[i] + (1 - a) * prev[i];
    }
    _x = out;
    _t = t;
    return Float64List.fromList(out);
  }
}
