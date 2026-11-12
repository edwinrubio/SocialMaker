import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:beauty_engine/src/face/face.dart';

/// Many head poses from our two fixture faces (portrait, talking): the landmarks are lifted onto
/// an ellipsoid, turned (yaw), rolled, scaled and moved; the 4x4 matrix (row-major) is rebuilt
/// to match. Same convention as MediaPipe on real photos: yaw > 0 turns the image-right side
/// away (it compresses towards the nose).
List<Face> syntheticFaces({int count = 200, int seed = 7}) {
  final bases = [
    for (final n in ['portrait', 'talking']) parseFaces(File('test/fixtures/$n.landmarks.json').readAsStringSync()).first,
  ];
  final rnd = math.Random(seed);
  double uniform(double a, double b) => a + rnd.nextDouble() * (b - a);
  return [
    for (var i = 0; i < count; i++)
      posed(bases[i % bases.length],
          yaw: uniform(-40, 40), roll: uniform(-20, 20), scale: uniform(0.5, 2.0),
          shift: Offset(uniform(-200, 200), uniform(-200, 200))),
  ];
}

Face posed(Face base, {required double yaw, double roll = 0, double scale = 1, Offset shift = Offset.zero}) {
  final b = base.bounds;
  final c = b.center, rx = b.width / 2, depth = rx * 0.9;
  final t = yaw * math.pi / 180, r = roll * math.pi / 180;
  final points = <Offset>[];
  for (final p in base.points) {
    final x = p.dx - c.dx, y = p.dy - c.dy;
    final u = (x / rx).clamp(-1.0, 1.0);
    final z = depth * math.sqrt(1 - u * u);
    final xt = x * math.cos(t) + z * math.sin(t);
    final xr = xt * math.cos(r) - y * math.sin(r), yr = xt * math.sin(r) + y * math.cos(r);
    points.add(c + Offset(xr, yr) * scale + shift);
  }
  // Rotation Rz(roll) * Ry(yaw); headYaw reads the forward axis (third column).
  final cy = math.cos(t), sy = math.sin(t), cr = math.cos(r), sr = math.sin(r);
  final matrix = <double>[
    cr * cy, -sr, cr * sy, 0, //
    sr * cy, cr, sr * sy, 0,
    -sy, 0, cy, -40,
    0, 0, 0, 1,
  ];
  return Face(id: 0, points: points, blendshapes: base.blendshapes, matrix: matrix);
}
