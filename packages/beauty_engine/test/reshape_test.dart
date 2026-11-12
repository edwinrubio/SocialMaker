import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/reshape/features.dart';
import 'package:beauty_engine/src/reshape/reshape_renderer.dart';
import 'package:beauty_engine/src/reshape/warp_ops.dart';
import 'package:beauty_engine/src/render/shader_pass.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

void main() {
  group('primitives', () {
    test('stretch moves content along d inside the radius only', () {
      final op = ResolvedOp(OpType.stretch, const ui.Offset(100, 100), const ui.Offset(110, 100), 50, 1);
      // At the center the output samples 10 px to the left => content moved 10 px right.
      expect(op.apply(const ui.Offset(100, 100)), const ui.Offset(90, 100));
      expect(op.apply(const ui.Offset(200, 100)), const ui.Offset(200, 100));
    });

    test('enlarge samples closer to the center, narrow farther', () {
      final e = ResolvedOp(OpType.enlarge, ui.Offset.zero, const ui.Offset(100, 100), 50, 0.5);
      final n = ResolvedOp(OpType.narrow, ui.Offset.zero, const ui.Offset(100, 100), 50, 0.5);
      final p = const ui.Offset(110, 100);
      expect((e.apply(p) - const ui.Offset(100, 100)).distance, lessThan(10));
      expect((n.apply(p) - const ui.Offset(100, 100)).distance, greaterThan(10));
      expect(e.apply(const ui.Offset(300, 100)), const ui.Offset(300, 100));
      expect(n.apply(const ui.Offset(300, 100)), const ui.Offset(300, 100));
    });

    test('mirror flips x', () {
      const op = WarpOp(OpType.stretch, [1], offset: ui.Offset(0.1, 0.2), d: ui.Offset(0.3, 0.4), r: 1, w: 1);
      final m = op.mirror([2]);
      expect(m.d, const ui.Offset(-0.3, 0.4));
      expect(m.offset, const ui.Offset(-0.1, 0.2));
      expect(m.anchor, [2]);
    });
  });

  group('portrait', () {
    late Fixture f;
    setUpAll(() async => f = await Fixture.load('portrait'));

    test('slim samples from outside the contour (content moves inwards)', () {
      final face = f.faces.first;
      final frame = FaceFrame(face);
      final feature = kReshapeFeatures.firstWhere((x) => x.key == Rs.slim);
      final ops = [for (final o in feature.pos) ResolvedOp.of(o, frame)];
      final left = face.points[132], right = face.points[361];
      expect(feature.displacement(left, 1, ops, const []).dx, lessThan(-1));
      expect(feature.displacement(right, 1, ops, const []).dx, greaterThan(1));
      expect(feature.displacement(left, 0, ops, const []), ui.Offset.zero);
    });

    test('zero params is identity', () {
      final out = ReshapeRenderer().apply(f.image, f.faces, BeautyParams());
      expect(identical(out, f.image), isTrue);
    });

    test('GPU warp matches the CPU grid for every feature', () async {
      final gpu = ReshapeRenderer(shaders: await Shaders.load());
      final cpu = ReshapeRenderer(grid: 160); // dense grid = close to the exact field
      final face = f.faces.first.bounds.inflate(f.faces.first.bounds.width * 0.15);
      var worst = 0.0;
      for (final feat in kReshapeFeatures) {
        for (final v in [-1.0, 1.0]) {
          final params = BeautyParams().set(feat.key, v);
          final a = gpu.apply(f.image, f.faces, params), b = cpu.apply(f.image, f.faces, params);
          final d = await meanAbsDiff(a, b, face);
          final change = await meanAbsDiff(f.image, b, face);
          if (d > worst) worst = d;
          // The two must agree far better than the size of the edit itself.
          expect(d, lessThan(math.max(0.6, change * 0.25)), reason: '${feat.key} $v: diff $d vs change $change');
        }
      }
      // ignore: avoid_print
      print('worst GPU/CPU mean diff: $worst');
    });

    test('contact sheet of every feature at -1 / +1', () async {
      final face = f.faces.first.bounds.inflate(f.faces.first.bounds.width * 0.15);
      for (final feat in kReshapeFeatures) {
        for (final v in [-1.0, 1.0]) {
          final out = ReshapeRenderer().apply(f.image, f.faces, BeautyParams().set(feat.key, v));
          expect(await meanAbsDiff(f.image, out, face), greaterThan(0.05), reason: '${feat.key} $v');
          await savePng(out, 'test/output/reshape/${feat.key}_${v > 0 ? 'pos' : 'neg'}.png');
          // Far from the face nothing changes.
          expect(await meanAbsDiff(f.image, out, const ui.Rect.fromLTWH(0, 0, 30, 30)), 0);
        }
      }
    });
  });
}
