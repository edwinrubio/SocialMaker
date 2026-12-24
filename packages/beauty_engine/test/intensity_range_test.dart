import 'dart:ui' as ui;

import 'package:beauty_engine/src/beauty_pipeline.dart';
import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/face/regions.dart';
import 'package:beauty_engine/src/makeup/makeup.dart';
import 'package:beauty_engine/src/render/shader_pass.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

/// The slider's two ends: at 0 an effect leaves the image untouched, at 1 it
/// is plainly visible (not a hint that needs a side-by-side to notice).
void main() {
  ui.Rect boundsOf(List<ui.Offset> points) {
    var rect = ui.Rect.fromPoints(points.first, points.first);
    for (final p in points) {
      rect = rect.expandToInclude(ui.Rect.fromPoints(p, p));
    }
    return rect;
  }

  test('every slider at 0 returns the source image itself', () async {
    final f = await Fixture.load('portrait');
    final pipeline = BeautyPipeline(await Shaders.load());
    var params = BeautyParams();
    for (final key in [...Fx.skinFamily, ...Mk.all]) {
      params = params.set(key, 0);
    }
    expect(identical(pipeline.apply(f.image, f.faces, params), f.image), isTrue);
  });

  test('lipstick at 1 clearly recolors the lips, at 0.1 barely', () async {
    final f = await Fixture.load('portrait');
    final pipeline = BeautyPipeline(await Shaders.load());
    final face = f.faces.first;
    final lips = boundsOf([for (final i in Regions.lipsOuter) face.points[i]]);
    Future<double> effect(double v) async => meanAbsDiff(
      f.image,
      pipeline.apply(f.image, f.faces, BeautyParams().set(Mk.lips, v)),
      lips,
    );
    final low = await effect(0.1), high = await effect(1.0);
    // ignore: avoid_print
    print('lips 0.1 / 1.0 -> $low / $high');
    // The box also holds the teeth and some skin, which stay untouched.
    expect(high, greaterThan(15));
    expect(low, lessThan(high * 0.2));
  });

  test('blush at 1 is visible on the cheeks', () async {
    final f = await Fixture.load('portrait');
    final pipeline = BeautyPipeline(await Shaders.load());
    final face = f.faces.first;
    final cheek = ui.Rect.fromCenter(
      center: face.points[50],
      width: face.interocular * 0.4,
      height: face.interocular * 0.3,
    );
    final out = pipeline.apply(f.image, f.faces, BeautyParams().set(Mk.blush, 1));
    final diff = await meanAbsDiff(f.image, out, cheek);
    // ignore: avoid_print
    print('blush 1.0 -> $diff');
    expect(diff, greaterThan(12));
  });
}
