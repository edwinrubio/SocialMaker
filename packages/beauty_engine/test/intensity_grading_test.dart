import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/filters/skin_filters.dart';
import 'package:beauty_engine/src/render/shader_pass.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

/// Regression: Impeller ignored Paint.colorFilter on drawVertices, so the per-face intensity
/// masks were always full and the skin sliders acted as on/off switches.
void main() {
  for (final key in [Fx.smooth, Fx.brightEye]) {
    test('$key strength grows with the slider', () async {
      final f = await Fixture.load('portrait');
      final skin = SkinFilters(await Shaders.load());
      final rect = f.faces.first.bounds.deflate(10);
      Future<double> effect(double v) async =>
          meanAbsDiff(f.image, skin.apply(f.image, f.faces, BeautyParams().set(key, v)), rect);
      final low = await effect(0.1), mid = await effect(0.4), high = await effect(1.0);
      // ignore: avoid_print
      print('$key 0.1/0.4/1.0 -> $low / $mid / $high');
      expect(high, greaterThan(0));
      expect(low, lessThan(high * 0.3));
      expect(mid, inExclusiveRange(low, high));
    });
  }
}
