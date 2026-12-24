import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Offset, Paint, Rect;

import '../core/intensity.dart';
import '../face/face.dart';
import '../render/shader_pass.dart';
import 'features.dart';
import 'warp_ops.dart';

/// Displacement at slider = 1 relative to the feature table's (the table
/// alone was too timid at full strength); the fold guard still caps
/// combinations that would tear the image. Same value as the native ports.
const double kReshapeGain = 1.4;

/// Family C: applies the reshape sliders per face (inverse mapping).
/// With [shaders] the ops are evaluated per pixel on the GPU (`shaders/warp.frag`);
/// otherwise (or above [maxGpuOps]) a CPU-computed grid is rasterized with drawVertices.
class ReshapeRenderer {
  ReshapeRenderer({this.features, this.grid = 64, this.shaders});

  static const maxGpuOps = 96;

  final List<ReshapeFeature>? features;
  final int grid;
  final Shaders? shaders;

  // Fold-guard scale per face: it depends on face proportions, not on its exact position, so it
  // is recomputed only when the sliders change or every [guardRefreshFrames] frames (video).
  static const guardRefreshFrames = 15;
  final Map<int, (BeautyParams, int, double)> _guardCache = {};

  List<ReshapeFeature> get _features => features ?? kReshapeFeatures;

  ui.Image apply(ui.Image src, List<Face> allFaces, BeautyParams params) {
    final active = _features.where((f) => params.any([f.key])).toList();
    if (active.isEmpty) return src;
    var out = src;
    for (final face in mainFaces(allFaces)) {
      final next = _warpFace(out, face, active, params);
      if (!identical(out, src)) out.dispose();
      out = next;
    }
    return out;
  }

  ui.Image _warpFace(ui.Image src, Face face, List<ReshapeFeature> active, BeautyParams params) {
    final frame = FaceFrame(face);
    final yaw = headYaw(face);
    final fade = yawFade(face);
    var resolved = [
      for (final f in active)
        (
          f,
          params.value(f.key, face.id).clamp(-1.0, 1.0) * fade * kReshapeGain,
          [for (final op in f.pos) ResolvedOp.of(op, frame, yaw: yaw)],
          [for (final op in f.neg) ResolvedOp.of(op, frame, yaw: yaw)],
        ),
    ];
    final cached = _guardCache[face.id];
    final double guard;
    if (cached != null && identical(cached.$1, params) && cached.$2 < guardRefreshFrames) {
      guard = cached.$3;
      _guardCache[face.id] = (params, cached.$2 + 1, guard);
    } else {
      guard = foldGuardScale(face, resolved);
      _guardCache[face.id] = (params, 0, guard);
    }
    if (guard < 1) resolved = [for (final (f, v, p, n) in resolved) (f, v * guard, p, n)];

    final w = src.width.toDouble(), h = src.height.toDouble();
    final b = face.bounds;
    final pad = math.max(b.width, b.height) * 0.6;
    final area = Rect.fromLTRB(
        math.max(0, b.left - pad), math.max(0, b.top - pad), math.min(w, b.right + pad), math.min(h, b.bottom + pad));

    final gpu = shaders;
    if (gpu != null) {
      final chains = [
        for (final (_, value, posOps, negOps) in resolved)
          if (value != 0)
            value > 0
                ? (value, posOps)
                : (negOps.isNotEmpty ? (-value, negOps) : (value, posOps)), // no neg ops: reverse the field
      ];
      // Chains never split; above maxGpuOps they go to further passes, each warping the
      // previous output (composition instead of addition; indistinguishable at these sizes).
      final batches = <List<(double, List<ResolvedOp>)>>[[]];
      var used = 0;
      for (final c in chains) {
        if (c.$2.length > maxGpuOps) {
          batches.clear();
          break; // a single chain too long for one pass: use the CPU grid
        }
        if (used + c.$2.length > maxGpuOps) {
          batches.add([]);
          used = 0;
        }
        batches.last.add(c);
        used += c.$2.length;
      }
      if (batches.isNotEmpty) {
        var out = src;
        for (final batch in batches) {
          if (batch.isEmpty) continue;
          final next = _warpGpu(gpu, out, batch, area);
          if (!identical(out, src)) out.dispose();
          out = next;
        }
        return out;
      }
    }

    final n = grid + 1;
    final pos = Float32List(n * n * 2);
    final tex = Float32List(n * n * 2);
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++) {
        final u = i / grid, v = j / grid;
        final x = Offset(area.left + u * area.width, area.top + v * area.height);
        var d = Offset.zero;
        for (final (f, value, posOps, negOps) in resolved) {
          d += f.displacement(x, value, posOps, negOps);
        }
        // Pin the grid border so the patch blends seamlessly with the untouched image.
        final edge = math.min(math.min(u, 1 - u), math.min(v, 1 - v));
        final pin = (edge / 0.12).clamp(0.0, 1.0);
        final s = x + d * (pin * pin * (3 - 2 * pin));
        final k = (j * n + i) * 2;
        pos[k] = x.dx;
        pos[k + 1] = x.dy;
        tex[k] = s.dx.clamp(0.0, w - 1);
        tex[k + 1] = s.dy.clamp(0.0, h - 1);
      }
    }
    final indices = <int>[];
    for (var j = 0; j < grid; j++) {
      for (var i = 0; i < grid; i++) {
        final a = j * n + i, b2 = a + 1, c = a + n, d = c + 1;
        indices.addAll([a, b2, c, b2, d, c]);
      }
    }

    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawImage(src, Offset.zero, Paint());
    final vertices =
        ui.Vertices.raw(ui.VertexMode.triangles, pos, textureCoordinates: tex, indices: Uint16List.fromList(indices));
    canvas.drawVertices(vertices, ui.BlendMode.srcOver, Paint()
      ..shader = ui.ImageShader(src, ui.TileMode.clamp, ui.TileMode.clamp, Float64List.fromList(_identity),
          filterQuality: ui.FilterQuality.medium));
    return rec.endRecording().toImageSync(src.width, src.height);
  }
}

