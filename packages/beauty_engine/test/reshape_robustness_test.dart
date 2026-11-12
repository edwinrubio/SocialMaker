import 'dart:math' as math;

import 'package:beauty_engine/src/face/face.dart';
import 'package:beauty_engine/src/reshape/features.dart';
import 'package:beauty_engine/src/reshape/reshape_renderer.dart';
import 'package:beauty_engine/src/reshape/warp_ops.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic_faces.dart';

/// Reshape robustness on 200 head poses (synthetic, from the two fixture faces):
///  * no fold-over: the inverse map x -> x + d(x) must keep a positive Jacobian everywhere,
///  * calibration: every slider at full strength moves content by a visible but bounded amount.
void main() {
  final faces = syntheticFaces();

  /// Field of one or more (feature, value) pairs, sampled on a grid over the face.
  ({double minJacobian, double maxShift}) analyse(Face face, List<(ReshapeFeature, double)> sliders) {
    final frame = FaceFrame(face);
    final yaw = headYaw(face);
    final fade = yawFade(face);
    final chains = [
      for (final (f, v) in sliders)
        (f, v * fade, [for (final o in f.pos) ResolvedOp.of(o, frame, yaw: yaw)], [for (final o in f.neg) ResolvedOp.of(o, frame, yaw: yaw)]),
    ];
    Offset field(Offset x) {
      var d = Offset.zero;
      for (final (f, v, p, n) in chains) {
        d += f.displacement(x, v, p, n);
      }
      return d;
    }

    final b = face.bounds.inflate(face.bounds.width * 0.3);
    const steps = 48;
    final h = b.width / steps;
    var minJ = double.infinity, maxShift = 0.0;
    for (var j = 0; j <= steps; j++) {
      for (var i = 0; i <= steps; i++) {
        final x = Offset(b.left + i * h, b.top + j * b.height / steps);
        final d = field(x);
        maxShift = math.max(maxShift, d.distance / frame.scale);
        final dx = (field(x + Offset(h * 0.5, 0)) - d) / (h * 0.5);
        final dy = (field(x + Offset(0, h * 0.5)) - d) / (h * 0.5);
        final jac = (1 + dx.dx) * (1 + dy.dy) - dx.dy * dy.dx;
        minJ = math.min(minJ, jac);
      }
    }
    return (minJacobian: minJ, maxShift: maxShift);
  }

  test('fixture has varied poses', () {
    final yaws = faces.map(headYaw).toList()..sort();
    expect(yaws.first, lessThan(-15));
    expect(yaws.last, greaterThan(15));
  });

  test('every slider at ±1: no fold-over, visible and bounded on 200 poses', () {
    final report = StringBuffer('feature           minJ   shift p50  shift max   (unit: interocular)\n');
    for (final feat in kReshapeFeatures) {
      var minJ = double.infinity;
      final shifts = <double>[];
      for (final face in faces) {
        for (final v in [-1.0, 1.0]) {
          final r = analyse(face, [(feat, v)]);
          minJ = math.min(minJ, r.minJacobian);
          if (yawFade(face) == 1) shifts.add(r.maxShift);
        }
      }
      shifts.sort();
      final p50 = shifts[shifts.length ~/ 2], max = shifts.last;
      report.writeln('${feat.key.padRight(18)}${minJ.toStringAsFixed(2).padLeft(5)}'
          '${p50.toStringAsFixed(3).padLeft(11)}${max.toStringAsFixed(3).padLeft(11)}');
      expect(minJ, greaterThan(0.2), reason: '${feat.key} folds (min Jacobian $minJ)');
      expect(p50, greaterThan(0.01), reason: '${feat.key} too weak to see');
      expect(max, lessThan(0.35), reason: '${feat.key} too strong');
    }
    // ignore: avoid_print
    print(report);
  });

  test('all sliders at ±1 together: the fold guard keeps the field fold-free', () {
    var rawMin = double.infinity, guardedMin = double.infinity, minScale = 1.0;
    for (final face in faces.take(60)) {
      for (final v in [1.0, -1.0]) {
        final sliders = [for (final f in kReshapeFeatures) (f, v)];
        rawMin = math.min(rawMin, analyse(face, sliders).minJacobian);
        final frame = FaceFrame(face);
        final yaw = headYaw(face);
        final chains = [
          for (final (f, value) in sliders)
            (f, value * yawFade(face), [for (final o in f.pos) ResolvedOp.of(o, frame, yaw: yaw)],
                [for (final o in f.neg) ResolvedOp.of(o, frame, yaw: yaw)]),
        ];
        final s = foldGuardScale(face, chains);
        minScale = math.min(minScale, s);
        guardedMin = math.min(guardedMin, analyse(face, [for (final (f, value) in sliders) (f, value * s)]).minJacobian);
      }
    }
    // ignore: avoid_print
    print('all at ±1: raw min Jacobian $rawMin, guarded $guardedMin, min guard scale $minScale');
    expect(guardedMin, greaterThan(0.1)); // fine grid; the guard uses a coarser one
  });

  test('turned faces: far side is attenuated', () {
    final turned = faces.where((f) => headYaw(f).abs() > 15 && headYaw(f).abs() < 20).toList();
    expect(turned, isNotEmpty);
    final slim = kReshapeFeatures.firstWhere((f) => f.key == Rs.slim);
    for (final face in turned) {
      final frame = FaceFrame(face);
      final yaw = headYaw(face);
      final ops = [for (final o in slim.pos) ResolvedOp.of(o, frame, yaw: yaw)];
      // Contour points: image-left (x<0) and image-right halves.
      final left = slim.displacement(face.points[132], 1, ops, const []).distance;
      final right = slim.displacement(face.points[361], 1, ops, const []).distance;
      final far = yaw > 0 ? right : left, near = yaw > 0 ? left : right;
      expect(far, lessThan(near), reason: 'yaw $yaw');
    }
  });
}
