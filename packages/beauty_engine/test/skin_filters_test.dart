import 'dart:ui' as ui;

import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/core/masks.dart';
import 'package:beauty_engine/src/face/regions.dart';
import 'package:beauty_engine/src/filters/skin_filters.dart';
import 'package:beauty_engine/src/render/shader_pass.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

/// Renders outputs into test/output/ for visual review (not compared as goldens).
void main() {
  late Shaders shaders;
  setUpAll(() async => shaders = await Shaders.load());

  ui.Rect cheek(Fixture f) {
    // Right cheek patch: between the eye's lower lid and the mouth corner.
    final p = f.faces.first.points;
    final a = p[Regions.rightLowerLid[4]], b = p[Regions.rightMouthCorner];
    return ui.Rect.fromLTRB(a.dx - 0.15 * (b.dy - a.dy), a.dy + 0.25 * (b.dy - a.dy), a.dx + 0.1 * (b.dy - a.dy),
        a.dy + 0.7 * (b.dy - a.dy));
  }

  for (final name in ['portrait', 'talking']) {
    group(name, () {
      late Fixture f;
      setUpAll(() async => f = await Fixture.load(name));

      test('masks project onto the face', () async {
        final size = ui.Size(f.image.width.toDouble(), f.image.height.toDouble());
        final atlas = MaskAtlas.instance;
        await savePng(atlas.skin, 'test/output/atlas_skin.png');
        await savePng(atlas.details, 'test/output/atlas_details.png');
        await savePng(projectAtlas(atlas.skin, f.faces, size, (_) => scaleChannels(1, 1, 1)),
            'test/output/${name}_mask_skin.png');
        await savePng(projectAtlas(atlas.details, f.faces, size, (_) => scaleChannels(1, 1, 1)),
            'test/output/${name}_mask_details.png');
      });

      test('zero params is identity', () async {
        final out = SkinFilters(shaders).apply(f.image, f.faces, BeautyParams());
        expect(identical(out, f.image), isTrue);
      });

      test('smooth reduces skin roughness and keeps the background', () async {
        final params = BeautyParams().set(Fx.smooth, 1.0);
        final out = SkinFilters(shaders).apply(f.image, f.faces, params);
        await savePng(out, 'test/output/${name}_smooth.png');
        final before = await roughness(f.image, cheek(f));
        final after = await roughness(out, cheek(f));
        // ignore: avoid_print
        print('$name cheek roughness $before -> $after');
        expect(after, lessThan(before * 0.85)); // video frames are already smoothed by compression
        final corner = ui.Rect.fromLTWH(0, 0, 40, 40);
        expect(await meanAbsDiff(f.image, out, corner), lessThan(0.5));
      });

      test('all family A filters together', () async {
        var params = BeautyParams();
        for (final k in Fx.skinFamily) {
          params = params.set(k, 0.8);
        }
        final out = SkinFilters(shaders).apply(f.image, f.faces, params);
        await savePng(out, 'test/output/${name}_all.png');
        expect(await meanAbsDiff(f.image, out, f.faces.first.bounds), greaterThan(0.3));
      });
    });
  }
}