const _identity = <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];

/// Packs the op chains into the uniforms of `shaders/warp.frag` and renders the frame.
ui.Image _warpGpu(Shaders shaders, ui.Image src, List<(double, List<ResolvedOp>)> chains, Rect area) {
  const n = ReshapeRenderer.maxGpuOps;
  final a = Float32List(n * 4), b = Float32List(n * 4);
  var i = 0;
  for (final (value, ops) in chains) {
    for (var k = 0; k < ops.length; k++, i++) {
      final op = ops[k];
      a
        ..[i * 4] = op.type.index.toDouble()
        ..[i * 4 + 1] = op.w
        ..[i * 4 + 2] = op.r
        ..[i * 4 + 3] = k == 0 ? value : 0;
      b
        ..[i * 4] = op.s.dx
        ..[i * 4 + 1] = op.s.dy
        ..[i * 4 + 2] = op.e.dx
        ..[i * 4 + 3] = op.e.dy;
    }
  }
  return shaders.run('warp', ui.Size(src.width.toDouble(), src.height.toDouble()),
      floats: [i.toDouble(), 0, area.left, area.top, area.right, area.bottom, ...a, ...b], images: [src]);
}

/// Largest global scale (<= 1) that keeps the combined field fold-free: many sliders at full
/// strength can overlap and fold the image. The field is linear in a common scale of the slider
/// values, so a short bisection on a coarse grid is enough.
double foldGuardScale(Face face, List<(ReshapeFeature, double, List<ResolvedOp>, List<ResolvedOp>)> chains,
    {double minJacobian = 0.3, int steps = 36}) {
  final b = face.bounds.inflate(face.bounds.width * 0.3);
  final hx = b.width / steps, hy = b.height / steps;
  double worst(double scale) {
    Offset field(Offset x) {
      var d = Offset.zero;
      for (final (f, v, p, n) in chains) {
        d += f.displacement(x, v * scale, p, n);
      }
      return d;
    }

    var minJ = double.infinity;
    for (var j = 0; j <= steps; j++) {
      for (var i = 0; i <= steps; i++) {
        final x = Offset(b.left + i * hx, b.top + j * hy);
        final d = field(x);
        final dx = (field(x + Offset(hx * 0.5, 0)) - d) / (hx * 0.5);
        final dy = (field(x + Offset(0, hy * 0.5)) - d) / (hy * 0.5);
        minJ = math.min(minJ, (1 + dx.dx) * (1 + dy.dy) - dx.dy * dy.dx);
      }
    }
    return minJ;
  }

  // A single slider is already validated fold-free (test/reshape_robustness_test.dart).
  if (chains.where((c) => c.$2 != 0).length < 2 || worst(1) >= minJacobian) return 1;
  var lo = 0.0, hi = 1.0;
  for (var k = 0; k < 6; k++) {
    final mid = (lo + hi) / 2;
    if (worst(mid) >= minJacobian) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// Head yaw in degrees from the facial transformation matrix (row-major), 0 if unavailable.
double headYaw(Face face) {
  final m = face.matrix;
  if (m == null || m.length != 16) return 0;
  // Forward axis of the face = third column of the rotation.
  var fx = m[2], fz = m[10];
  final norm = math.sqrt(m[2] * m[2] + m[6] * m[6] + m[10] * m[10]);
  fx /= norm;
  fz /= norm;
  if (fz < 0) {
    fx = -fx;
    fz = -fz;
  }
  return math.atan2(fx, fz) * 180 / math.pi;
}

/// Full effect up to 20° of yaw, fading to none at 45° (the far side would distort).
double yawFade(Face face) {
  final yaw = headYaw(face).abs();
  return (1 - (yaw - 20) / 25).clamp(0.0, 1.0);
}
