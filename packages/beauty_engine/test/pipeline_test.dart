import 'dart:ui' as ui;

import 'package:beauty_engine/src/beauty_pipeline.dart';
import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/face/regions.dart';
import 'package:beauty_engine/src/makeup/makeup.dart';
import 'package:beauty_engine/src/render/shader_pass.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

void main() {
  late BeautyPipeline pipeline;
  setUpAll(() async => pipeline = BeautyPipeline(await Shaders.load()));

  for (final name in ['portrait', 'talking']) {
    group(name, () {
      late Fixture f;
      setUpAll(() async => f = await Fixture.load(name));

      test('each makeup layer changes only its region', () async {
        for (final key in Mk.all) {
          final out = pipeline.apply(f.image, f.faces, BeautyParams().set(key, 1));
          await savePng(out, 'test/output/makeup/${name}_$key.png');
          expect(await meanAbsDiff(f.image, out, f.faces.first.bounds), greaterThan(0.02), reason: key);
          expect(await meanAbsDiff(f.image, out, const ui.Rect.fromLTWH(0, 0, 30, 30)), 0, reason: key);
        }
      });

      test('lipstick darkens/tints the lips', () async {
        final p = f.faces.first.points;
        final lip = ui.Rect.fromCenter(center: p[17] + (p[14] - p[17]) * 0.5, width: 6, height: 3);
        final out = pipeline.apply(f.image, f.faces, BeautyParams().set(Mk.lips, 1));
        expect(await meanAbsDiff(f.image, out, lip), greaterThan(5));
      });

      test('presets render', () async {
        for (final preset in kPresets) {
          final out = pipeline.apply(f.image, f.faces, preset.apply(BeautyParams()));
          await savePng(out, 'test/output/presets/${name}_${preset.name.replaceAll(' ', '_')}.png');
          expect(await meanAbsDiff(f.image, out, f.faces.first.bounds), greaterThan(0.5), reason: preset.name);
        }
      });

      test('reshape moves the makeup with the face', () async {
        final params = BeautyParams().set(Mk.lips, 1).set('mouth.position', 1);
        final moved = pipeline.apply(f.image, f.faces, params);
        final still = pipeline.apply(f.image, f.faces, BeautyParams().set(Mk.lips, 1));
        final mouth = f.faces.first.points[Regions.upperLipInner];
        expect(await meanAbsDiff(still, moved, ui.Rect.fromCenter(center: mouth, width: 30, height: 20)), greaterThan(1));
      });
    });
  }
}
