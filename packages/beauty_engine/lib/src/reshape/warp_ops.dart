import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../face/face.dart';

/// Liquify primitives (inverse mapping: they return where an output pixel samples from).
enum OpType {
  /// Moves content near S along the vector D (linear cone falloff of radius r).
  stretch,

  /// Magnifies around E.
  enlarge,

  /// Shrinks around E.
  narrow,
}

/// One warp step. Positions are relative to [anchor] landmarks (their mean) and expressed in a
/// face-local frame: x = image-right of an upright face, y = towards the forehead, unit = the
/// interocular distance. [d] is the displacement (stretch) or the center offset (enlarge/narrow).
class WarpOp {
  const WarpOp(this.type, this.anchor, {this.offset = Offset.zero, this.d = Offset.zero, required this.r, required this.w});

  final OpType type;
  final List<int> anchor;
  final Offset offset;
  final Offset d;
  final double r;
  final double w;

  /// Same op mirrored to the other side of the face (x -> -x), with [anchor] replaced.
  WarpOp mirror(List<int> otherAnchor) =>
      WarpOp(type, otherAnchor, offset: Offset(-offset.dx, offset.dy), d: Offset(-d.dx, d.dy), r: r, w: w);
}

/// A face's local frame in image pixels.
class FaceFrame {
  FaceFrame(Face face)
      : ex = _unit(face.points[473] - face.points[468]),
        scale = face.interocular,
        _points = face.points {
    ey = Offset(ex.dy, -ex.dx); // perpendicular, pointing up (image y grows downwards)
  }

  final Offset ex;
  late final Offset ey;
  final double scale;
  final List<Offset> _points;

  static Offset _unit(Offset v) => v / v.distance;

  Offset anchor(List<int> idx) {
    var sum = Offset.zero;
    for (final i in idx) {
      sum += _points[i];
    }
    return sum / idx.length.toDouble();
  }

  /// Midline point between the eyes (MediaPipe 168).
  Offset get center => _points[168];

  /// Weight multiplier for an op located at [p] given the head [yaw] in degrees.
  double sideWeight(Offset p, double yaw) {
    final x = ((p - center).dx * ex.dx + (p - center).dy * ex.dy) / scale; // local x
    if (x.abs() < 0.15 || yaw == 0) return 1;
    final t = (yaw.abs() / 30).clamp(0.0, 1.0);
    final farSide = x.sign == yaw.sign;
    return farSide ? 1 - 0.5 * t : 1 + 0.15 * t;
  }

  /// Face-local vector -> image vector (pixels).
  Offset toImage(Offset local) => (ex * local.dx + ey * local.dy) * scale;
}

/// An op resolved to image pixels for one face.
class ResolvedOp {
  ResolvedOp(this.type, this.s, this.e, this.r, this.w);
  final OpType type;
  final Offset s, e;
  final double r, w;

  /// [yaw] (degrees, + = face pointing to image-right) rebalances the two halves: ops on the
  /// far side (foreshortened) are attenuated, ops on the near side slightly reinforced.
  factory ResolvedOp.of(WarpOp op, FaceFrame frame, {double yaw = 0}) {
    final a = frame.anchor(op.anchor) + frame.toImage(op.offset);
    final r = op.r * frame.scale;
    return ResolvedOp(op.type, a, a + frame.toImage(op.d), r, op.w * frame.sideWeight(a, yaw));
  }

  /// Applies this step to a sampling coordinate.
  Offset apply(Offset x) {
    switch (type) {
      case OpType.stretch:
        final f = (1 - (x - s).distance / r).clamp(0.0, 1.0);
        return x - (e - s) * (f * w);
      case OpType.enlarge:
        final f = (1 - (x - e).distance / (1.2 * r)).clamp(0.0, 1.0);
        return e + (x - e) * (1 - w * f);
      case OpType.narrow:
        final d = (x - e).distance;
        final k = (1 - w * (1 - math.pow(d / r, 2))).clamp(1e-4, 1.0);
        return e + (x - e) / k;
    }
  }
}

/// A slider: ops for positive values and (optionally) for negative values.
class ReshapeFeature {
  const ReshapeFeature(this.key, {required this.pos, this.neg = const []});
  final String key;
  final List<WarpOp> pos;
  final List<WarpOp> neg;

  /// Displacement field contribution at [x] for slider [value] in [-1, 1].
  Offset displacement(Offset x, double value, List<ResolvedOp> posOps, List<ResolvedOp> negOps) {
    if (value == 0) return Offset.zero;
    final ops = value > 0 ? posOps : (negOps.isNotEmpty ? negOps : posOps);
    // Without dedicated negative ops, a negative value reverses the field.
    final sign = (value < 0 && negOps.isEmpty) ? -1.0 : 1.0;
    var y = x;
    for (final op in ops) {
      y = op.apply(y);
    }
    return (y - x) * (value.abs() * sign);
  }
}
